/*
 * SPDX-License-Identifier: LGPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 *                         2015 Adam Bieńkowski
 *
 * Oculus Desktop: Screen Time is stored via malcontent session limits
 * (AccountsService + malcontent-timerd, state in /var), not /etc/security/time.conf.
 * malcontent supports a single daily schedule, so there is no weekday/weekend split.
 */

public class PC.Widgets.TimeLimitView : Gtk.Box {
    private const uint SECS_PER_DAY = 24 * 60 * 60;
    /* What the list of daily limits offers, in minutes */
    private const int[] MINUTES = { 15, 30, 45, 60, 90, 120, 150, 180, 240, 300, 360, 480 };

    public PC.Backend backend { get; construct; }
    public string person { get; set construct; }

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
        duration_box.append (from_label);
        duration_box.append (picker_from);
        duration_box.append (to_label);
        duration_box.append (picker_to);

        var grid = new Gtk.Grid () {
            column_spacing = 12
        };
        grid.attach (label, 0, 0);
        grid.attach (enable_switch, 1, 0);
        grid.attach (duration_box, 0, 2, 2);

        budget_switch = new Gtk.Switch () {
            valign = START
        };
        budget_label = new Granite.HeaderLabel (_("Time per Day")) {
            hexpand = true,
            mnemonic_widget = budget_switch
        };
        budget_names = new Gtk.StringList (null);
        budget_choice = new Gtk.DropDown (budget_names, null) {
            halign = START,
            margin_top = 12
        };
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
        budget_grid.attach (budget_choice, 0, 1, 2);
        budget_grid.attach (used_label, 0, 2, 2);

        orientation = VERTICAL;
        spacing = 24;
        append (grid);
        append (budget_grid);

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

        update_label ();
        enable_switch.notify["active"].connect (() => {
            update_label ();
            apply_limits ();
        });
        picker_from.time_changed.connect (apply_limits);
        picker_to.time_changed.connect (apply_limits);

        notify["person"].connect (update_label);
        backend.changed.connect (() => load_limits.begin ());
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

            uint start, end;
            bool scheduled = limits.get_daily_schedule (out start, out end);

            uint daily;
            bool budgeted = limits.get_daily_limit (out daily);

            loading = true;
            enable_switch.active = scheduled && limits.is_enabled ();
            if (scheduled) {
                picker_from.time = time_of_day (start);
                picker_to.time = time_of_day (end);
            }
            budget_switch.active = budgeted && limits.is_enabled ();
            if (budgeted && daily >= 60) {
                budget_choice.selected = position_of ((int) daily / 60);
            }
            loading = false;

            var used = yield backend.used_today ();
            used_label.visible = used >= 0 && limits.is_enabled ();
            used_label.label = _("Used today: %s").printf (duration ((int) (used / 60)));
        } catch (Error e) {
            loading = false;
            warning ("Unable to get the session limits: %s", e.message);
        }
    }

    private void apply_limits () {
        if (loading) {
            return;
        }

        var builder = new Mct.SessionLimitsBuilder ();
        builder.set_daily_schedule (
            enable_switch.active,
            seconds_of_day (picker_from.time),
            end_seconds_of_day (picker_to.time)
        );
        builder.set_daily_limit (budget_switch.active, budgets[budget_choice.selected] * 60);
        var limits = builder.end ();

        backend.set_policy.begin ("limits", limits.serialize (), { "LimitType", "DailySchedule", "DailyLimit" },
                                  (obj, res) => {
            try {
                backend.set_policy.end (res);
            } catch (Error e) {
                DBusError.strip_remote_error (e);
                backend.failed (e.message);
            }
        });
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
