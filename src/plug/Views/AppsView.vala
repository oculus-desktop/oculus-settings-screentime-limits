/*
 * SPDX-License-Identifier: LGPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 *                         2015 Adam Bieńkowski
 */

public class PC.Widgets.AppsBox : Gtk.Grid {
    private List<PC.Widgets.AppRow> entries;
    public Act.User user { get; construct; }

    private Gtk.ListBox list_box;
    private AppChooser apps_dialog;
    private Gtk.Button clear_button;

    private Mct.Manager? malcontent = null;
    private bool loading = false;

    public AppsBox (Act.User user) {
        Object (user: user);
    }

    construct {
        entries = new List<PC.Widgets.AppRow> ();

        column_spacing = 12;

        var header_label = new Granite.HeaderLabel (_("Blocked Apps"));

        list_box = new Gtk.ListBox ();
        list_box.add_css_class (Granite.STYLE_CLASS_RICH_LIST);

        var scrolled = new Gtk.ScrolledWindow () {
            child = list_box,
            hexpand = true,
            vexpand = true
        };

        var add_label = new Gtk.Label (_("Add Blocked App…"));
        var add_image = new Gtk.Image.from_icon_name ("application-add-symbolic");

        var add_button_box = new Gtk.Box (HORIZONTAL, 3);
        add_button_box.append (add_image);
        add_button_box.append (add_label);

        var add_button = new Gtk.Button () {
            child = add_button_box,
            has_frame = false
        };
        add_label.mnemonic_widget = add_button;

        clear_button = new Gtk.Button.from_icon_name ("edit-clear-all-symbolic") {
            sensitive = false,
            tooltip_text = _("Clear All")
        };
        clear_button.clicked.connect (on_clear_button_clicked);

        apps_dialog = new AppChooser () {
            transient_for = ((Gtk.Application) Application.get_default ()).active_window
        };
        apps_dialog.app_chosen.connect (load_info);

        var toolbar = new Gtk.ActionBar ();
        toolbar.add_css_class (Granite.STYLE_CLASS_FLAT);
        toolbar.pack_start (add_button);
        toolbar.pack_end (clear_button);

        var main_box = new Gtk.Box (VERTICAL, 0);
        main_box.append (scrolled);
        main_box.append (toolbar);

        var frame = new Gtk.Frame (null) {
            child = main_box,
            margin_bottom = 6
        };
        frame.add_css_class (Granite.STYLE_CLASS_VIEW);

        row_spacing = 6;
        attach (header_label, 0, 0, 2);
        attach (frame, 0, 1, 2);

        load_existing.begin ();

        add_button.clicked.connect (apps_dialog.present);
    }

    private void on_clear_button_clicked () {
        foreach (weak PC.Widgets.AppRow entry in entries) {
            Idle.add (() => {
                entry.deleted ();
                return false;
            });
        }
    }

    private void load_info (AppInfo info) {
        if (get_info_loaded (info)) {
            return;
        }

        var row = new PC.Widgets.AppRow.with_delete_button (info);
        row.deleted.connect (on_deleted);

        entries.append (row);
        list_box.append (row);
        update_targets ();
    }

    private bool get_info_loaded (AppInfo info) {
        foreach (var entry in entries) {
            if (entry.app_info.equal (info)) {
                return true;
            }
        }

        return false;
    }

    private void on_deleted (PC.Widgets.AppRow row) {
        entries.remove (row);
        list_box.remove (row);
        row.destroy ();
        update_targets ();
    }

    private void update_targets () {
        update_sensitivity ();

        if (loading || malcontent == null || !Utils.get_permission ().get_allowed ()) {
            return;
        }

        var app_filter_builder = new Mct.AppFilterBuilder ();

        foreach (var entry in entries) {
            if (entry.is_flatpak) {
                var flatpak_ref = entry.flatpak_ref;
                if (flatpak_ref != null) {
                    app_filter_builder.blocklist_flatpak_ref (flatpak_ref);
                }
            } else {
                // Only honoured by malcontent-aware launchers; apps on Oculus are Flatpaks
                app_filter_builder.blocklist_path (exec_path (entry.app_info));
            }
        }

        try {
            malcontent.set_app_filter (user.uid, app_filter_builder.end (), Mct.ManagerSetValueFlags.INTERACTIVE);
        } catch (Error e) {
            warning ("Failed to set malcontent app filter: %s", e.message);
        }
    }

    private static string exec_path (AppInfo info) {
        var exec = info.get_executable ();
        if (exec.has_prefix (GLib.Path.DIR_SEPARATOR_S)) {
            return exec;
        }

        return Environment.find_program_in_path (exec) ?? exec;
    }

    private void update_sensitivity () {
        clear_button.sensitive = (entries.length () > 0);
    }

    private async void load_existing () {
        try {
            malcontent = new Mct.Manager (yield GLib.Bus.@get (GLib.BusType.SYSTEM));
        } catch (Error e) {
            warning ("Unable to init malcontent support: %s", e.message);
        }

        Mct.AppFilter? app_filter = null;

        if (malcontent != null) {
            try {
                app_filter = yield malcontent.get_app_filter_async (user.uid, Mct.ManagerGetValueFlags.NONE, null);
            } catch (Error e) {
                warning ("Unable to get malcontent app filter: %s", e.message);
            }
        }

        loading = true;
        foreach (unowned GLib.AppInfo info in AppInfo.get_all ()) {
            if (info.should_show () && app_filter != null && !app_filter.is_appinfo_allowed (info)) {
                load_info (info);
            }
        }
        loading = false;
    }
}
