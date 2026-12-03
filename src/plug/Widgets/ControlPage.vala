/*
 * SPDX-License-Identifier: LGPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 *                         2015 Adam Bieńkowski
 */

public class PC.Widgets.ControlPage : Switchboard.SettingsPage {
    public weak Act.User user { get; construct; }
    public Gtk.Stack stack;
    private TimeLimitView time_limit_view;
    private AppsBox apps_box;

    public ControlPage (Act.User user) {
        var header = _("Other Accounts");
        var description = _("Supervise and manage device usage with limits on Screen Time, websites, and apps.");

        if (Utils.get_current_user () == user) {
            header = _("My Account");
            description = _("Manage your own device usage by setting limits on Screen Time, websites, and apps.");
        }

        Object (
            activatable: false,
            description: description,
            header: header,
            title: user.get_real_name (),
            with_avatar: true,
            user: user
        );
    }
    construct {
        time_limit_view = new TimeLimitView (user);
        var internet_box = new InternetBox (user);
        apps_box = new AppsBox (user);

        stack = new Gtk.Stack ();
        stack.add_titled (time_limit_view, "general", _("Screen Time"));
        stack.add_titled (internet_box, "internet", _("Internet"));
        stack.add_titled (apps_box, "apps", _("Applications"));

        var switcher = new Gtk.StackSwitcher () {
            halign = CENTER,
            margin_bottom = 12,
            stack = stack
        };

        var size_group = new Gtk.SizeGroup (HORIZONTAL);

        unowned var switcher_child = switcher.get_first_child ();
        while (switcher_child != null) {
            size_group.add_widget (switcher_child);
            switcher_child = switcher_child.get_next_sibling ();
        }

        var lock_button = new Gtk.LockButton (Utils.get_permission ());

        var infobar_label = new Gtk.Label (_("Some settings require administrator rights to be changed")) {
            wrap = true
        };

        var infobar = new Gtk.InfoBar () {
            margin_bottom = 9
        };
        infobar.add_css_class (Granite.STYLE_CLASS_FRAME);
        infobar.add_child (infobar_label);
        infobar.add_action_widget (lock_button, 1);

        var box = new Gtk.Box (VERTICAL, 0);
        box.append (infobar);
        box.append (switcher);
        box.append (stack);

        child = box;
        show_end_title_buttons = true;

        unowned var permission = Utils.get_permission ();
        permission.bind_property ("allowed", apps_box, "sensitive", SYNC_CREATE);
        permission.bind_property ("allowed", infobar, "revealed", SYNC_CREATE | INVERT_BOOLEAN);
        permission.bind_property ("allowed", internet_box, "sensitive", SYNC_CREATE);
        permission.bind_property ("allowed", time_limit_view, "sensitive", SYNC_CREATE);

        update_user ();
    }

    public void update_user () {
        title = user.get_real_name ();
        status = user.get_user_name ();

        try {
            avatar_paintable = Gdk.Texture.from_filename (user.get_icon_file ());
        } catch (Error e) {
            critical (e.message);
        }
    }
}
