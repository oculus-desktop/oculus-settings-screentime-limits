/*
 * SPDX-License-Identifier: LGPL-3.0-or-later
 * SPDX-FileCopyrightText: 2018-2023 elementary, Inc. (https://elementary.io)
 */

public class PC.Widgets.AppRow : Gtk.ListBoxRow {
    public signal void deleted ();

    public PC.AppEntry app { get; construct; }
    public bool has_delete { get; construct; default = false; }

    public AppRow (PC.AppEntry app) {
        Object (app: app);
    }

    public AppRow.with_delete_button (PC.AppEntry app) {
        Object (
            app: app,
            has_delete: true
        );
    }

    construct {
        var image = new Gtk.Image.from_gicon (app.icon) {
            pixel_size = 32
        };

        var app_name = new Gtk.Label (app.name) {
            xalign = 0
        };

        var app_comment = new Gtk.Label (app.description) {
            ellipsize = END,
            hexpand = true,
            xalign = 0
        };
        app_comment.add_css_class (Granite.STYLE_CLASS_SMALL_LABEL);

        var delete_button = new Gtk.Button.from_icon_name ("edit-delete-symbolic") {
            halign = END,
            hexpand = true,
            tooltip_text = _("Unblock %s").printf (app.name)
        };

        var main_grid = new Gtk.Grid () {
            column_spacing = 6
        };
        main_grid.attach (image, 0, 0, 1, 2);
        main_grid.attach (app_name, 1, 0);
        main_grid.attach (app_comment, 1, 1);

        if (has_delete) {
            main_grid.attach (delete_button, 2, 0, 1, 2);
        }

        child = main_grid;

        delete_button.clicked.connect (() => deleted ());
    }
}
