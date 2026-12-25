/*
 * SPDX-License-Identifier: LGPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 *                         2015 Adam Bieńkowski
 */

public class PC.Widgets.ControlPage : Switchboard.SettingsPage {
    public PC.Backend backend { get; construct; }
    /* The account on this computer, or null for one on another */
    public weak Act.User? user { get; construct; }
    public Gtk.Stack stack;
    private TimeLimitView time_limit_view;
    private Gtk.InfoBar notice;
    private Gtk.Label notice_label;
    private string device_name = "";

    public ControlPage (Act.User user) {
        var header = _("Other Accounts");
        var description = _("Supervise and manage device usage with limits on Screen Time, websites, and apps.");

        if (Utils.get_current_user () == user) {
            header = _("My Account");
            description = _("Manage your own device usage by setting limits on Screen Time, websites, and apps.");
        }

        Object (
            activatable: false,
            backend: new PC.LocalBackend (user),
            description: description,
            header: header,
            title: user.get_real_name (),
            with_avatar: true,
            user: user
        );
    }

    /* An account on a computer managed from here; they are listed under its name */
    public ControlPage.remote (PC.RemoteBackend backend, string device_name) {
        Object (
            activatable: false,
            backend: backend,
            description: _("Limits on Screen Time, websites, and apps on %s. Changes apply there.").printf (device_name),
            header: device_name,
            title: backend.user_name,
            status: backend.user_name,
            with_avatar: true
        );
        this.device_name = device_name;

        var view_button = add_button (_("View Screen"));
        view_button.clicked.connect (() => {
            view_button.sensitive = false;
            view_screen.begin ((obj, res) => {
                view_screen.end (res);
                view_button.sensitive = true;
            });
        });
    }

    /* Opens a viewer on the other computer's screen. Its user is told while it is open. */
    private async void view_screen () {
        unowned var remote = (PC.RemoteBackend) backend;
        notice.revealed = false;
        try {
            var service = yield PC.FamilyService.get_default ();
            var answer = yield service.view_screen (remote.link_id, remote.user_name);
            yield PC.RemoteScreen.open (answer, _("%s’s screen").printf (title), () => {
                show_notice (_("Could not show the screen of %s.").printf (title), ERROR);
            });
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            show_notice (e.message, ERROR);
        }
    }

    construct {
        var person = user != null ? user.get_real_name () : title;
        time_limit_view = new TimeLimitView (backend, person);
        var internet_box = new InternetBox (backend);
        var apps_box = new AppsBox (backend);

        stack = new Gtk.Stack ();
        stack.add_titled (time_limit_view, "general", _("Screen Time"));
        stack.add_titled (internet_box, "internet", _("Internet"));
        stack.add_titled (apps_box, "apps", _("Applications"));
        stack.add_titled (new UsageView (backend), "usage", _("Activity"));
        // The lock is Family's, on the computer being supervised: an account here has no parent's AI settings
        if (user == null) {
            var ai_box = new AiBox (backend);
            stack.add_titled (ai_box, "ai", _("AI"));
            backend.bind_property ("can-edit", ai_box, "sensitive", SYNC_CREATE);
        }

        var switcher = new Gtk.StackSwitcher () {
            halign = CENTER,
            margin_bottom = 12,
            stack = stack
        };
        Marble.StackSwitcher.style (switcher);

        var size_group = new Gtk.SizeGroup (HORIZONTAL);

        unowned var switcher_child = switcher.get_first_child ();
        while (switcher_child != null) {
            size_group.add_widget (switcher_child);
            switcher_child = switcher_child.get_next_sibling ();
        }

        notice_label = new Gtk.Label ("") {
            wrap = true
        };
        notice = new Gtk.InfoBar () {
            margin_bottom = 9,
            revealed = false
        };
        notice.add_css_class (Granite.STYLE_CLASS_FRAME);
        notice.add_child (notice_label);

        var box = new Gtk.Box (VERTICAL, 0);
        box.append (notice);
        box.append (switcher);
        box.append (stack);

        child = box;
        show_end_title_buttons = true;

        backend.bind_property ("can-edit", apps_box, "sensitive", SYNC_CREATE);
        backend.bind_property ("can-edit", internet_box, "sensitive", SYNC_CREATE);
        backend.bind_property ("can-edit", time_limit_view, "sensitive", SYNC_CREATE);
        backend.failed.connect ((message) => show_notice (message, ERROR));

        if (user != null) {
            unowned var permission = Utils.get_permission ();
            notice_label.label = _("Some settings require administrator rights to be changed");
            notice.add_action_widget (new Gtk.LockButton (permission), 1);
            permission.bind_property ("allowed", notice, "revealed", SYNC_CREATE | INVERT_BOOLEAN);
            update_user ();
        }

        // Once constructed, so that the name of the computer is known
        if (user == null) {
            unowned var remote = (PC.RemoteBackend) backend;
            remote.changed.connect (on_remote_loaded);
            // Whenever the page is shown again, what it shows may be old
            map.connect (() => {
                if (remote.saving == 0) {
                    remote.load.begin ();
                }
            });
        }
    }

    private void on_remote_loaded () {
        unowned var remote = (PC.RemoteBackend) backend;
        if (remote.person_name != "") {
            title = remote.person_name;
            time_limit_view.person = remote.person_name;
        }
        avatar_paintable = remote.picture;
        notice.revealed = false;
        if (remote.offline && remote.fetched != null) {
            show_notice (_("%s can't be reached. It has to be online to change these settings. Last read: %s")
                .printf (device_name, Granite.DateTime.get_relative_datetime (remote.fetched)), WARNING);
        }
    }

    private void show_notice (string message, Gtk.MessageType type) {
        if (user == null) {
            notice_label.label = message;
            notice.message_type = type;
            notice.revealed = true;
        } else {
            warning (message);
        }
    }

    public void update_user () {
        title = user.get_real_name ();
        status = user.get_user_name ();
        time_limit_view.person = title;

        try {
            avatar_paintable = Gdk.Texture.from_filename (user.get_icon_file ());
        } catch (Error e) {
            critical (e.message);
        }
    }
}
