/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/* What an account used on one day: how long in each app, and when; for a supervised one also what was watched,
 * visited and opened */
public class PC.Widgets.UsageView : Gtk.Box {
    /* Shorter looks at something are left out of the timeline */
    private const int64 SHORTEST = 60;

    private class Span {
        public int64 start;
        public int64 end;
        public int64 used;
        public string id;
    }

    public PC.Backend backend { get; construct; }

    private Gtk.DropDown day_choice;
    private Gtk.StringList day_names;
    private string[] days = {};
    private Gtk.Label message;
    private Gtk.ListBox apps_list;
    private Gtk.ListBox timeline_list;
    private Gtk.Box content;
    private Gtk.Box activity_box;
    private Adw.PreferencesGroup record_group;
    private Adw.SwitchRow record_row;
    private Gtk.Label activity_message;
    private Gtk.ListBox activity_list;
    private bool loading = false;
    private bool filling = false;

    public UsageView (PC.Backend backend) {
        Object (backend: backend);
    }

    construct {
        var header = new Granite.HeaderLabel (_("App Usage")) {
            secondary_text = _("How long each app was in front. Commands run in Terminal and apps in the background aren't listed. Kept for four weeks."),
            hexpand = true
        };

        day_names = new Gtk.StringList (null);
        day_choice = new Gtk.DropDown (day_names, null) {
            halign = START
        };
        day_choice.notify["selected"].connect (() => {
            if (!filling) {
                load.begin ();
            }
        });

        message = new Gtk.Label (null) {
            wrap = true,
            xalign = 0,
            visible = false
        };
        message.add_css_class (Granite.CssClass.DIM);

        apps_list = new_list ();
        timeline_list = new_list ();

        content = new Gtk.Box (VERTICAL, 6);
        content.append (apps_list);
        content.append (new Granite.HeaderLabel (_("Timeline")) { margin_top = 18 });
        content.append (timeline_list);

        record_row = new Adw.SwitchRow () {
            title = _("Record Activity History"),
            subtitle = _("The videos, websites and files of this account. Only you can turn this off.")
        };
        record_row.notify["active"].connect (() => {
            if (!filling) {
                set_record.begin (record_row.active);
            }
        });
        record_group = new Adw.PreferencesGroup ();
        record_group.add (record_row);

        activity_message = new Gtk.Label (null) {
            wrap = true,
            xalign = 0
        };
        activity_message.add_css_class (Granite.CssClass.DIM);
        activity_list = new_list ();

        activity_box = new Gtk.Box (VERTICAL, 12) {
            margin_top = 18,
            visible = false
        };
        activity_box.append (new Granite.HeaderLabel (_("Videos, Websites and Files")) {
            secondary_text = _("As the apps on that account reported them. Files are listed by name.")
        });
        activity_box.append (record_group);
        activity_box.append (activity_message);
        activity_box.append (activity_list);

        orientation = VERTICAL;
        spacing = 12;
        append (header);
        append (day_choice);
        append (message);
        append (content);
        append (activity_box);

        // Whenever it is looked at again, more has been used
        map.connect (() => load.begin ());
    }

    private static Gtk.ListBox new_list () {
        var list = new Gtk.ListBox () {
            selection_mode = NONE
        };
        list.add_css_class (Granite.STYLE_CLASS_FRAME);
        return list;
    }

    private static string day_name (string date) {
        var now = new DateTime.now_local ();
        if (date == now.format ("%F")) {
            return _("Today");
        }
        if (date == now.add_days (-1).format ("%F")) {
            return _("Yesterday");
        }
        var parts = date.split ("-");
        if (parts.length != 3) {
            return date;
        }
        var day = new DateTime.local (int.parse (parts[0]), int.parse (parts[1]), int.parse (parts[2]), 12, 0, 0);
        return day.format (Granite.DateTime.get_default_date_format (true, true, false));
    }

    private static string duration (int64 seconds) {
        var minutes = (int) (seconds / 60);
        if (minutes < 1) {
            return _("Under a minute");
        }
        var rest = ngettext ("%d minute", "%d minutes", minutes % 60).printf (minutes % 60);
        if (minutes < 60) {
            return rest;
        }
        var hours = ngettext ("%d hour", "%d hours", minutes / 60).printf (minutes / 60);
        return minutes % 60 == 0 ? hours : "%s %s".printf (hours, rest);
    }

    private static string app_name (string id, string name) {
        switch (id) {
            case "":
                return _("Desktop");
            case "?":
                return _("Not reported");
            default:
                return name != "" ? name : id;
        }
    }

    private static Icon app_icon (string id, string icon, HashTable<string, AppEntry> apps) {
        if (id == "") {
            return new ThemedIcon ("user-desktop");
        }
        if (id == "?") {
            return new ThemedIcon ("dialog-question");
        }
        var app = apps[id];
        if (app != null) {
            return app.icon;
        }
        var theme = Gtk.IconTheme.get_for_display (Gdk.Display.get_default ());
        if (icon != "" && !Path.is_absolute (icon) && theme.has_icon (icon)) {
            return new ThemedIcon (icon);
        }
        return new ThemedIcon ("application-default-icon");
    }

    private async void load () {
        if (loading) {
            return;
        }
        loading = true;
        var index = day_choice.selected;
        // Today is asked for as "", so that it stays today past midnight
        var wanted = index > 0 && index < days.length ? days[index] : "";
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (yield backend.get_app_usage (wanted));
            var usage = parser.get_root ().get_object ();

            var apps = new HashTable<string, AppEntry> (str_hash, str_equal);
            // Kept in a variable: the loop only borrows what is in it
            var installed = yield backend.get_apps ();
            foreach (unowned var app in installed.data) {
                apps[app.id] = app;
            }

            fill_days (usage);
            fill (usage, apps);
            yield load_activity (wanted);
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            content.visible = false;
            activity_box.visible = false;
            message.label = _("What was used can't be read: %s").printf (e.message);
            message.visible = true;
        }
        loading = false;
    }

    private async void load_activity (string date) {
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (yield backend.get_activity (date));
            var activity = parser.get_root ().get_object ();

            // Only a parent on another computer has the say, and only where that computer knows of it
            var remote = backend is PC.RemoteBackend;
            if (remote) {
                var policy = yield backend.get_policy ("activity");
                var record = policy.lookup_value ("record", VariantType.BOOLEAN);
                filling = true;
                record_row.active = record == null || record.get_boolean ();
                filling = false;
                record_row.sensitive = backend.can_edit;
            }
            record_group.visible = remote;
            fill_activity (activity.get_array_member ("events"));
            // On this computer, accounts nobody supervises have nothing here
            activity_box.visible = remote || activity.get_array_member ("events").get_length () > 0;
        } catch (Error e) {
            debug ("No activity history: %s", e.message);
            activity_box.visible = false;
        }
    }

    private async void set_record (bool record) {
        var values = new VariantBuilder (VariantType.VARDICT);
        values.add ("{sv}", "record", new Variant.boolean (record));
        string[] keys = { "record" };
        try {
            yield backend.set_policy ("activity", values.end (), (owned) keys);
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            activity_message.label = _("The setting could not be changed: %s").printf (e.message);
            activity_message.visible = true;
            filling = true;
            record_row.active = !record;
            filling = false;
        }
    }

    private void fill_activity (Json.Array events) {
        activity_list.remove_all ();

        var clock = new GLib.Settings ("org.gnome.desktop.interface").get_string ("clock-format");
        var format = Granite.DateTime.get_default_time_format (clock == "12h", false);
        foreach (var element in events.get_elements ()) {
            var event = element.get_object ();
            // All of it is what programs on that account said: shown as plain text, and only web addresses open
            var url = event.get_string_member ("url");
            var title = event.get_string_member ("title");
            var app = event.get_string_member ("app-name");
            if (app == "") {
                app = event.get_string_member ("app");
            }
            var when = new DateTime.from_unix_local (event.get_int_member ("time")).format (format);
            var details = "%s · %s".printf (when, app);
            var web = url.has_prefix ("https://") || url.has_prefix ("http://");
            if (web) {
                details += "\n" + url;
            }

            var row = new Adw.ActionRow () {
                use_markup = false,
                title = title != "" ? title : url,
                subtitle = details,
                title_lines = 1,
                subtitle_lines = 2
            };
            row.add_prefix (new Gtk.Image.from_icon_name (
                event.get_string_member ("kind") == "video" ? "video-x-generic"
                : (event.get_string_member ("kind") == "file" ? "text-x-generic" : "web-browser-symbolic")
            ) { pixel_size = 24 });
            if (web) {
                var open = new Gtk.Button.from_icon_name ("adw-external-link-symbolic") {
                    valign = CENTER,
                    tooltip_text = _("Open in your browser")
                };
                open.add_css_class ("flat");
                open.clicked.connect (() => {
                    new Gtk.UriLauncher (url).launch.begin ((Gtk.Window) get_root (), null);
                });
                row.add_suffix (open);
            }
            activity_list.append (row);
        }

        activity_list.visible = events.get_length () > 0;
        activity_message.label = _("Nothing was recorded on this day.");
        activity_message.visible = !activity_list.visible;
    }

    private void fill_days (Json.Object usage) {
        var today = new DateTime.now_local ().format ("%F");
        string[] dates = { today };
        foreach (var element in usage.get_array_member ("days").get_elements ()) {
            if (element.get_string () < today) {
                dates += element.get_string ();
            }
        }

        var shown = usage.get_string_member ("date");
        filling = true;
        days = dates;
        string[] labels = {};
        var selected = 0;
        for (var i = 0; i < dates.length; i++) {
            labels += day_name (dates[i]);
            if (dates[i] == shown) {
                selected = i;
            }
        }
        day_names.splice (0, day_names.get_n_items (), labels);
        day_choice.selected = selected;
        filling = false;
    }

    private void fill (Json.Object usage, HashTable<string, AppEntry> apps) {
        apps_list.remove_all ();
        timeline_list.remove_all ();

        var names = new HashTable<string, string> (str_hash, str_equal);
        var icons = new HashTable<string, string> (str_hash, str_equal);
        var totals = usage.get_array_member ("apps");
        var longest = totals.get_length () > 0 ? totals.get_object_element (0).get_int_member ("seconds") : 0;
        foreach (var element in totals.get_elements ()) {
            var app = element.get_object ();
            var id = app.get_string_member ("id");
            var seconds = app.get_int_member ("seconds");
            names[id] = app_name (id, app.get_string_member ("name"));
            icons[id] = app.get_string_member ("icon");

            var name = new Gtk.Label (names[id]) {
                xalign = 0,
                hexpand = true,
                ellipsize = END
            };
            var time = new Gtk.Label (duration (seconds));
            time.add_css_class (Granite.CssClass.DIM);
            var bar = new Gtk.ProgressBar () {
                fraction = longest > 0 ? (double) seconds / longest : 0
            };

            var grid = new Gtk.Grid () {
                column_spacing = 12,
                row_spacing = 3,
                margin_top = 6,
                margin_bottom = 6,
                margin_start = 6,
                margin_end = 6
            };
            var image = new Gtk.Image.from_gicon (app_icon (id, icons[id], apps)) {
                pixel_size = 32
            };
            grid.attach (image, 0, 0, 1, 2);
            grid.attach (name, 1, 0);
            grid.attach (time, 2, 0);
            grid.attach (bar, 1, 1, 2);
            apps_list.append (new Gtk.ListBoxRow () { child = grid, activatable = false });
        }

        var spans = new GenericArray<Span> ();
        foreach (var element in usage.get_array_member ("timeline").get_elements ()) {
            var segment = element.get_object ();
            var start = segment.get_int_member ("start");
            var seconds = segment.get_int_member ("seconds");
            spans.add (new Span () {
                start = start, end = start + seconds, used = seconds, id = segment.get_string_member ("id")
            });
        }
        // Join what belongs together, leave out the glances, and join what that leaves side by side
        spans = join (spans);
        var long_enough = new GenericArray<Span> ();
        foreach (unowned var span in spans.data) {
            if (span.used >= SHORTEST) {
                long_enough.add (span);
            }
        }

        var clock = new GLib.Settings ("org.gnome.desktop.interface").get_string ("clock-format");
        var format = Granite.DateTime.get_default_time_format (clock == "12h", false);
        var shown = join (long_enough);
        foreach (unowned var span in shown.data) {
            var when = new Gtk.Label ("%s – %s".printf (
                new DateTime.from_unix_local (span.start).format (format),
                new DateTime.from_unix_local (span.end).format (format)
            )) {
                xalign = 0,
                width_chars = 18
            };
            when.add_css_class (Granite.CssClass.DIM);
            var row = new Gtk.Box (HORIZONTAL, 12) {
                margin_top = 6,
                margin_bottom = 6,
                margin_start = 6,
                margin_end = 6
            };
            row.append (when);
            row.append (new Gtk.Image.from_gicon (app_icon (span.id, icons[span.id] ?? "", apps)) { pixel_size = 16 });
            row.append (new Gtk.Label (names[span.id] ?? span.id) { xalign = 0, ellipsize = END });
            timeline_list.append (new Gtk.ListBoxRow () { child = row, activatable = false });
        }

        content.visible = totals.get_length () > 0;
        message.label = _("Nothing was recorded on this day. Apps are recorded for accounts with Screen Time limits, or managed from another computer.");
        message.visible = !content.visible;
    }

    private static GenericArray<Span> join (GenericArray<Span> spans) {
        var joined = new GenericArray<Span> ();
        foreach (unowned var span in spans.data) {
            if (joined.length > 0) {
                unowned var last = joined[joined.length - 1];
                if (last.id == span.id && span.start - last.end <= 2 * SHORTEST) {
                    last.end = span.end;
                    last.used += span.used;
                    continue;
                }
            }
            joined.add (new Span () { start = span.start, end = span.end, used = span.used, id = span.id });
        }
        return joined;
    }
}
