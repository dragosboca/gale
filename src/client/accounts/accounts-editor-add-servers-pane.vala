/*
 * Copyright 2018-2019 Michael Gratton <mike@vee.net>
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later). See the COPYING file in this distribution.
 */

/**
 * An account editor pane for adding an account that uses IMAP and SMTP.
 *
 * If the servers are already known, only a password is asked for.
 */
[GtkTemplate (ui = "/io/github/dragosboca/Gale/accounts_editor_add_servers_pane.ui")]
internal class Accounts.EditorAddServersPane : EditorPane {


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

    /** The primary sender of the new account. */
    internal Gale.RFC822.MailboxAddress mailbox { get; internal set; }

    internal Gale.ServiceProvider provider { get; private set; }

    [GtkChild] private unowned Gtk.Button cancel_button;
    [GtkChild] private unowned Gtk.Button create_button;
    [GtkChild] private unowned Adw.Spinner spinner;

    [GtkChild] private unowned Adw.PreferencesPage page;
    [GtkChild] private unowned ServiceInformationWidget receiving;
    [GtkChild] private unowned ServiceInformationWidget sending;
    [GtkChild] private unowned Gtk.Widget show_servers_group;


    static construct {
        typeof(ServiceInformationWidget).ensure();
    }


    /**
     * Constructs a new pane.
     *
     * If `config` is null the servers could not be looked up.
     */
    internal EditorAddServersPane(Editor editor,
                                  Gale.ServiceProvider provider,
                                  Gale.RFC822.MailboxAddress mailbox,
                                  AutoConfigValues? config) {
        this.editor = editor;
        this.provider = provider;
        this.mailbox = mailbox;

        // These have the servers already set for known providers
        var imap = new Gale.ServiceInformation(Gale.Protocol.IMAP, provider);
        var smtp = new Gale.ServiceInformation(Gale.Protocol.SMTP, provider);
        imap.credentials = new Gale.Credentials(PASSWORD, mailbox.address);

        bool is_known = true;
        if (provider == OTHER && config != null) {
            config.apply_to(imap);
            config.apply_to(smtp);
            // Let people know if their password will not be secure
            is_known = (
                imap.transport_security != NONE &&
                smtp.transport_security != NONE
            );
        } else if (provider == OTHER) {
            imap.host = "imap." + mailbox.domain;
            smtp.host = "smtp." + mailbox.domain;
            imap.port = imap.get_default_port();
            smtp.port = smtp.get_default_port();
            is_known = false;
        }

        this.receiving.edit(imap, new Application.CommandStack(), true);
        this.receiving.show_password = true;
        this.sending.edit(smtp, new Application.CommandStack(), true);
        this.sending.show_password = true;
        this.sending.default_login = mailbox.address;
        set_show_servers(!is_known);

        if (provider == OTHER && config == null) {
            this.receiving.description =
                // Translators: Shown when adding an account and its
                // servers could not be looked up. The string
                // substitution is the domain of the email address,
                // e.g. "example.com".
                _("The servers for %s could not be found. Your email provider can tell you what to enter here.").printf(
                    GLib.Markup.escape_text(mailbox.domain)
                );
        }
        update_create_button();
    }

    /** {@inheritDoc} */
    public override void shown() {
        if (this.receiving.description != null &&
            this.receiving.description != "") {
            // Needs to be entered first if it could not be looked up
            this.receiving.focus_server();
        } else {
            this.receiving.focus_login();
        }
    }

    private void set_show_servers(bool is_shown) {
        // The title only makes sense if there is also the sending server
        this.receiving.title = is_shown ? _("Receiving") : "";
        this.receiving.show_server = is_shown;
        this.sending.show_server = is_shown;
        this.sending.visible = is_shown;
        // The servers of known providers can't be changed
        this.show_servers_group.visible = (!is_shown && this.provider == OTHER);
    }

    private async void create() {
        GLib.Cancellable cancellable = this.op_cancellable;
        this.receiving.commit();
        this.sending.commit();
        this.is_operation_running = true;

        Gale.AccountInformation account =
            yield this.editor.accounts.new_orphan_account(
                this.provider, this.mailbox, cancellable
            );
        account.incoming = new Gale.ServiceInformation.copy(
            this.receiving.service
        );
        account.outgoing = new Gale.ServiceInformation.copy(
            this.sending.service
        );
        account.untrusted_host.connect(on_untrusted_host);

        ServiceInformationWidget? to_focus = null;
        bool focus_login = true;
        string? message = null;
        Gale.ProblemReport? report = null;
        bool is_valid = false;

        Gale.Engine engine = this.editor.application.engine;
        try {
            yield engine.validate_imap(account, account.incoming, cancellable);
            is_valid = true;
        } catch (Gale.ImapError.UNAUTHENTICATED err) {
            debug("Error authenticating IMAP service: %s", err.message);
            to_focus = this.receiving;
            message = (this.provider == OTHER)
                // Translators: In-app notification label
                ? _("Check your receiving login and password")
                // Translators: In-app notification label
                : _("Check your email address and password");
        } catch (GLib.TlsError.BAD_CERTIFICATE err) {
            debug("Error validating IMAP certificate: %s", err.message);
            // Nothing to do here, since the untrusted host
            // handler will be dealing with it
        } catch (GLib.IOError.CANCELLED err) {
            // Nothing to do here, someone just cancelled
            debug("IMAP validation was cancelled: %s", err.message);
        } catch (GLib.Error err) {
            debug("Error validating IMAP service: %s",
                  new Gale.ErrorContext(err).format_full_error());
            if (this.provider == OTHER) {
                to_focus = this.receiving;
                focus_login = false;
                // Translators: In-app notification label
                message = _("Check your receiving server details");
            } else {
                // Translators: In-app notification label
                message = _("Could not connect, check your network");
            }
        }

        if (is_valid && this.provider == OTHER) {
            is_valid = false;
            debug("Validating SMTP...");
            try {
                yield engine.validate_smtp(
                    account,
                    account.outgoing,
                    account.incoming.credentials,
                    cancellable
                );
                is_valid = true;
            } catch (Gale.SmtpError.AUTHENTICATION_FAILED err) {
                debug("Error authenticating SMTP service: %s", err.message);
                // There was an SMTP auth error, but IMAP already
                // succeeded, so the user probably needs to
                // specify custom creds here
                this.sending.visible = true;
                this.sending.require_login();
                to_focus = this.sending;
                // Translators: In-app notification label
                message = _("Check your sending login and password");
            } catch (GLib.TlsError.BAD_CERTIFICATE err) {
                // Nothing to do here, since the untrusted host
                // handler will be dealing with it
                debug("Error validating SMTP certificate: %s", err.message);
            } catch (GLib.IOError.CANCELLED err) {
                // Nothing to do here, someone just cancelled
                debug("SMTP validation was cancelled: %s", err.message);
            } catch (GLib.Error err) {
                debug("Error validating SMTP service: %s",
                      new Gale.ErrorContext(err).format_full_error());
                to_focus = this.sending;
                focus_login = false;
                // Translators: In-app notification label
                message = _("Check your sending server details");
            }
        }

        if (is_valid) {
            try {
                yield this.editor.accounts.create_account(account, cancellable);
            } catch (GLib.Error err) {
                debug("Failed to create new local account: %s", err.message);
                is_valid = false;
                // Translators: In-app notification label for a
                // generic error creating an account
                message = _("An unexpected problem occurred");
                report = new Gale.ProblemReport(err);
            }
        }

        account.untrusted_host.disconnect(on_untrusted_host);
        if (cancellable.is_cancelled()) {
            // The pane may already be in use again
            return;
        }

        this.is_operation_running = false;
        if (is_valid) {
            this.editor.account_added(account);
            return;
        }

        // Focus and pop up the notification after re-sensitising
        // so it actually succeeds.
        if (to_focus != null && focus_login) {
            to_focus.focus_login();
        } else if (to_focus != null) {
            set_show_servers(true);
            to_focus.focus_server();
        }
        if (message != null) {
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
    }

    private void update_create_button() {
        this.create_button.sensitive = (
            !this.is_operation_running &&
            this.receiving.is_valid &&
            (!this.sending.visible || this.sending.is_valid)
        );
    }

    private void update_operation_ui(bool is_running) {
        this._is_operation_running = is_running;

        this.can_pop = !is_running;
        this.spinner.visible = is_running;
        this.cancel_button.visible = is_running;
        if (is_running) {
            // The focused entry becomes insensitive below, so make sure
            // that key presses still get here
            this.cancel_button.grab_focus();
        }
        this.page.sensitive = !is_running;
        if (!is_running) {
            this.receiving.focus_login();
        }
        update_create_button();
    }

    private void on_untrusted_host(Gale.AccountInformation account,
                                   Gale.ServiceInformation service,
                                   Gale.Endpoint endpoint,
                                   GLib.TlsConnection cx) {
        this.editor.prompt_pin_certificate.begin(
            account, service, endpoint, this.op_cancellable,
            (obj, res) => {
                try {
                    this.editor.prompt_pin_certificate.end(res);
                } catch (Application.CertificateManagerError err) {
                    // All good, just drop back into the editor
                    // window.
                    return;
                }

                // Kick off another attempt to validate
                this.create.begin();
            });
    }

    [GtkCallback]
    private void on_service_changed() {
        update_create_button();
    }

    [GtkCallback]
    private void on_service_activated() {
        this.receiving.commit();
        this.sending.commit();
        update_create_button();
        if (this.create_button.sensitive) {
            this.create.begin();
        }
    }

    [GtkCallback]
    private void on_show_servers_activated() {
        set_show_servers(true);
        this.receiving.focus_server();
        update_create_button();
    }

    [GtkCallback]
    private void on_create_button_clicked() {
        this.create.begin();
    }

    [GtkCallback]
    private void on_cancel_button_clicked() {
        cancel_operation();
    }

}
