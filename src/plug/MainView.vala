/*
 * SPDX-License-Identifier: LGPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 *                         2015 Adam Bieńkowski
 */

public class PC.MainBox : Gtk.Box {
    private Gtk.Stack stack;

    construct {
        stack = new Gtk.Stack ();

        var sidebar = new Switchboard.SettingsSidebar (stack) {
            show_title_buttons = true
        };

        var paned = new Gtk.Paned (HORIZONTAL) {
            start_child = sidebar,
            end_child = stack,
            shrink_start_child = false,
            shrink_end_child = false,
            resize_start_child = false,
            vexpand = true
        };

        var sss = SettingsSchemaSource.get_default ().lookup ("io.elementary.settings", true);
        if (sss != null && sss.has_key ("sidebar-position")) {
            var settings = new Settings ("io.elementary.settings");
            settings.bind ("sidebar-position", paned, "position", DEFAULT);
        }

        orientation = VERTICAL;
        append (paned);

        // Linking computers, where the family service is installed
        if (FamilyService.is_installed ()) {
            stack.add_titled (new Widgets.FamilyPage (), "family", _("Other Computers"));
            watch_devices.begin ();
        }

        unowned var user_manager = Act.UserManager.get_default ();
        user_manager.user_added.connect (add_user);
        user_manager.user_changed.connect (update_user);
        user_manager.user_removed.connect (remove_user);

        if (user_manager.is_loaded) {
            user_manager.list_users ().foreach ((user) => add_user (user));
        } else {
            user_manager.notify["is-loaded"].connect (() => {
                user_manager.list_users ().foreach ((user) => add_user (user));
            });
        }
    }

    /* The accounts supervised from here on linked computers */
    private async void watch_devices () {
        try {
            var service = yield FamilyService.get_default ();
            service.changed.connect (() => show_devices.begin (service));
            yield show_devices (service);
        } catch (Error e) {
            warning ("No family service: %s", e.message);
        }
    }

    private async void show_devices (FamilyService service) {
        var wanted = new GenericSet<string> (str_hash, str_equal);
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (yield service.get_state ());
            foreach (var element in parser.get_root ().get_object ().get_array_member ("devices").get_elements ()) {
                var device = element.get_object ();
                var id = device.get_string_member ("id");
                foreach (var user in device.get_array_member ("users").get_elements ()) {
                    var name = "remote:%s:%s".printf (id, user.get_string ());
                    wanted.add (name);
                    if (stack.get_child_by_name (name) == null) {
                        var backend = new PC.RemoteBackend (id, user.get_string ());
                        var page = new Widgets.ControlPage.remote (backend, device.get_string_member ("device-name"));
                        stack.add_titled (page, name, page.title);
                    }
                }
            }
        } catch (Error e) {
            warning ("Could not list the linked computers: %s", e.message);
            return;
        }

        // Computers no longer linked
        Gtk.Widget[] gone = {};
        for (var child = stack.get_first_child (); child != null; child = child.get_next_sibling ()) {
            var name = stack.get_page (child).name;
            if (name.has_prefix ("remote:") && !wanted.contains (name)) {
                gone += child;
            }
        }
        foreach (unowned var child in gone) {
            stack.remove (child);
        }
    }

    private void add_user (Act.User user) {
        // Not people: root (announced once something looks it up) and a parent's remote account
        if (user.system_account) {
            return;
        }

        if (stack.get_child_by_name (user.uid.to_string ()) != null) {
            return;
        }

        var page = new Widgets.ControlPage (user);
        stack.add_titled (page, user.uid.to_string (), page.title);
    }

    private void update_user (Act.User user) {
        var page = stack.get_child_by_name (user.uid.to_string ()) as Widgets.ControlPage;
        if (page != null) {
            page.update_user ();
        }
    }

    private void remove_user (Act.User user) {
        stack.remove (
            stack.get_child_by_name (user.uid.to_string ())
        );
    }
}
