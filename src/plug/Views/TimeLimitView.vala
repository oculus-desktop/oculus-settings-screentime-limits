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

    public weak Act.User user { get; construct; }

    private Gtk.Switch enable_switch;
    private Granite.TimePicker picker_from;
    private Granite.TimePicker picker_to;
    private Granite.HeaderLabel label;
    private Mct.Manager? malcontent = null;
    private bool loading = false;
    private bool daemon_active = true;

    public TimeLimitView (Act.User user) {
        Object (user: user);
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

        orientation = VERTICAL;
        spacing = 24;
        append (grid);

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

        init_malcontent.begin ();
    }

    private void update_label () {
        if (enable_switch.active) {
            ///TRANSLATORS: %s is the user's name
            label.secondary_text = _("%s will only be able to log in during this time each day, and will be automatically logged out once this period ends:").printf (
                user.get_real_name ()
            );
        } else {
            label.secondary_text = _("Screen Time is not limited.");
        }
    }

    private async void init_malcontent () {
        try {
            malcontent = new Mct.Manager (yield GLib.Bus.@get (GLib.BusType.SYSTEM));
        } catch (Error e) {
            warning ("Unable to init malcontent support: %s", e.message);
            sensitive = false;
            return;
        }

        malcontent.session_limits_changed.connect ((uid) => {
            if (uid == user.uid) {
                load_limits.begin ();
            }
        });

        yield load_limits ();
    }

    private async void load_limits () {
        try {
            var limits = yield malcontent.get_session_limits_async (user.uid, Mct.ManagerGetValueFlags.NONE, null);

            uint start, end;
            bool scheduled = limits.get_daily_schedule (out start, out end);

            loading = true;
            enable_switch.active = scheduled && limits.is_enabled ();
            if (scheduled) {
                picker_from.time = time_of_day (start);
                picker_to.time = time_of_day (end);
            }
            loading = false;
        } catch (Error e) {
            loading = false;
            warning ("Unable to get malcontent session limits: %s", e.message);
        }
    }

    // Called by ControlPage when the whole restriction set is toggled
    public void set_active (bool active) {
        daemon_active = active;
        apply_limits ();
    }

    private void apply_limits () {
        if (loading || malcontent == null || !Utils.get_permission ().get_allowed ()) {
            return;
        }

        var enforced = enable_switch.active && daemon_active;

        var builder = new Mct.SessionLimitsBuilder ();
        builder.set_daily_schedule (
            enforced,
            seconds_of_day (picker_from.time),
            end_seconds_of_day (picker_to.time)
        );

        malcontent.set_session_limits_async.begin (
            user.uid, builder.end (), Mct.ManagerSetValueFlags.INTERACTIVE, null, (obj, res) => {
                try {
                    malcontent.set_session_limits_async.end (res);
                } catch (Error e) {
                    warning ("Unable to set malcontent session limits: %s", e.message);
                }
            }
        );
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
