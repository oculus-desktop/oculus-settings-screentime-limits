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
    private Gtk.DropDown age_dropdown;
    private bool updating_age = false;
    /* What the dropdown offers; 0 is no limit */
    private const uint[] AGES = { 0, 3, 7, 12, 16 };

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

        string[] ages = { _("Any age") };
        for (int i = 1; i < AGES.length; i++) {
            ages += _("Ages %u and under").printf (AGES[i]);
        }
        age_dropdown = new Gtk.DropDown.from_strings (ages) {
            valign = CENTER
        };
        age_dropdown.notify["selected"].connect (() => {
            if (!updating_age) {
                save_age.begin ();
            }
        });
        var age_label = new Granite.HeaderLabel (_("Age Rating")) {
            mnemonic_widget = age_dropdown,
            secondary_text = _("Apps rated for older ages can't be installed without permission"),
            hexpand = true
        };

        row_spacing = 6;
        attach (age_label, 0, 0);
        attach (age_dropdown, 1, 0);
        attach (header_label, 0, 1, 2);
        attach (frame, 0, 2, 2);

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

    /* The strongest of each kind of content an app may have to suit `age`, as malcontent writes it */
    private static Variant age_filter (uint age) {
        var values = new VariantBuilder (new VariantType ("a{ss}"));
        foreach (unowned var id in AppStream.ContentRating.get_all_rating_ids ()) {
            var value = AppStream.ContentRating.attribute_from_csm_age (id, age);
            if (value == AppStream.ContentRatingValue.UNKNOWN) {
                value = AppStream.ContentRatingValue.NONE;
            }
            values.add ("{ss}", id, value.to_string ());
        }
        return new Variant.tuple ({ new Variant.string ("oars-1.1"), values.end () });
    }

    /* The offered age closest to what a filter set elsewhere allows */
    private static uint age_index (Variant? filter) {
        if (filter == null || filter.get_child_value (1).n_children () == 0) {
            return 0;
        }
        var map = filter.get_child_value (1);
        uint age = 0;
        for (size_t i = 0; i < map.n_children (); i++) {
            var entry = map.get_child_value (i);
            var value = AppStream.ContentRatingValue.from_string (entry.get_child_value (1).get_string ());
            age = uint.max (age, AppStream.ContentRating.attribute_to_csm_age (
                entry.get_child_value (0).get_string (), value));
        }
        uint index = 1;
        for (int i = 1; i < AGES.length; i++) {
            if (AGES[i] <= age) {
                index = i;
            }
        }
        return index;
    }

    private async void save_age () {
        var age = AGES[age_dropdown.selected];
        var values = new VariantBuilder (new VariantType ("a{sv}"));
        if (age > 0) {
            values.add ("{sv}", "OarsFilter", age_filter (age));
        }
        try {
            yield backend.set_policy ("apps", values.end (), { "OarsFilter" });
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            backend.failed (e.message);
        }
    }

    /* Whether the blocked list names `key` */
    private static bool is_listed (Variant policy, string key) {
        var filter = policy.lookup_value ("AppFilter", new VariantType ("(bas)"));
        return filter != null && !filter.get_child_value (0).get_boolean ()
               && key in filter.get_child_value (1).get_strv ();
    }

    private async void load_existing () {
        try {
            apps = yield backend.get_apps ();
            var policy = yield backend.get_policy ("apps");
            var filter = Mct.AppFilter.deserialize (policy, 0);
            updating_age = true;
            age_dropdown.selected = age_index (policy.lookup_value ("OarsFilter", new VariantType ("(sa{ss})")));
            updating_age = false;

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
                // malcontent answers only about Flatpaks and programs: an Android app is looked up in the list itself
                if (app.app_ref.has_prefix ("android/") ? is_listed (policy, app.app_ref)
                    : app.app_ref != "" ? !filter.is_flatpak_ref_allowed (app.app_ref)
                                        : !filter.is_path_allowed (app.path)) {
                    add_row (app);
                }
            }
        } catch (Error e) {
            warning ("Unable to get the app filter: %s", e.message);
        }
    }
}
