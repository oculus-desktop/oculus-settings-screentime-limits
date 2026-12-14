/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/* Links between computers on a tailnet: who may manage this one, and which ones this user manages. */
public class PC.Widgets.FamilyPage : Switchboard.SettingsPage {
    private FamilyService? service = null;
    private Adw.PreferencesGroup parents_group;
    private Adw.PreferencesGroup devices_group;
    private Gtk.Button invite_button;
    private Gtk.Button add_computer_button;
    private Gtk.Label error_label;
    private Requests requests;
    private Gtk.Widget[] parent_rows = {};
    private Gtk.Widget[] device_rows = {};

    public FamilyPage () {
        Object (
            activatable: false,
            title: _("Other Computers"),
            header: _("Family"),
            description: _("Let a parent manage this computer from theirs, or manage a child's computer from here. Both computers need Tailscale."),
            icon: new ThemedIcon ("system-users")
        );
    }

    construct {
        error_label = new Gtk.Label ("") {
            wrap = true,
            xalign = 0,
            visible = false
        };
        error_label.add_css_class (Granite.STYLE_CLASS_ERROR);

        invite_button = new Gtk.Button.with_label (_("Add Parent…")) {
            halign = END
        };
        invite_button.clicked.connect (() => invite_dialog.begin ());
        parents_group = new Adw.PreferencesGroup () {
            title = _("Parents of This Computer"),
            description = _("A parent can sign in from their computer, and only they can turn Tailscale off or remove the link")
        };

        add_computer_button = new Gtk.Button.with_label (_("Add Computer…")) {
            halign = END
        };
        add_computer_button.clicked.connect (() => add_dialog.begin ());
        devices_group = new Adw.PreferencesGroup () {
            title = _("Computers You Manage"),
            description = _("First add yourself as a parent on the other computer, then add it here within a day")
        };

        var box = new Gtk.Box (VERTICAL, 24) {
            margin_top = 12,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12
        };
        requests = new Requests ();

        box.append (error_label);
        // Under the lists, not in their headers: a header button leaves the descriptions no room to wrap
        var parents_box = new Gtk.Box (VERTICAL, 12);
        parents_box.append (parents_group);
        parents_box.append (invite_button);
        var devices_box = new Gtk.Box (VERTICAL, 12);
        devices_box.append (devices_group);
        devices_box.append (add_computer_button);
        box.append (parents_box);
        box.append (devices_box);
        box.append (requests);

        child = new Gtk.ScrolledWindow () {
            child = new Adw.Clamp () {
                child = box,
                maximum_size = 640
            },
            vexpand = true
        };
        show_end_title_buttons = true;

        connect_service.begin ();
    }

    private async void connect_service () {
        try {
            service = yield FamilyService.get_default ();
            service.changed.connect (() => refresh.begin ());
            requests.connect_service (service);
            yield refresh ();
        } catch (Error e) {
            show_error (e);
            invite_button.sensitive = false;
            add_computer_button.sensitive = false;
        }
    }

    private void show_error (Error e) {
        DBusError.strip_remote_error (e);
        error_label.label = e.message;
        error_label.visible = true;
    }

    private async void refresh () {
        if (service == null) {
            return;
        }
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (yield service.get_state ());
            var state = parser.get_root ().get_object ();

            foreach (var row in parent_rows) {
                parents_group.remove (row);
            }
            parent_rows = {};
            foreach (var element in state.get_array_member ("parents").get_elements ()) {
                add_parent_row (element.get_object ());
            }
            foreach (var element in state.get_array_member ("invitations").get_elements ()) {
                add_invitation_row (element.get_object ());
            }

            foreach (var row in device_rows) {
                devices_group.remove (row);
            }
            device_rows = {};
            foreach (var element in state.get_array_member ("devices").get_elements ()) {
                add_device_row (element.get_object ());
            }
        } catch (Error e) {
            show_error (e);
        }
    }

    private static string names (Json.Object object) {
        string[] users = {};
        foreach (var element in object.get_array_member ("users").get_elements ()) {
            unowned var user = Utils.get_usermanager ().get_user (element.get_string ());
            users += user != null && user.is_loaded ? user.get_real_name () : element.get_string ();
        }
        return string.joinv (", ", users);
    }

    private static Gtk.Button remove_button (string label) {
        return new Gtk.Button.with_label (label) {
            valign = CENTER
        };
    }

    private void add_parent_row (Json.Object parent) {
        var id = parent.get_string_member ("id");
        var row = new Adw.ActionRow () {
            title = Markup.escape_text (_("%s, on %s").printf (parent.get_string_member ("person"), parent.get_string_member ("device-name"))),
            subtitle = Markup.escape_text (_("Signs in as %s").printf (parent.get_string_member ("account")))
        };
        var button = remove_button (_("Remove…"));
        button.clicked.connect (() => {
            error_label.visible = false;
            service.remove_parent.begin (id, (obj, res) => {
                try {
                    service.remove_parent.end (res);
                } catch (Error e) {
                    show_error (e);
                }
            });
        });
        row.add_suffix (button);
        parents_group.add (row);
        parent_rows += row;
    }

    private void add_invitation_row (Json.Object invitation) {
        var id = invitation.get_string_member ("device-id");
        var row = new Adw.ActionRow () {
            title = Markup.escape_text (_("Waiting for %s").printf (invitation.get_string_member ("device-name"))),
            subtitle = Markup.escape_text (_("On that computer, choose Add Computer. To supervise: %s").printf (names (invitation)))
        };
        var button = remove_button (_("Cancel"));
        button.clicked.connect (() => {
            service.cancel_invitation.begin (id, (obj, res) => {
                try {
                    service.cancel_invitation.end (res);
                } catch (Error e) {
                    show_error (e);
                }
            });
        });
        row.add_suffix (button);
        parents_group.add (row);
        parent_rows += row;
    }

    /* A desktop of the parent's own on that computer; nobody there sees it */
    private async void open_desktop (string link_id, string device_name) {
        try {
            var answer = yield service.open_desktop (link_id);
            yield PC.RemoteScreen.open (answer, _("Your desktop on %s").printf (device_name), () => {
                error_label.label = _("Could not show the desktop on %s.").printf (device_name);
                error_label.visible = true;
            });
        } catch (Error e) {
            show_error (e);
        }
    }

    /* "" unless that computer's Tailscale sign-in runs out within two weeks, or has */
    private static string expiry_warning (Json.Object device) {
        if (!device.has_member ("key-expires")) {
            return "";
        }
        var expires = device.get_int_member ("key-expires");
        if (device.get_boolean_member ("key-expired")) {
            return _("Its Tailscale sign-in has expired");
        }
        var when = expires > 0 ? new DateTime.from_unix_local (expires) : null;
        if (when == null || when.difference (new DateTime.now_local ()) > 14 * TimeSpan.DAY) {
            return "";
        }
        return _("Its Tailscale sign-in expires on %s. Turn off key expiry for it, or sign in again on it.")
            .printf (when.format ("%x"));
    }

    private void add_device_row (Json.Object device) {
        var id = device.get_string_member ("id");
        var name = device.get_string_member ("device-name");
        var account = device.get_string_member ("account");
        var row = new Adw.ActionRow () {
            title = Markup.escape_text (name),
            subtitle = Markup.escape_text (_("Sign in with: ssh %s@%s").printf (account, name)),
            subtitle_selectable = true
        };
        var expiry = expiry_warning (device);
        if (expiry != "") {
            row.subtitle += "\n" + Markup.escape_text (expiry);
        }

        var desktop = remove_button (_("Open Desktop"));
        desktop.clicked.connect (() => {
            error_label.visible = false;
            desktop.sensitive = false;
            open_desktop.begin (id, name, (obj, res) => {
                open_desktop.end (res);
                desktop.sensitive = true;
            });
        });
        row.add_suffix (desktop);

        var check = remove_button (_("Check"));
        check.clicked.connect (() => {
            row.subtitle = _("Contacting…");
            service.get_device_status.begin (id, (obj, res) => {
                try {
                    service.get_device_status.end (res);
                    row.subtitle = Markup.escape_text (_("Reachable. Sign in with: ssh %s@%s").printf (account, name));
                } catch (Error e) {
                    DBusError.strip_remote_error (e);
                    row.subtitle = Markup.escape_text (e.message);
                }
            });
        });
        row.add_suffix (check);

        var remove = remove_button (_("Remove…"));
        remove.clicked.connect (() => remove_device (id, name, false));
        row.add_suffix (remove);

        devices_group.add (row);
        device_rows += row;
    }

    private void remove_device (string id, string name, bool force) {
        var dialog = new Granite.MessageDialog.with_image_from_icon_name (
            force ? _("Forget %s anyway?").printf (name) : _("Stop managing %s?").printf (name),
            force ? _("It could not be reached, so your account stays on it until it is removed there.")
                  : _("Your account on that computer and its files are deleted."),
            "system-users",
            Gtk.ButtonsType.CANCEL
        ) {
            modal = true,
            transient_for = (Gtk.Window?) get_root ()
        };
        var button = dialog.add_button (force ? _("Forget") : _("Stop Managing"), Gtk.ResponseType.ACCEPT);
        button.add_css_class (Granite.STYLE_CLASS_DESTRUCTIVE_ACTION);
        dialog.response.connect ((response) => {
            dialog.destroy ();
            if (response != Gtk.ResponseType.ACCEPT) {
                return;
            }
            error_label.visible = false;
            service.remove_device.begin (id, force, (obj, res) => {
                try {
                    service.remove_device.end (res);
                } catch (Error e) {
                    show_error (e);
                    if (!force) {
                        remove_device (id, name, true);
                    }
                }
            });
        });
        dialog.present ();
    }

    /* A drop-down of the other devices on the tailnet; `ids` matches its entries */
    private async Gtk.DropDown? device_chooser (GenericArray<string> ids) {
        error_label.visible = false;
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (yield service.get_peers ());
            string[] labels = {};
            foreach (var element in parser.get_root ().get_array ().get_elements ()) {
                var peer = element.get_object ();
                if (peer.get_string_member ("os") != "linux") {
                    continue;
                }
                ids.add (peer.get_string_member ("id"));
                var label = _("%s (%s)").printf (peer.get_string_member ("name"), peer.get_string_member ("user"));
                labels += peer.get_boolean_member ("online") ? label : _("%s, offline").printf (label);
            }
            if (labels.length == 0) {
                throw new IOError.NOT_FOUND (_("There is no other Oculus computer on your tailnet."));
            }
            return new Gtk.DropDown.from_strings (labels);
        } catch (Error e) {
            show_error (e);
            return null;
        }
    }

    private Granite.Dialog form_dialog (Gtk.Box form, string action, out Gtk.Widget accept) {
        var dialog = new Granite.Dialog () {
            modal = true,
            transient_for = (Gtk.Window?) get_root (),
            default_width = 420
        };
        form.margin_start = form.margin_end = 12;
        dialog.get_content_area ().append (form);
        dialog.add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        accept = dialog.add_button (action, Gtk.ResponseType.ACCEPT);
        accept.add_css_class (Granite.STYLE_CLASS_SUGGESTED_ACTION);
        dialog.set_default_widget (accept);
        return dialog;
    }

    private static Gtk.Label heading (string text) {
        var label = new Gtk.Label (text) {
            xalign = 0,
            wrap = true
        };
        label.add_css_class (Granite.STYLE_CLASS_H4_LABEL);
        return label;
    }

    private async void invite_dialog () {
        var ids = new GenericArray<string> ();
        var devices = yield device_chooser (ids);
        if (devices == null) {
            return;
        }

        var form = new Gtk.Box (VERTICAL, 6);
        form.append (heading (_("The parent's computer")));
        form.append (devices);
        form.append (heading (_("Who they supervise")));

        var checks = new GenericArray<Gtk.CheckButton> ();
        var accounts = new GenericArray<string> ();
        foreach (unowned var user in Utils.get_usermanager ().list_users ()) {
            var check = new Gtk.CheckButton.with_label (user.get_real_name ()) {
                // Whoever is setting this up is likely a parent or helping one
                active = user.get_account_type () == Act.UserAccountType.STANDARD
            };
            checks.add (check);
            accounts.add (user.get_user_name ());
            form.append (check);
        }
        var note = new Gtk.Label (_("Supervised accounts become standard accounts once the parent is added.")) {
            xalign = 0,
            wrap = true
        };
        note.add_css_class (Granite.STYLE_CLASS_DIM_LABEL);
        form.append (note);

        Gtk.Widget accept;
        var dialog = form_dialog (form, _("Invite"), out accept);
        dialog.response.connect ((response) => {
            string[] users = {};
            for (var i = 0; i < checks.length; i++) {
                if (checks[i].active) {
                    users += accounts[i];
                }
            }
            var device = ids[devices.selected];
            dialog.destroy ();
            if (response == Gtk.ResponseType.ACCEPT) {
                service.invite_parent.begin (device, users, (obj, res) => {
                    try {
                        service.invite_parent.end (res);
                    } catch (Error e) {
                        show_error (e);
                    }
                });
            }
        });
        dialog.present ();
    }

    /* This user's public key, so that SSH to the other computer needs no password there. Made if there is none. */
    private static async string ssh_public_key () {
        var key = Path.build_filename (Environment.get_home_dir (), ".ssh", "id_ed25519");
        try {
            if (!FileUtils.test (key + ".pub", FileTest.EXISTS)) {
                DirUtils.create_with_parents (Path.get_dirname (key), 0700);
                var keygen = new Subprocess (SubprocessFlags.STDOUT_SILENCE, "ssh-keygen", "-q", "-t", "ed25519",
                                             "-N", "", "-f", key);
                yield keygen.wait_check_async ();
            }
            string contents;
            FileUtils.get_contents (key + ".pub", out contents);
            return contents.strip ();
        } catch (Error e) {
            warning ("No SSH key: %s", e.message);
            return "";
        }
    }

    private async void add_dialog () {
        var ids = new GenericArray<string> ();
        var devices = yield device_chooser (ids);
        if (devices == null) {
            return;
        }

        var password = new Gtk.PasswordEntry () {
            show_peek_icon = true,
            activates_default = true
        };
        var confirm = new Gtk.PasswordEntry () {
            show_peek_icon = true,
            activates_default = true
        };

        var form = new Gtk.Box (VERTICAL, 6);
        form.append (heading (_("The child's computer")));
        form.append (devices);
        form.append (heading (_("Password for your account there")));
        form.append (password);
        form.append (heading (_("Confirm password")));
        form.append (confirm);
        var note = new Gtk.Label (_("At least 8 characters. You need it to approve things on that computer and to connect with Remote Desktop.")) {
            xalign = 0,
            wrap = true,
            max_width_chars = 40
        };
        note.add_css_class (Granite.STYLE_CLASS_DIM_LABEL);
        form.append (note);

        Gtk.Widget accept;
        var dialog = form_dialog (form, _("Add"), out accept);
        accept.sensitive = false;
        password.changed.connect (() => accept.sensitive = password.text.char_count () >= 8 && password.text == confirm.text);
        confirm.changed.connect (() => accept.sensitive = password.text.char_count () >= 8 && password.text == confirm.text);
        dialog.response.connect ((response) => {
            var secret = password.text;
            var device = ids[devices.selected];
            dialog.destroy ();
            if (response == Gtk.ResponseType.ACCEPT) {
                add_device.begin (device, secret);
            }
        });
        dialog.present ();
    }

    private async void add_device (string device, string password) {
        add_computer_button.sensitive = false;
        try {
            yield service.add_device (device, password, yield ssh_public_key ());
        } catch (Error e) {
            show_error (e);
        }
        add_computer_button.sensitive = true;
    }
}
