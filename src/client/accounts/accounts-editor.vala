/*
 * Copyright 2018-2019 Michael Gratton <mike@vee.net>
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

/**
 * The main account editor window.
 *
 * The editor is a dialog window that manages a stack of {@link
 * EditorPane} instances. Each pane handles a specific task (listing
 * accounts, adding a new account, editing an existing one, etc.). The
 * editor displaying panes as needed, and provides some common command
 * management, account management and other common code for the panes.
 */
[GtkTemplate (ui = "/io/github/dragosboca/Gale/accounts_editor.ui")]
public class Accounts.Editor : Adw.Dialog {


    private const ActionEntry[] EDIT_ACTIONS = {
        { Action.Edit.REDO, on_redo },
        { Action.Edit.UNDO, on_undo },
    };


    /** Returns the editor's associated client application instance. */
    public Application.Client application { get; private set; }

    internal Manager accounts { get; private set; }

    internal Application.CertificateManager certificates {
        get; private set;
    }

    private GLib.SimpleActionGroup edit_actions = new GLib.SimpleActionGroup();

    [GtkChild] private unowned Adw.ToastOverlay toast_overlay;

    [GtkChild] private unowned Adw.NavigationView view;

    private EditorListPane editor_list_pane;


    public Editor(Application.Client application) {
        this.application = application;

        this.accounts = application.controller.account_manager;
        this.certificates = application.controller.certificate_manager;

        this.edit_actions.add_action_entries(EDIT_ACTIONS, this);
        insert_action_group(Action.Edit.GROUP_NAME, this.edit_actions);

        // Application accelerators activate the actions of the main
        // window, even if there is a dialog
        var shortcuts = new Gtk.ShortcutController();
        foreach (string action in new string[] {
                Action.Edit.UNDO, Action.Edit.REDO }) {
            string name = Action.Edit.prefix(action);
            foreach (string accel in application.get_accels_for_action(name)) {
                shortcuts.add_shortcut(
                    new Gtk.Shortcut(
                        Gtk.ShortcutTrigger.parse_string(accel),
                        new Gtk.NamedAction(name)
                    )
                );
            }
        }
        ((Gtk.Widget) this).add_controller(shortcuts);

        this.editor_list_pane = new EditorListPane(this);
        push_pane(this.editor_list_pane);

        this.view.notify["visible-page"].connect(on_visible_page_changed);
        this.close_attempt.connect(on_close_attempt);
        update_command_actions();

        this.map.connect(on_map);
        this.unmap.connect(on_unmap);
    }

    private void on_map() {
        this.root.notify["focus-widget"].connect(on_focus_changed);
    }

    private void on_unmap() {
        this.root.notify["focus-widget"].disconnect(on_focus_changed);
    }

    private void on_focus_changed() {
        // The focused widget may go away or become insensitive, e.g.
        // when undoing the only change. Key presses such as Escape
        // would not get here anymore if nothing else was focused.
        GLib.Idle.add(() => {
            if (!ensure_focus()) {
                // Not possible while still changing to another pane
                GLib.Timeout.add(250, () => {
                    ensure_focus();
                    return GLib.Source.REMOVE;
                });
            }
            return GLib.Source.REMOVE;
        });
    }

    private bool ensure_focus() {
        var window = this.root as Adw.ApplicationWindow;
        if (!this.get_mapped() ||
            window == null ||
            window.visible_dialog != this) {
            return true;
        }
        Gtk.Widget? focus = window.get_focus();
        if (focus != null && !this.view.is_ancestor(focus)) {
            return true;
        }

        // Start from the beginning, not after what was last focused,
        // which may not even be visible anymore
        Gtk.Widget? last = this.view;
        while (last != null) {
            Gtk.Widget? child = last.get_focus_child();
            last.set_focus_child(null);
            last = child;
        }
        return this.view.child_focus(TAB_FORWARD);
    }

    /** {@inheritDoc} */
    public override void closed() {
        EditorPane? current_pane = get_current_pane();
        if (current_pane != null && current_pane.is_operation_running) {
            current_pane.cancel_operation();
        }
        var edit_pane = current_pane as EditorEditPane;
        if (edit_pane != null) {
            edit_pane.commit();
        }
    }

    [GtkCallback]
    private bool on_key_pressed(uint keyval,
                                uint keycode,
                                Gdk.ModifierType state) {
        // The navigation view goes back when Escape is pressed, if it
        // can. If a pane is executing a long running operation it
        // can't, so use it to cancel the operation instead.
        EditorPane? current_pane = get_current_pane();
        if (keyval == Gdk.Key.Escape &&
            current_pane != null &&
            current_pane.is_operation_running) {
            current_pane.cancel_operation();
            return Gdk.EVENT_STOP;
        }
        return Gdk.EVENT_PROPAGATE;
    }

    /**
     * Adds and shows a new pane in the editor.
     */
    internal void push_pane(EditorPane pane) {
        this.view.push(pane);
    }

    /**
     * Removes the current pane from the editor, showing the last one.
     */
    internal bool pop_pane() {
        return this.view.pop();
    }

    /** Removes all panes but the list of accounts. */
    internal void pop_to_list() {
        this.view.pop_to_page(this.editor_list_pane);
    }

    /** Shows the list of accounts again after adding one. */
    internal void account_added(Gale.AccountInformation account) {
        if (this.accounts.size == 1) {
            // Just getting started, so show the mail straight away
            close();
        } else {
            pop_to_list();
            add_toast(
                new Adw.Toast(
                    // Translators: In-app notification label, the
                    // string substitution is the name of the account.
                    _("Account “%s” added").printf(account.display_name)
                )
            );
        }
    }

    /**
     * Opens an account in GNOME Settings.
     *
     * Lets the user know if that was not possible.
     */
    internal async void show_goa_account(Gale.AccountInformation account,
                                         GLib.Cancellable? cancellable) {
        try {
            yield this.accounts.show_goa_account(account, cancellable);
        } catch (GLib.IOError.CANCELLED err) {
            // All good
        } catch (GLib.Error err) {
            debug(
                "Failed to show GOA account \"%s\": %s",
                account.id,
                err.message
            );
            // Translators: In-app notification label
            add_toast(new Adw.Toast(_("Could not open GNOME Settings")));
        }
    }

    /** Displays an in-app notification in the dialog. */
    internal void add_toast(Adw.Toast toast) {
        // Account names and addresses are plain text
        toast.use_markup = false;
        // Any others are about something that happened before, and e.g.
        // undoing that may not be possible anymore
        this.toast_overlay.dismiss_all();
        // May have names in it, such as that of an account
        toast.use_markup = false;
        Util.Gtk.wrap_toast_title(toast, this.toast_overlay);
        this.toast_overlay.add_toast(toast);
    }

    /**
     * Displays an in-app notification about an unexpected problem.
     *
     * The notification has a button for viewing the technical details.
     */
    internal void add_problem_toast(Adw.Toast toast,
                                    Gale.ProblemReport report) {
        // Translators: In-app notification button label for viewing
        // technical details about a problem
        toast.button_label = _("Details");
        toast.button_clicked.connect(() => {
                new Dialogs.ProblemDetailsDialog(
                    this.application, report
                ).present(this);
            });
        add_toast(toast);
    }

    /**
     * Prompts for pinning a certificate using the certificate manager.
     *
     * This provides a thing wrapper around {@link
     * Application.CertificateManager.prompt_pin_certificate} that
     * uses the account editor as the dialog parent.
     */
    internal async void prompt_pin_certificate(Gale.AccountInformation account,
                                               Gale.ServiceInformation service,
                                               Gale.Endpoint endpoint,
                                               GLib.Cancellable? cancellable)
        throws Application.CertificateManagerError {
        try {
            yield this.certificates.prompt_pin_certificate(
                get_root() as Gtk.Window, account, service, endpoint, true, cancellable
            );
        } catch (Application.CertificateManagerError.UNTRUSTED err) {
            throw err;
        } catch (Application.CertificateManagerError.STORE_FAILED err) {
            // XXX show error info bar rather than a notification?
            add_toast(
                new Adw.Toast(
                    // Translators: In-app notification label, when
                    // the app had a problem pinning an otherwise
                    // untrusted TLS certificate
                    _("Failed to store certificate")
                )
            );
            throw err;
        } catch (Application.CertificateManagerError err) {
            debug("Unexpected error pinning cert: %s", err.message);
            throw err;
        }
    }

    /** Removes an account from the editor. */
    internal void remove_account(Gale.AccountInformation account) {
        pop_to_list();
        this.editor_list_pane.remove_account(account);
    }

    /** Updates the state of the editor's undo and redo actions. */
    internal void update_command_actions() {
        bool can_undo = false;
        bool can_redo = false;
        CommandPane? pane = get_current_pane() as CommandPane;
        if (pane != null) {
            can_undo = pane.commands.can_undo;
            can_redo = pane.commands.can_redo;
        }

        get_action(Action.Edit.UNDO).set_enabled(can_undo);
        get_action(Action.Edit.REDO).set_enabled(can_redo);
    }

    /** Updates whether the editor can be closed without asking first. */
    internal void update_can_close() {
        EditorPane? pane = get_current_pane();
        this.can_close = (pane == null || !pane.has_unapplied_changes);
    }

    private inline EditorPane? get_current_pane() {
        return this.view.visible_page as EditorPane;
    }

    private inline GLib.SimpleAction get_action(string name) {
        return (GLib.SimpleAction) this.edit_actions.lookup_action(name);
    }

    private void on_visible_page_changed() {
        // The undo button of a notification would undo something else
        // in another pane
        this.toast_overlay.dismiss_all();
        update_command_actions();
        update_can_close();
    }

    private void on_close_attempt() {
        EditorPane? pane = get_current_pane();
        if (pane != null) {
            pane.confirm_leaving.begin(true);
        }
    }

    private void on_undo() {
        CommandPane? pane = get_current_pane() as CommandPane;
        if (pane != null) {
            pane.undo();
        }
    }

    private void on_redo() {
        CommandPane? pane = get_current_pane() as CommandPane;
        if (pane != null) {
            pane.redo();
        }
    }
}


/**
 * Base interface for panes that can be shown by the accounts editor.
 */
internal abstract class Accounts.EditorPane : Adw.NavigationPage {


    /** The editor displaying this pane. */
    internal abstract weak Accounts.Editor editor { get; set; }

    /**
     * Determines if a long running operation is being executed.
     *
     * @see cancel_operation
     */
    internal abstract bool is_operation_running { get; protected set; }

    /**
     * Long running operation cancellable.
     *
     * This cancellable must be passed to any long-running operations
     * involving I/O. If not null and operation is cancelled, the
     * value should be cancelled and replaced with a new instance.
     *
     * @see cancel_operation
     */
    internal abstract GLib.Cancellable? op_cancellable { get; protected set; }

    /**
     * Determines if changes would be lost when leaving this pane.
     *
     * @see confirm_leaving
     */
    internal virtual bool has_unapplied_changes { get { return false; } }

    /**
     * Asks what to do with any changes before leaving this pane.
     *
     * Called when attempting to close the editor while {@link
     * has_unapplied_changes} is true.
     */
    internal virtual async void confirm_leaving(bool close_editor) {
        // Nothing to ask by default
    }

    /**
     * Cancels this pane's current operation, any.
     *
     * Sets {@link is_operation_running} to false and if {@link
     * op_cancellable} is not null, it is cancelled and replaced with
     * a new instance.
     */
    internal void cancel_operation() {
        this.is_operation_running = false;
        if (this.op_cancellable != null) {
            this.op_cancellable.cancel();
            this.op_cancellable = new GLib.Cancellable();
        }
    }
}


/**
 * Interface for editor panes that display a specific account.
 */
internal interface Accounts.AccountPane : EditorPane {


    /** Account being displayed by this pane. */
    internal abstract Gale.AccountInformation account { get; protected set; }


    /**
     * Connects to account signals.
     *
     * Implementing classes should call this in their constructor.
     */
    protected void connect_account_signals() {
        this.account.changed.connect(on_account_changed);
        update_header();
    }

    /**
     * Disconnects from account signals.
     *
     * Implementing classes should call this in their destructor.
     */
    protected void disconnect_account_signals() {
        this.account.changed.disconnect(on_account_changed);
    }

    private void on_account_changed() {
        update_header();
    }

    /** Updates the pane's title for the account's current name. */
    protected virtual void update_header() {
        this.title = this.account.display_name;
    }

}

/**
 * Interface for editor panes that support undoing/redoing user actions.
 */
internal interface Accounts.CommandPane : EditorPane {


    /** Stack for the user's commands. */
    internal abstract Application.CommandStack commands { get; protected set; }


    /** Un-does the last user action, if enabled. */
    internal virtual void undo() {
        this.commands.undo.begin(null);
    }

    /** Re-does the last user action, if enabled. */
    internal virtual void redo() {
        this.commands.redo.begin(null);
    }

    /**
     * Connects to command stack signals.
     *
     * Implementing classes should call this in their constructor.
     */
    protected void connect_command_signals() {
        this.commands.executed.connect(on_command);
        this.commands.undone.connect(on_command);
        this.commands.redone.connect(on_command);
    }

    /**
     * Disconnects from command stack signals.
     *
     * Implementing classes should call this in their destructor.
     */
    protected void disconnect_command_signals() {
        this.commands.executed.disconnect(on_command);
        this.commands.undone.disconnect(on_command);
        this.commands.redone.disconnect(on_command);
    }

    /**
     * Called when a command is executed, undone or redone.
     *
     * By default, calls {@link Accounts.Editor.update_command_actions}.
     */
    protected virtual void command_executed() {
        this.editor.update_command_actions();
    }

    private void on_command() {
        command_executed();
    }

}
