/*
 * SPDX-License-Identifier: LGPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 *
 * What AI a supervised account may use, on the parent's computer. Each feature is allowed on its own; nothing is until a
 * parent says so. Oculus Family applies it as a lock the account cannot change, and blocks Drift, Atelier, Cabinet and
 * the agent launcher until they are allowed. Only shown for an account on another computer.
 */

public class PC.Widgets.AiBox : Gtk.Box {
    private const string[] FEATURES = { "ask", "creative", "agents", "downloads", "cloud", "agent-installs" };

    public PC.Backend backend { get; construct; }

    private HashTable<string, Gtk.Switch> switches = new HashTable<string, Gtk.Switch> (str_hash, str_equal);
    private bool loading = false;

    public AiBox (PC.Backend backend) {
        Object (backend: backend, orientation: Gtk.Orientation.VERTICAL, spacing: 12);
    }

    construct {
        var intro = new Gtk.Label (_("Choose which AI features this account may use. Until you allow one, it is off and nothing about it is shown."))
        {
            wrap = true,
            xalign = 0
        };
        append (intro);

        var grid = new Gtk.Grid () {
            column_spacing = 12,
            row_spacing = 12
        };
        add_row (grid, 0, "ask", _("Chat and Ask"), _("Ask panels in apps, and the assistant."));
        add_row (grid, 1, "creative", _("Creative apps"), _("Drift, Atelier and Cabinet."));
        add_row (grid, 2, "agents", _("Agents"), _("The agent launcher and what it can run."));
        add_row (grid, 3, "downloads", _("Downloading models"), _("Models are large; each download needs approval."));
        add_row (grid, 4, "cloud", _("AI providers on the internet"), _("Claude, Gemini, GPT and Grok. What is asked is sent to the provider, and the person must agree each time."));
        add_row (grid, 5, "agent-installs", _("Installing coding agents"), _("Claude Code, Codex and others are programs from outside Oculus Desktop; each install needs approval."));
        append (grid);

        backend.changed.connect (() => refresh.begin ());
        map.connect (() => refresh.begin ());
        refresh.begin ();
    }

    private void add_row (Gtk.Grid grid, int row, string feature, string title, string description) {
        var name_label = new Gtk.Label (title) { xalign = 0, hexpand = true };
        name_label.add_css_class (Granite.STYLE_CLASS_H3_LABEL);
        var description_label = new Gtk.Label (description) { xalign = 0 };
        description_label.add_css_class (Granite.STYLE_CLASS_DIM_LABEL);
        var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        text.append (name_label);
        text.append (description_label);
        var toggle = new Gtk.Switch () { valign = Gtk.Align.CENTER };
        toggle.notify["active"].connect (() => {
            if (!loading) {
                save.begin ();
            }
        });
        switches[feature] = toggle;
        grid.attach (text, 0, row);
        grid.attach (toggle, 1, row);
    }

    private async void refresh () {
        try {
            var value = yield backend.get_policy ("ai");
            var allowed = value.lookup_value ("allowed", new VariantType ("as"));
            loading = true;
            foreach (unowned var feature in FEATURES) {
                switches[feature].active = allowed != null && feature in allowed.dup_strv ();
            }
            loading = false;
        } catch (Error e) {
            // A computer that does not know about AI features has none to show
            warning ("No AI policy: %s", e.message);
        }
    }

    private async void save () {
        string[] allowed = {};
        foreach (unowned var feature in FEATURES) {
            if (switches[feature].active) {
                allowed += feature;
            }
        }
        var values = new VariantDict ();
        values.insert_value ("allowed", new Variant.strv (allowed));
        try {
            yield backend.set_policy ("ai", values.end (), { "allowed" });
        } catch (Error e) {
            backend.failed (e.message);
            yield refresh ();
        }
    }
}
