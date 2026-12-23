/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/* Requests waiting for this user's answer or a parent's, asking for a website by address, and whether this computer
 * holds other people's messages. */
public class PC.Widgets.Requests : Gtk.Box {
    private FamilyService? service = null;
    private Adw.PreferencesGroup list_group;
    private Gtk.Box website_box;
    private Gtk.Entry address_entry;
    private Gtk.Label website_status;
    private Adw.SwitchRow relay_row;
    private Gtk.Widget[] rows = {};
    private bool showing = false;

    construct {
        orientation = VERTICAL;
        spacing = 24;

        list_group = new Adw.PreferencesGroup () {
            title = _("Requests"),
            visible = false
        };

        address_entry = new Gtk.Entry () {
            hexpand = true,
            input_purpose = URL,
            placeholder_text = _("Web address, such as example.com")
        };
        var ask_button = new Gtk.Button.with_label (_("Ask a Parent")) {
            sensitive = false
        };
        address_entry.changed.connect (() => ask_button.sensitive = host_of (address_entry.text) != "");
        address_entry.activate.connect (() => ask_website.begin ());
        ask_button.clicked.connect (() => ask_website.begin ());

        var entry_box = new Gtk.Box (HORIZONTAL, 6);
        entry_box.append (address_entry);
        entry_box.append (ask_button);

        website_status = new Gtk.Label ("") {
            wrap = true,
            xalign = 0,
            visible = false
        };

        var website_group = new Adw.PreferencesGroup () {
            title = _("Request a Website"),
            description = _("Ask for a site that an app says it can't open")
        };
        website_box = new Gtk.Box (VERTICAL, 12) {
            visible = false
        };
        website_box.append (website_group);
        website_box.append (entry_box);
        website_box.append (website_status);

        relay_row = new Adw.SwitchRow () {
            title = _("Hold family requests for other devices"),
            subtitle = _("Keeps sealed messages for up to a day, for computers that are not on at the same time")
        };
        relay_row.notify["active"].connect (() => set_relaying.begin ());
        var relay_group = new Adw.PreferencesGroup ();
        relay_group.add (relay_row);

        append (list_group);
        append (website_box);
        append (relay_group);
    }

    public void connect_service (FamilyService service) {
        this.service = service;
        service.requests_changed.connect (() => refresh.begin ());
        service.changed.connect (() => refresh.begin ());
        refresh.begin ();
    }

    private async void refresh () {
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (yield service.get_state ());
            showing = true;
            relay_row.active = parser.get_root ().get_object ().get_boolean_member ("relaying");
            showing = false;

            website_box.visible = yield service.can_ask ();

            var requests = new Json.Parser ();
            requests.load_from_data (yield service.get_requests ());
            foreach (var row in rows) {
                list_group.remove (row);
            }
            rows = {};
            foreach (var element in requests.get_root ().get_array ().get_elements ()) {
                add_row (element.get_object ());
            }
            list_group.visible = rows.length > 0;
        } catch (Error e) {
            warning ("Could not read the requests: %s", e.message);
        }
    }

    private void add_row (Json.Object entry) {
        var request = entry.get_object_member ("request");
        var id = request.get_string_member ("id");
        var state = request.get_string_member ("state");
        var incoming = request.get_boolean_member ("incoming");

        // Answered ones need nothing more (a notification told of them), except one approved too late to take
        // effect by itself
        if (state != "waiting" && (incoming || state != "approved")) {
            return;
        }

        string what;
        switch (request.get_string_member ("kind")) {
            case "install":
                var age = request.has_member ("age") ? request.get_string_member ("age") : "";
                what = _("Install %s").printf (request.get_string_member ("message"));
                if (age != "" && age != "0") {
                    what = _("%s (ages %s and up)").printf (what, age);
                }
                break;
            case "website":
                what = _("Visit %s").printf (request.get_string_member ("detail"));
                break;
            case "ai":
                switch (request.get_string_member ("detail")) {
                    case "ask":
                        what = _("Use AI chat and Ask");
                        break;
                    case "creative":
                        what = _("Use the creative AI apps");
                        break;
                    case "agents":
                        what = _("Use AI agents");
                        break;
                    default:
                        what = _("Download AI models");
                        break;
                }
                break;
            case "app":
                what = _("Use %s").printf (request.get_string_member ("message"));
                break;
            case "time":
                var minutes = int.parse (request.get_string_member ("detail").split ("|")[0]);
                what = minutes == 0 ? _("The rest of the day")
                                    : ngettext ("%d more minute", "%d more minutes", minutes).printf (minutes);
                break;
            default:
                what = request.get_string_member ("message");
                break;
        }

        var row = new Adw.ActionRow () {
            title = Markup.escape_text (what),
            title_lines = 2
        };

        if (incoming) {
            row.subtitle = Markup.escape_text (
                _("%s, on %s").printf (request.get_string_member ("person"), entry.get_string_member ("device"))
            );
            var review = new Gtk.Button.with_label (_("Review…")) {
                valign = CENTER
            };
            review.clicked.connect (() => open_review.begin (id));
            row.add_suffix (review);
        } else {
            row.subtitle = state == "waiting" ? _("Waiting for a parent") : _("Approved. Try again.");
        }

        list_group.add (row);
        rows += row;
    }

    /* The window that shows a request, with Approve and Decline, is the family agent's */
    private async void open_review (string id) {
        try {
            var connection = yield Bus.get (BusType.SESSION);
            var parameters = new VariantBuilder (new VariantType ("av"));
            parameters.add ("v", new Variant.string (id));
            yield connection.call (
                "com.oculusdesktop.FamilyAgent", "/com/oculusdesktop/FamilyAgent",
                "org.freedesktop.Application", "ActivateAction",
                new Variant ("(sava{sv})", "review", parameters, null), null, NONE, -1
            );
        } catch (Error e) {
            warning ("Could not open the request: %s", e.message);
        }
    }

    /* The host in whatever was typed, or "" if there is none */
    private static string host_of (string text) {
        var address = text.strip ();
        if (address == "") {
            return "";
        }
        try {
            var uri = Uri.parse ("://" in address ? address : "http://" + address, NONE);
            unowned var host = uri.get_host ();
            return host != null && "." in host && !(" " in host) ? host.down () : "";
        } catch (Error e) {
            return "";
        }
    }

    private async void ask_website () {
        var host = host_of (address_entry.text);
        if (host == "") {
            return;
        }
        website_status.remove_css_class (Granite.STYLE_CLASS_ERROR);
        try {
            yield service.ask_website (host);
            website_status.label = _("Asked for %s. You will be told when a parent answers.").printf (host);
            address_entry.text = "";
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            website_status.add_css_class (Granite.STYLE_CLASS_ERROR);
            website_status.label = e.message;
        }
        website_status.visible = true;
    }

    private async void set_relaying () {
        if (showing || service == null) {
            return;
        }
        try {
            yield service.set_relaying (relay_row.active);
        } catch (Error e) {
            // Not allowed: back to how it was
            yield refresh ();
        }
    }
}
