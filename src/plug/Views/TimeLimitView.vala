/*
 * SPDX-License-Identifier: LGPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 *                         2015 Adam Bieńkowski
 *
 * Oculus Desktop: Screen Time is stored via malcontent session limits
 * (AccountsService + malcontent-timerd, state in /var), not /etc/security/time.conf.
 * malcontent supports a single daily schedule, so different weekend hours are kept by oculus-familyd, which writes
 * the day's into malcontent ("week" policy).
 */

public class PC.Widgets.TimeLimitView : Gtk.Box {
    private const uint SECS_PER_DAY = 24 * 60 * 60;
    /* What the list of daily limits offers, in minutes */
    private const int[] MINUTES = { 15, 30, 45, 60, 90, 120, 150, 180, 240, 300, 360, 480 };

    public PC.Backend backend { get; construct; }
    public string person { get; set construct; }

    private Gtk.Switch weekend_switch;
    private Gtk.Grid weekend_grid;
    private Gtk.Box weekend_row;
    private Granite.TimePicker weekend_from;
    private Granite.TimePicker weekend_to;
    private Gtk.DropDown weekend_choice;
    private Gtk.Switch enable_switch;
    private Granite.TimePicker picker_from;
    private Granite.TimePicker picker_to;
    private Granite.HeaderLabel label;
    private bool loading = false;
    private Gtk.Switch budget_switch;
    private Gtk.DropDown budget_choice;
    private Gtk.StringList budget_names;
    private Gtk.Label used_label;
    private Granite.HeaderLabel budget_label;
    private int[] budgets = {};

    public TimeLimitView (PC.Backend backend, string person) {
        Object (backend: backend, person: person);
    }

    construct {
        enable_switch = new Gtk.Switch () {
            valign = START
        };

        picker_from = new Granite.TimePicker () {
            hexpand = true,
            margin_end = 6,
            time = time_of_day (0)
        };

        var from_label = new Gtk.Label (_("From:")) {
            mnemonic_widget = picker_from
        };

        weekend_from = new Granite.TimePicker () {
            hexpand = true,
            margin_end = 6,
            time = time_of_day (0)
        };
        weekend_to = new Granite.TimePicker () {
            hexpand = true,
            time = time_of_day (SECS_PER_DAY - 1)
        };
        var weekend_from_label = new Gtk.Label (_("From:")) {
            mnemonic_widget = weekend_from
        };
        var weekend_to_label = new Gtk.Label (_("To:")) {
            mnemonic_widget = weekend_to
        };

        picker_to = new Granite.TimePicker () {
            hexpand = true,
            time = time_of_day (SECS_PER_DAY - 1)
        };

        var to_label = new Gtk.Label (_("To:")) {
            mnemonic_widget = picker_to
        };

        label = new Granite.HeaderLabel (_("Daily Schedule")) {
            hexpand = true,
            mnemonic_widget = enable_switch
        };

        var duration_box = new Gtk.Box (HORIZONTAL, 6) {
            margin_top = 12
        };
        // Which days each row is for, once they differ
        var day_labels = new Gtk.SizeGroup (HORIZONTAL);
        var weekdays_label = new Gtk.Label (_("Weekdays")) {
            xalign = 0,
            margin_end = 6
        };
        var weekend_label = new Gtk.Label (_("Weekends")) {
            xalign = 0,
            margin_end = 6
        };
        day_labels.add_widget (weekdays_label);
        day_labels.add_widget (weekend_label);
        duration_box.append (weekdays_label);
        duration_box.append (from_label);
        duration_box.append (picker_from);
        duration_box.append (to_label);
        duration_box.append (picker_to);

        weekend_row = new Gtk.Box (HORIZONTAL, 6) {
            margin_top = 6
        };
        weekend_row.append (weekend_label);
        weekend_row.append (weekend_from_label);
        weekend_row.append (weekend_from);
        weekend_row.append (weekend_to_label);
        weekend_row.append (weekend_to);

        weekend_switch = new Gtk.Switch () {
            valign = START
        };
        var weekend_header = new Granite.HeaderLabel (_("Different on Weekends")) {
            hexpand = true,
            mnemonic_widget = weekend_switch,
            secondary_text = _("Weekend hours end on Friday and Saturday nights, and the weekend’s time per day is for Saturday and Sunday")
        };
        weekend_grid = new Gtk.Grid () {
            column_spacing = 12,
            // Until the family service has said it can keep them
            visible = false
        };
        weekend_grid.attach (weekend_header, 0, 0);
        weekend_grid.attach (weekend_switch, 1, 0);

        var grid = new Gtk.Grid () {
            column_spacing = 12
        };
        grid.attach (label, 0, 0);
        grid.attach (enable_switch, 1, 0);
        grid.attach (duration_box, 0, 2, 2);
        grid.attach (weekend_row, 0, 3, 2);

        budget_switch = new Gtk.Switch () {
            valign = START
        };
        budget_label = new Granite.HeaderLabel (_("Time per Day")) {
            hexpand = true,
            mnemonic_widget = budget_switch
        };
        budget_names = new Gtk.StringList (null);
        budget_choice = new Gtk.DropDown (budget_names, null);
        weekend_choice = new Gtk.DropDown (budget_names, null);
        var budget_days = new Gtk.SizeGroup (HORIZONTAL);
        var budget_weekdays_label = new Gtk.Label (_("Weekdays")) {
            xalign = 0,
            margin_end = 6,
            mnemonic_widget = budget_choice
        };
        var budget_weekend_label = new Gtk.Label (_("Weekends")) {
            xalign = 0,
            margin_end = 6,
            mnemonic_widget = weekend_choice
        };
        budget_days.add_widget (budget_weekdays_label);
        budget_days.add_widget (budget_weekend_label);
        var budget_box = new Gtk.Box (HORIZONTAL, 6) {
            margin_top = 12
        };
        budget_box.append (budget_weekdays_label);
        budget_box.append (budget_choice);
        var weekend_budget_box = new Gtk.Box (HORIZONTAL, 6) {
            margin_top = 6
        };
        weekend_budget_box.append (budget_weekend_label);
        weekend_budget_box.append (weekend_choice);
        foreach (var minutes in MINUTES) {
            add_budget (minutes);
        }
        used_label = new Gtk.Label (null) {
            xalign = 0,
            margin_top = 6,
            visible = false
        };
        used_label.add_css_class (Granite.CssClass.DIM);

        var budget_grid = new Gtk.Grid () {
            column_spacing = 12
        };
        budget_grid.attach (budget_label, 0, 0);
        budget_grid.attach (budget_switch, 1, 0);
        budget_grid.attach (budget_box, 0, 1, 2);
        budget_grid.attach (weekend_budget_box, 0, 2, 2);
        budget_grid.attach (used_label, 0, 3, 2);

        orientation = VERTICAL;
        spacing = 24;
        append (weekend_grid);
        append (grid);
        append (budget_grid);

        foreach (unowned var widget in new Gtk.Widget[] { weekdays_label, weekend_row, budget_weekdays_label,
                                                         weekend_budget_box }) {
            weekend_switch.bind_property ("active", widget, "visible", SYNC_CREATE);
        }
        budget_switch.bind_property ("active", weekend_choice, "sensitive", SYNC_CREATE);
        weekend_choice.selected = position_of (120);
        weekend_choice.notify["selected"].connect (apply_limits);
        weekend_switch.notify["active"].connect (() => {
            if (loading) {
                return;
            }
            if (weekend_switch.active) {
                // Starts from the hours there already are
                loading = true;
                weekend_from.time = picker_from.time;
                weekend_to.time = picker_to.time;
                weekend_choice.selected = budget_choice.selected;
                loading = false;
            }
            save.begin (true);
        });
        weekend_from.time_changed.connect (apply_limits);
        weekend_to.time_changed.connect (apply_limits);

        budget_switch.bind_property ("active", budget_choice, "sensitive", SYNC_CREATE);
        budget_choice.selected = position_of (120);
        budget_switch.notify["active"].connect (() => {
            update_label ();
            apply_limits ();
        });
        budget_choice.notify["selected"].connect (apply_limits);

        enable_switch.bind_property ("active", from_label, "sensitive", SYNC_CREATE);
        enable_switch.bind_property ("active", picker_from, "sensitive", SYNC_CREATE);
        enable_switch.bind_property ("active", to_label, "sensitive", SYNC_CREATE);
        enable_switch.bind_property ("active", picker_to, "sensitive", SYNC_CREATE);
        foreach (unowned var widget in new Gtk.Widget[] { weekend_from_label, weekend_from, weekend_to_label,
                                                         weekend_to }) {
            enable_switch.bind_property ("active", widget, "sensitive", SYNC_CREATE);
        }

        update_label ();
        enable_switch.notify["active"].connect (() => {
            update_label ();
            apply_limits ();
        });
        picker_from.time_changed.connect (apply_limits);
        picker_to.time_changed.connect (apply_limits);

        notify["person"].connect (update_label);
        backend.changed.connect (() => {
            // Weekend hours are saved in two steps, and read again after them
            if (backend.saving == 0) {
                load_limits.begin ();
            }
        });
        load_limits.begin ();
    }

    private void add_budget (int minutes) {
        budgets += minutes;
        budget_names.append (duration (minutes));
    }

    /* Where `minutes` is in the list, adding it if another program set it */
    private uint position_of (int minutes) {
        for (var i = 0; i < budgets.length; i++) {
            if (budgets[i] == minutes) {
                return i;
            }
        }
        add_budget (minutes);
        return budgets.length - 1;
    }

    private static string duration (int minutes) {
        var hours = ngettext ("%d hour", "%d hours", minutes / 60).printf (minutes / 60);
        var rest = ngettext ("%d minute", "%d minutes", minutes % 60).printf (minutes % 60);
        if (minutes < 60) {
            return rest;
        }
        return minutes % 60 == 0 ? hours : "%s %s".printf (hours, rest);
    }

    private void update_label () {
        budget_label.secondary_text = budget_switch.active
            ///TRANSLATORS: %s is the user's name
            ? _("%s can use the computer for this long each day, not counting time it is locked or asleep:").printf (person)
            : _("No daily time limit.");
        if (enable_switch.active) {
            ///TRANSLATORS: %s is the user's name
            label.secondary_text = _("%s can only use the computer during this time each day. The screen locks when it ends, and they are signed out 10 minutes later:").printf (
                person
            );
        } else {
            label.secondary_text = _("Screen Time is not limited.");
        }
    }

    private async void load_limits () {
        try {
            var limits = Mct.SessionLimits.deserialize (yield backend.get_policy ("limits"), 0);

            Variant? week = null;
            try {
                week = yield backend.get_policy ("week");
            } catch (Error e) {
                debug ("No weekend hours: %s", e.message);
            }

            uint start = 0, end = SECS_PER_DAY, daily = 0;
            bool scheduled = limits.get_daily_schedule (out start, out end);
            bool budgeted = limits.get_daily_limit (out daily);
            bool enabled = limits.is_enabled ();
            scheduled = scheduled && enabled;
            budgeted = budgeted && enabled;

            loading = true;
            weekend_grid.visible = week != null;
            var split = week != null && week.n_children () > 0;
            weekend_switch.active = split;
            if (split) {
                // malcontent only holds today's
                scheduled = week.lookup_value ("Scheduled", VariantType.BOOLEAN).get_boolean ();
                budgeted = week.lookup_value ("Budgeted", VariantType.BOOLEAN).get_boolean ();
                week.lookup_value ("Weekend", new VariantType ("(uuu)")).get ("(uuu)", out start, out end, out daily);
                show_hours (weekend_from, weekend_to, weekend_choice, start, end, daily);
                week.lookup_value ("Weekdays", new VariantType ("(uuu)")).get ("(uuu)", out start, out end, out daily);
            }
            enable_switch.active = scheduled;
            budget_switch.active = budgeted;
            show_hours (picker_from, picker_to, budget_choice, start, end, daily);
            loading = false;

            var used = yield backend.used_today ();
            used_label.visible = used >= 0 && (split || limits.is_enabled ());
            used_label.label = _("Used today: %s").printf (duration ((int) (used / 60)));
        } catch (Error e) {
            loading = false;
            warning ("Unable to get the session limits: %s", e.message);
        }
    }

    /* A limit that isn't set comes as 0: the widgets then keep what they show */
    private void show_hours (Granite.TimePicker from, Granite.TimePicker to, Gtk.DropDown choice, uint start, uint end,
                             uint daily) {
        if (end > start) {
            from.time = time_of_day (start);
            to.time = time_of_day (end);
        }
        if (daily >= 60) {
            choice.selected = position_of ((int) daily / 60);
        }
    }

    private void apply_limits () {
        if (!loading) {
            save.begin (false);
        }
    }

    /* One day's hours as the family service keeps them; an end before the start is read as "until midnight" */
    private Variant hours (Granite.TimePicker from, Granite.TimePicker to, Gtk.DropDown choice) {
        var start = seconds_of_day (from.time);
        var end = end_seconds_of_day (to.time);
        return new Variant ("(uuu)", start, end > start ? end : SECS_PER_DAY, (uint) budgets[choice.selected] * 60);
    }

    /* `switched` when the weekend hours were turned on or off */
    private async void save (bool switched) {
        // Everything is taken from the widgets before the first wait
        var split = weekend_switch.active;

        var builder = new Mct.SessionLimitsBuilder ();
        var start = seconds_of_day (picker_from.time);
        var end = end_seconds_of_day (picker_to.time);
        builder.set_daily_schedule (enable_switch.active, start, end > start ? end : SECS_PER_DAY);
        builder.set_daily_limit (budget_switch.active, budgets[budget_choice.selected] * 60);
        var limits = builder.end ().serialize ();

        var week = new VariantBuilder (new VariantType ("a{sv}"));
        if (split) {
            week.add ("{sv}", "Scheduled", new Variant.boolean (enable_switch.active));
            week.add ("{sv}", "Budgeted", new Variant.boolean (budget_switch.active));
            week.add ("{sv}", "Weekdays", hours (picker_from, picker_to, budget_choice));
            week.add ("{sv}", "Weekend", hours (weekend_from, weekend_to, weekend_choice));
        }
        var plan = week.end ();

        try {
            if (split || switched) {
                yield backend.set_policy ("week", plan, { "Scheduled", "Budgeted", "Weekdays", "Weekend" });
            }
            if (!split) {
                yield backend.set_policy ("limits", limits, { "LimitType", "DailySchedule", "DailyLimit" });
            }
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            backend.failed (e.message);
        }
        if ((split || switched) && backend.saving == 0) {
            yield load_limits ();
        }
    }

    private static uint seconds_of_day (GLib.DateTime dt) {
        return dt.get_hour () * 3600 + dt.get_minute () * 60;
    }

    // 23:59 (the picker's end-of-day default) means "until midnight"
    private static uint end_seconds_of_day (GLib.DateTime dt) {
        var secs = seconds_of_day (dt);
        return (secs >= SECS_PER_DAY - 60) ? SECS_PER_DAY : secs;
    }

    private static GLib.DateTime time_of_day (uint secs) {
        if (secs >= SECS_PER_DAY) {
            secs = SECS_PER_DAY - 60;
        }

        var now = new GLib.DateTime.now_local ();
        return new GLib.DateTime.local (
            now.get_year (), now.get_month (), now.get_day_of_month (),
            (int) (secs / 3600), (int) ((secs % 3600) / 60), 0
        );
    }
}
