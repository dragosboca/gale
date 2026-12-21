/*
 * Copyright 2018-2019 Michael Gratton <mike@vee.net>
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later). See the COPYING file in this distribution.
 */

/**
 * An account editor pane for adding a new account.
 *
 * This asks for the account's email address. Gmail accounts are then
 * added by signing in to Google. The servers of other accounts are
 * looked up, and {@link EditorAddServersPane} does the rest.
 */
[GtkTemplate (ui = "/io/github/dragosboca/Gale/accounts_editor_add_pane.ui")]
internal class Accounts.EditorAddPane : Accounts.EditorPane {


    /** Determines if an email address is known to be a Gmail address. */
    internal static bool is_gmail_address(string address) {
        string domain = address.substring(
            address.last_index_of_char('@') + 1
        ).down();
        return domain == "gmail.com" || domain == "googlemail.com";
    }


    /** {@inheritDoc} */
    internal override bool is_operation_running {
        get { return this._is_operation_running; }
        protected set { update_operation_ui(value); }
    }
    private bool _is_operation_running = false;

    /** {@inheritDoc} */
    internal override GLib.Cancellable? op_cancellable {
        get; protected set; default = new GLib.Cancellable();
    }

    protected override weak Accounts.Editor editor { get; set; }

    // The provider as chosen by the user, even if the address turns
    // out to be from a different one
    private Gale.ServiceProvider provider;

    [GtkChild] private unowned Gtk.Button cancel_button;
    [GtkChild] private unowned Gtk.Button next_button;
    [GtkChild] private unowned Adw.Spinner spinner;

    [GtkChild] private unowned Gtk.Stack stack;
    [GtkChild] private unowned Adw.PreferencesPage details_page;
    [GtkChild] private unowned Adw.PreferencesGroup details_group;
    [GtkChild] private unowned Adw.EntryRow name_row;
    [GtkChild] private unowned Adw.EntryRow email_row;

    [GtkChild] private unowned Adw.StatusPage sign_in_page;

    // Kept so that going back to this pane and then forward again does
    // not lose what was entered
    private EditorAddServersPane? servers_pane = null;
    private bool servers_found = false;

    // Must not be a construct property, the value from the template would
    // be overwritten by the default value then
    public Components.ValidatorGroup validators { get; set; }


    static construct {
        typeof(Components.ValidatorGroup).ensure();
        typeof(Components.Validator).ensure();
        typeof(Components.EmailValidator).ensure();
    }


    internal EditorAddPane(Editor editor, Gale.ServiceProvider provider) {
        this.editor = editor;
        this.provider = provider;

        if (provider == GMAIL) {
            this.title = _("Add Gmail Account");
            this.details_group.description =
                // Translators: Explains what will happen when adding a
                // Gmail account
                _("Google will ask you to sign in and to allow access to your mail. This happens in your web browser, so Gale never sees your password.");
            // Translators: Button label for signing in to Google when
            // adding a Gmail account
            this.next_button.label = _("_Sign In");
            // The sender name is obtained from Gmail after signing in
            this.name_row.visible = false;
        } else {
            this.name_row.text = editor.accounts.get_account_name() ?? "";
        }
        this.sign_in_page.paintable = new Adw.SpinnerPaintable(
            this.sign_in_page
        );
    }

    /** {@inheritDoc} */
    public override void shown() {
        if (this.name_row.visible && this.name_row.text == "") {
            this.name_row.grab_focus();
        } else {
            this.email_row.grab_focus();
            // It was focused first, and so its text was selected
            this.name_row.select_region(0, 0);
        }
    }

    private async void next() {
        GLib.Cancellable cancellable = this.op_cancellable;
        string address = this.email_row.text.strip();

        Gale.ServiceProvider provider = this.provider;
        AutoConfigValues? config = null;
        if (provider == OTHER && is_gmail_address(address)) {
            provider = GMAIL;
        } else if (provider == OTHER) {
            this.is_operation_running = true;
            string domain = address.substring(
                address.last_index_of_char('@') + 1
            );
            try {
                config = yield new AutoConfig(cancellable).get_config(domain);
                provider = config.provider;
            } catch (Accounts.AutoConfigError err) {
                debug("Error getting auto configuration: %s", err.message);
            }
            if (cancellable.is_cancelled()) {
                return;
            }
            this.is_operation_running = false;
        }

        if (provider == GMAIL &&
            this.editor.application.engine.can_sign_in_to_gmail) {
            yield sign_in_to_gmail(address, cancellable);
        } else if (provider != OTHER &&
                   yield add_goa_account(provider, cancellable)) {
            this.editor.pop_to_list();
        } else {
            show_servers_pane(provider, address, config);
        }
    }

    private async void sign_in_to_gmail(string address,
                                        GLib.Cancellable cancellable) {
        Manager accounts = this.editor.accounts;
        bool is_known = accounts.iterable().any((account) => (
            account.service_provider == GMAIL &&
            account.primary_mailbox.address.casefold() == address.casefold()
        ));
        if (is_known) {
            show_error(
                // Translators: In-app notification label
                _("It has already been added")
            );
            return;
        }

        this.sign_in_page.description = GLib.Markup.escape_text(
            // Translators: Shown while waiting for the user to sign in
            // to Google in their web browser. The string substitution
            // is the email address of the account being added.
            _("Sign in as %s and allow access to Gmail, then return here").printf(
                address
            )
        );
        this.is_operation_running = true;
        this.stack.visible_child = this.sign_in_page;
        this.spinner.visible = false;

        string? name = this.name_row.visible ? this.name_row.text.strip() : null;
        Gale.AccountInformation account = yield accounts.new_orphan_account(
            GMAIL, new Gale.RFC822.MailboxAddress(name, address), cancellable
        );
        account.use_gmail_api = true;
        account.incoming.credentials = new Gale.Credentials(PASSWORD, address);

        string? message = null;
        Gale.ProblemReport? report = null;
        try {
            yield this.editor.application.engine.sign_in_to_gmail(
                account, cancellable
            );
        } catch (GLib.Error err) {
            debug("Failed to sign in to Gmail: %s", err.message);
            if (err is Gale.GmailApi.ApiError.AUTHENTICATION_FAILED) {
                // Translators: In-app notification label. The string
                // substitution is an email address.
                message = _("Sign in as %s and allow access to Gmail").printf(
                    address
                );
            } else if (err is Gale.GmailApi.ApiError.BAD_REQUEST) {
                // Translators: In-app notification label
                message = _("Google does not allow Gale to access Gmail");
            } else {
                // Translators: In-app notification label
                message = _("Could not connect, check your network");
            }
        }

        if (message == null) {
            try {
                yield accounts.create_account(account, cancellable);
            } catch (GLib.Error err) {
                debug("Failed to create new Gmail account: %s", err.message);
                // Translators: In-app notification label for a
                // generic error creating an account
                message = _("An unexpected problem occurred");
                report = new Gale.ProblemReport(err);
                try {
                    yield Gale.Engine.sign_out_of_gmail(account, null);
                } catch (GLib.Error sign_out_err) {
                    debug("Failed to sign out: %s", sign_out_err.message);
                }
            }
        }

        if (cancellable.is_cancelled()) {
            // The pane may already be in use again
            return;
        }

        this.is_operation_running = false;
        if (message == null) {
            this.editor.account_added(account);
        } else {
            show_error(message, report);
        }
    }

    private async bool add_goa_account(Gale.ServiceProvider provider,
                                       GLib.Cancellable cancellable) {
        try {
            yield this.editor.accounts.add_goa_account(provider, cancellable);
            return true;
        } catch (GLib.Error err) {
            debug("Failed to add %s via GOA: %s",
                  provider.to_string(), err.message);
            return false;
        }
    }

    private void show_servers_pane(Gale.ServiceProvider provider,
                                   string address,
                                   AutoConfigValues? config) {
        string name = this.name_row.visible
            ? this.name_row.text.strip()
            : this.editor.accounts.get_account_name() ?? "";
        var mailbox = new Gale.RFC822.MailboxAddress(name, address);
        if (this.servers_pane == null ||
            this.servers_pane.mailbox.address != address ||
            this.servers_pane.provider != provider ||
            (config != null && !this.servers_found)) {
            this.servers_pane = new EditorAddServersPane(
                this.editor, provider, mailbox, config
            );
            this.servers_found = (config != null);
        } else {
            this.servers_pane.mailbox = mailbox;
        }
        this.editor.push_pane(this.servers_pane);
    }

    private void show_error(string message,
                            Gale.ProblemReport? report = null) {
        var toast = new Adw.Toast(
            // Translators: In-app notification label, the
            // string substitution is a more detailed reason.
            _("Account not created: %s").printf(message)
        );
        if (report != null) {
            this.editor.add_problem_toast(toast, report);
        } else {
            this.editor.add_toast(toast);
        }
    }

    private void update_operation_ui(bool is_running) {
        this._is_operation_running = is_running;

        this.can_pop = !is_running;
        this.next_button.visible = !is_running;
        this.cancel_button.visible = is_running;
        if (is_running) {
            // The focused entry becomes insensitive below, so make sure
            // that key presses still get here
            this.cancel_button.grab_focus();
            this.spinner.visible = true;
        }
        this.details_page.sensitive = !is_running;
        if (!is_running) {
            this.spinner.visible = false;
            this.stack.visible_child = this.details_page;
            this.email_row.grab_focus();
        }
    }

    [GtkCallback]
    private void on_validators_changed(Components.ValidatorGroup validators,
                                       Components.Validator validator) {
        this.next_button.sensitive = validators.is_valid();
    }

    [GtkCallback]
    private void on_validators_activated(Components.ValidatorGroup validators,
                                         Components.Validator validator) {
        if (validators.is_valid()) {
            this.next.begin();
        }
    }

    [GtkCallback]
    private void on_next_button_clicked() {
        this.next.begin();
    }

    [GtkCallback]
    private void on_cancel_button_clicked() {
        cancel_operation();
    }

}
