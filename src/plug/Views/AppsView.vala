/*
 * SPDX-License-Identifier: LGPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 *                         2015 Adam Bieńkowski
 */

public class PC.Widgets.AppsBox : Gtk.Grid {
    public PC.Backend backend { get; construct; }

    private GenericArray<PC.Widgets.AppRow> entries = new GenericArray<PC.Widgets.AppRow> ();
    private GenericArray<PC.AppEntry> apps = new GenericArray<PC.AppEntry> ();
    private Gtk.ListBox list_box;
    private AppChooser? apps_dialog = null;
    private Gtk.Button add_button;
    private Gtk.Button clear_button;

    public AppsBox (PC.Backend backend) {
        Object (backend: backend);
    }

    construct {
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

        add_button = new Gtk.Button () {
            child = add_button_box,
            has_frame = false,
            sensitive = false
        };
        add_label.mnemonic_widget = add_button;

        clear_button = new Gtk.Button.from_icon_name ("edit-clear-all-symbolic") {
            sensitive = false,
            tooltip_text = _("Clear All")
        };
        clear_button.clicked.connect (on_clear_button_clicked);
        add_button.clicked.connect (() => {
            apps_dialog.transient_for = (Gtk.Window) get_root ();
            apps_dialog.present ();
        });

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

        backend.changed.connect (() => load_existing.begin ());
        load_existing.begin ();
    }

    private void on_clear_button_clicked () {
        remove_rows ();
        update_targets ();
    }

    private void remove_rows () {
        foreach (unowned var row in entries.data) {
            list_box.remove (row);
        }
        entries.remove_range (0, entries.length);
    }

    private void add_row (PC.AppEntry app) {
        foreach (unowned var row in entries.data) {
            if (row.app.key == app.key) {
                return;
            }
        }

        var row = new PC.Widgets.AppRow.with_delete_button (app);
        row.deleted.connect (on_deleted);
        entries.add (row);
        list_box.append (row);
        clear_button.sensitive = true;
    }

    private void on_deleted (PC.Widgets.AppRow row) {
        list_box.remove (row);
        entries.remove (row);
        update_targets ();
    }

    private void update_targets () {
        clear_button.sensitive = entries.length > 0;
        save.begin ();
    }

    /* The blocked entries for the apps shown here are replaced; what was blocked by other means stays */
    private async void save () {
        try {
            var listed = new GenericSet<string> (str_hash, str_equal);
            foreach (unowned var app in apps.data) {
                listed.add (app.key);
            }

            string[] blocked = {};
            var current = yield backend.get_policy ("apps");
            var filter = current.lookup_value ("AppFilter", new VariantType ("(bas)"));
            if (filter != null && !filter.get_child_value (0).get_boolean ()) {
                foreach (unowned var key in filter.get_child_value (1).get_strv ()) {
                    if (!listed.contains (key)) {
                        blocked += key;
                    }
                }
            }
            foreach (unowned var row in entries.data) {
                blocked += row.app.key;
            }

            var values = new VariantBuilder (new VariantType ("a{sv}"));
            values.add ("{sv}", "AppFilter", new Variant.tuple ({ new Variant.boolean (false), new Variant.strv (blocked) }));
            yield backend.set_policy ("apps", values.end (), { "AppFilter" });
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            backend.failed (e.message);
        }
    }

    private async void load_existing () {
        try {
            apps = yield backend.get_apps ();
            var filter = Mct.AppFilter.deserialize (yield backend.get_policy ("apps"), 0);

            if (apps_dialog != null) {
                apps_dialog.destroy ();
            }
            apps_dialog = new AppChooser (apps) {
                hide_on_close = true
            };
            apps_dialog.app_chosen.connect ((app) => {
                add_row (app);
                update_targets ();
            });
            add_button.sensitive = true;

            remove_rows ();
            clear_button.sensitive = false;
            foreach (unowned var app in apps.data) {
                if (app.app_ref != "" ? !filter.is_flatpak_ref_allowed (app.app_ref) : !filter.is_path_allowed (app.path)) {
                    add_row (app);
                }
            }
        } catch (Error e) {
            warning ("Unable to get the app filter: %s", e.message);
        }
    }
}
