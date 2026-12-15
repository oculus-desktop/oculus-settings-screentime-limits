/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/* Where one account's limits live: on this computer, or on a linked one reached through oculus-familyd. The three
 * policies are handled as malcontent serializes them, so that a change replaces only what it is about. */
public abstract class PC.Backend : Object {
    /* Changed somewhere else, or read again: the views show it anew */
    public signal void changed ();
    public signal void failed (string message);

    /* Whether changes can be made now */
    public bool can_edit { get; protected set; default = false; }

    /* Settings being written; views don't reload over them */
    public int saving { get; protected set; default = 0; }

    private bool locked = false;
    private signal void unlocked ();

    public abstract async Variant get_policy (string kind) throws Error;
    // Async methods keep their own copy of strings and variants but not of arrays: those have to be handed over
    protected abstract async void write_policy (string kind, Variant values, owned string[] keys) throws Error;
    public abstract async GenericArray<AppEntry> get_apps ();
    public abstract DateTime? lists_updated ();

    /* Seconds of screen time used today, or -1 if nothing counts it */
    public virtual async int64 used_today () {
        return -1;
    }

    /* One day of the apps the account used, as oculus-familyd gives it ("" is today) */
    public abstract async string get_app_usage (string date) throws Error;

    /* One day of the videos, websites and files of a supervised account, as oculus-familyd gives it ("" is today) */
    public abstract async string get_activity (string date) throws Error;

    /* Has the block lists downloaded and compiled after a change to the web filter */
    public virtual async void update_lists () throws Error {}

    /* Replaces `keys` of a policy with those in `values` (a key missing there is removed), leaving the rest */
    public async void set_policy (string kind, Variant values, owned string[] keys) throws Error {
        if (!can_edit) {
            return;
        }
        saving++;
        try {
            yield lock_writes ();
            try {
                yield write_policy (kind, values, keys);
            } finally {
                unlock_writes ();
            }
        } finally {
            saving--;
        }
    }

    /* One at a time: each change is applied to the result of the one before */
    protected async void lock_writes () {
        while (locked) {
            ulong id = 0;
            id = unlocked.connect (() => {
                disconnect (id);
                Idle.add (lock_writes.callback);
            });
            yield;
        }
        locked = true;
    }

    protected void unlock_writes () {
        locked = false;
        unlocked ();
    }

    public static Variant merge (Variant old, Variant values, string[] keys) {
        var builder = new VariantBuilder (new VariantType ("a{sv}"));
        for (size_t i = 0; i < old.n_children (); i++) {
            var entry = old.get_child_value (i);
            if (!(entry.get_child_value (0).get_string () in keys)) {
                builder.add_value (entry);
            }
        }
        for (size_t i = 0; i < values.n_children (); i++) {
            var entry = values.get_child_value (i);
            if (entry.get_child_value (0).get_string () in keys) {
                builder.add_value (entry);
            }
        }
        return builder.end ();
    }
}

/* An application that can be blocked: a Flatpak by its ref, anything else by its program */
public class PC.AppEntry : Object {
    /* Its desktop file */
    public string id { get; set; default = ""; }
    public string name { get; set; default = ""; }
    public string description { get; set; default = ""; }
    public Icon icon { get; set; }
    public string app_ref { get; set; default = ""; }
    public string path { get; set; default = ""; }

    /* How the app filter names it */
    public string key { owned get { return app_ref != "" ? app_ref : path; } }

    /* Parses the list oculus-familyd gives */
    public static GenericArray<AppEntry> from_json (Json.Array array) {
        var apps = new GenericArray<AppEntry> ();
        var theme = Gtk.IconTheme.get_for_display (Gdk.Display.get_default ());
        foreach (var element in array.get_elements ()) {
            var object = element.get_object ();
            // This computer's own icon where it has one, else the one that came with the list
            var icon = object.get_string_member ("icon");
            var image = object.has_member ("image") ? object.get_string_member ("image") : "";
            Icon gicon = new ThemedIcon ("application-default-icon");
            if (icon != "" && !Path.is_absolute (icon) && theme.has_icon (icon)) {
                gicon = new ThemedIcon (icon);
            } else if (image != "") {
                gicon = new BytesIcon (new Bytes (Base64.decode (image)));
            } else if (Path.is_absolute (icon) && FileUtils.test (icon, FileTest.EXISTS)) {
                gicon = new FileIcon (File.new_for_path (icon));
            }
            apps.add (new AppEntry () {
                id = object.get_string_member ("id"),
                name = object.get_string_member ("name"),
                description = object.get_string_member ("description"),
                icon = gicon,
                app_ref = object.get_string_member ("ref"),
                path = object.get_string_member ("path")
            });
        }
        return apps;
    }
}

public class PC.LocalBackend : Backend {
    private const string COMPILED_DIR = "/var/lib/malcontent-nss/filter-lists";

    public weak Act.User user { get; construct; }

    private Mct.Manager? manager = null;

    public LocalBackend (Act.User user) {
        Object (user: user);
    }

    construct {
        unowned var permission = Utils.get_permission ();
        permission.bind_property ("allowed", this, "can-edit", SYNC_CREATE);
    }

    private async Mct.Manager get_manager () throws Error {
        if (manager == null) {
            manager = new Mct.Manager (yield GLib.Bus.@get (GLib.BusType.SYSTEM));
            manager.session_limits_changed.connect (on_changed);
            manager.app_filter_changed.connect (on_changed);
            manager.web_filter_changed.connect (on_changed);
        }
        return manager;
    }

    private void on_changed (uint64 uid) {
        if (uid == user.uid && saving == 0) {
            changed ();
        }
    }

    public override async Variant get_policy (string kind) throws Error {
        // Only a parent on another computer decides what is recorded
        if (kind == "activity") {
            throw new IOError.NOT_SUPPORTED (_("Only the parent can change this, from their own computer."));
        }
        // Weekend hours are the family service's own, not malcontent's
        if (kind == "week") {
            var service = yield FamilyService.get_default ();
            return Variant.parse (new VariantType ("a{sv}"), yield service.get_week (user.user_name));
        }
        var mct = yield get_manager ();
        switch (kind) {
            case "limits":
                var limits = yield mct.get_session_limits_async (user.uid, Mct.ManagerGetValueFlags.NONE, null);
                return limits.serialize ();
            case "apps":
                var apps = yield mct.get_app_filter_async (user.uid, Mct.ManagerGetValueFlags.NONE, null);
                return apps.serialize ();
            default:
                var web = yield mct.get_web_filter_async (user.uid, Mct.ManagerGetValueFlags.NONE, null);
                return web.serialize ();
        }
    }

    protected override async void write_policy (string kind, Variant values, owned string[] keys) throws Error {
        var mct = yield get_manager ();
        var value = merge (yield get_policy (kind), values, keys);
        if (kind == "week") {
            var service = yield FamilyService.get_default ();
            yield service.set_week (user.user_name, value.print (true));
            return;
        }
        switch (kind) {
            case "limits":
                yield mct.set_session_limits_async (
                    user.uid, Mct.SessionLimits.deserialize (value, user.uid), Mct.ManagerSetValueFlags.INTERACTIVE, null);
                break;
            case "apps":
                yield mct.set_app_filter_async (
                    user.uid, Mct.AppFilter.deserialize (value, user.uid), Mct.ManagerSetValueFlags.INTERACTIVE, null);
                break;
            default:
                yield mct.set_web_filter_async (
                    user.uid, Mct.WebFilter.deserialize (value, user.uid), Mct.ManagerSetValueFlags.INTERACTIVE, null);
                break;
        }
    }

    public override async int64 used_today () {
        if (FamilyService.is_installed ()) {
            try {
                var service = yield FamilyService.get_default ();
                var parser = new Json.Parser ();
                parser.load_from_data (yield service.get_time_status (user.user_name));
                return parser.get_root ().get_object ().get_int_member ("used");
            } catch (Error e) {
                debug ("How long was used is not known: %s", e.message);
            }
        }
        return -1;
    }

    public override async string get_app_usage (string date) throws Error {
        if (!FamilyService.is_installed ()) {
            throw new IOError.NOT_SUPPORTED (_("Nothing records it on this computer."));
        }
        var service = yield FamilyService.get_default ();
        return yield service.get_app_usage (user.user_name, date);
    }

    public override async string get_activity (string date) throws Error {
        if (!FamilyService.is_installed ()) {
            throw new IOError.NOT_SUPPORTED (_("Nothing records it on this computer."));
        }
        var service = yield FamilyService.get_default ();
        return yield service.get_activity (user.user_name, date);
    }

    /* Has the lists downloaded and compiled for this account. It refuses while another update is running. */
    public override async void update_lists () throws Error {
        var bus = yield GLib.Bus.@get (GLib.BusType.SYSTEM);
        for (var attempt = 0; ; attempt++) {
            try {
                yield bus.call ("org.freedesktop.MalcontentWeb1", "/org/freedesktop/MalcontentWeb1",
                                "org.freedesktop.MalcontentWeb1.Filtering", "UpdateFilters",
                                new Variant ("(u)", (uint) user.uid), null, DBusCallFlags.NONE, 10 * 60 * 1000);
                return;
            } catch (Error e) {
                var name = DBusError.get_remote_error (e) ?? "";
                // Turned off: there is nothing to compile
                if (name.has_suffix (".Disabled")) {
                    return;
                }
                if (attempt >= 20 || !name.has_suffix (".Busy")) {
                    throw e;
                }
                Timeout.add_seconds (3, update_lists.callback);
                yield;
            }
        }
    }

    public override DateTime? lists_updated () {
        try {
            var info = File.new_for_path (Path.build_filename (COMPILED_DIR, user.user_name))
                .query_info (FileAttribute.TIME_MODIFIED, FileQueryInfoFlags.NONE);
            return info.get_modification_date_time ();
        } catch (Error e) {
            return null;
        }
    }

    /* The account's own applications, which only the family service can see; otherwise those seen from here */
    public override async GenericArray<AppEntry> get_apps () {
        if (FamilyService.is_installed ()) {
            try {
                var service = yield FamilyService.get_default ();
                var parser = new Json.Parser ();
                parser.load_from_data (yield service.get_applications (user.user_name));
                return AppEntry.from_json (parser.get_root ().get_array ());
            } catch (Error e) {
                debug ("Listing the applications seen from here: %s", e.message);
            }
        }

        var refs = installed_refs ();
        var apps = new GenericArray<AppEntry> ();
        foreach (unowned var info in AppInfo.get_all ()) {
            unowned var desktop = info as DesktopAppInfo;
            if (desktop == null || !info.should_show ()) {
                continue;
            }
            var entry = new AppEntry () {
                id = info.get_id () ?? "",
                name = info.get_display_name (),
                description = info.get_description () ?? "",
                icon = info.get_icon () ?? new ThemedIcon ("application-default-icon")
            };
            if (desktop.has_key ("X-Flatpak")) {
                entry.app_ref = refs[desktop.get_string ("X-Flatpak")] ?? "";
            } else {
                unowned var exec = info.get_executable ();
                entry.path = Path.is_absolute (exec) ? exec : Environment.find_program_in_path (exec) ?? "";
            }
            if (entry.key != "") {
                apps.add (entry);
            }
        }
        return apps;
    }

    private static HashTable<string, string> installed_refs () {
        var refs = new HashTable<string, string> (str_hash, str_equal);
        try {
            foreach (var installation in new Flatpak.Installation[] {
                         new Flatpak.Installation.system (), new Flatpak.Installation.user () }) {
                var installed = installation.list_installed_refs_by_kind (Flatpak.RefKind.APP);
                for (int i = 0; i < installed.length; i++) {
                    unowned var installed_ref = installed.@get (i);
                    refs[installed_ref.get_name ()] = installed_ref.format_ref ();
                }
            }
        } catch (Error e) {
            warning ("Could not list the installed applications: %s", e.message);
        }
        return refs;
    }
}

/* An account on a linked computer. It is read as a whole; while the computer can't be reached the answer kept from
 * last time is shown, read-only. */
public class PC.RemoteBackend : Backend {
    public string link_id { get; construct; }
    public string user_name { get; construct; }
    public string person_name { get; private set; default = ""; }
    public Gdk.Paintable? picture { get; private set; default = null; }
    public bool offline { get; private set; default = false; }
    /* When what is shown was read, or null before it ever was */
    public DateTime? fetched { get; private set; default = null; }

    private Json.Object? state = null;
    private Error? load_error = null;
    private bool loading = false;
    private signal void loaded ();

    public RemoteBackend (string link_id, string user_name) {
        Object (link_id: link_id, user_name: user_name);
    }

    /* Asks the computer again */
    public async void load () {
        if (loading) {
            ulong id = 0;
            id = loaded.connect (() => {
                disconnect (id);
                Idle.add (load.callback);
            });
            yield;
            return;
        }
        loading = true;
        try {
            var service = yield FamilyService.get_default ();
            var parser = new Json.Parser ();
            parser.load_from_data (yield service.get_device_policy (link_id, user_name));
            state = parser.get_root ().dup_object ();
            load_error = null;
            person_name = state.get_string_member ("full-name");
            picture = decode_picture (state.has_member ("picture") ? state.get_string_member ("picture") : "");
            offline = state.get_boolean_member ("offline");
            fetched = new DateTime.from_unix_local (state.get_int_member ("fetched"));
            can_edit = !offline;
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            load_error = e;
            state = null;
            offline = true;
            fetched = null;
            can_edit = false;
        }
        loading = false;
        loaded ();
        changed ();
        if (load_error != null) {
            failed (load_error.message);
        }
    }

    private static Gdk.Paintable? decode_picture (string data) {
        if (data == "") {
            return null;
        }
        try {
            return Gdk.Texture.from_bytes (new Bytes (Base64.decode (data)));
        } catch (Error e) {
            warning ("Could not show the account's picture: %s", e.message);
            return null;
        }
    }

    private async unowned Json.Object get_state () throws Error {
        if (state == null && load_error == null || loading) {
            yield load ();
        }
        if (state == null) {
            throw new IOError.FAILED (load_error != null ? load_error.message : "Not loaded");
        }
        return state;
    }

    public override async Variant get_policy (string kind) throws Error {
        unowned var current = yield get_state ();
        if (!current.has_member (kind)) {
            throw new IOError.NOT_SUPPORTED (_("That computer needs an update for this."));
        }
        return Variant.parse (new VariantType ("a{sv}"), current.get_string_member (kind));
    }

    protected override async void write_policy (string kind, Variant values, owned string[] keys) throws Error {
        var value = merge (yield get_policy (kind), values, keys);
        try {
            var service = yield FamilyService.get_default ();
            var parser = new Json.Parser ();
            parser.load_from_data (yield service.set_device_policy (
                link_id, user_name, kind, value.print (true), state.get_string_member (kind + "-revision")));
            var reply = parser.get_root ().get_object ();
            state.set_string_member (kind, reply.get_string_member ("value"));
            state.set_string_member (kind + "-revision", reply.get_string_member ("revision"));
            // Weekend hours change that computer's limits too
            if (kind == "week") {
                yield load ();
            }
        } catch (Error e) {
            // What is on screen may not be what that computer has
            yield load ();
            throw e;
        }
    }

    public override async GenericArray<AppEntry> get_apps () {
        try {
            unowned var current = yield get_state ();
            return AppEntry.from_json (current.get_array_member ("applications"));
        } catch (Error e) {
            return new GenericArray<AppEntry> ();
        }
    }

    public override async int64 used_today () {
        // As of when the computer was last read, and only for that day
        if (state == null || !state.has_member ("used-today") || fetched == null
            || fetched.format ("%F") != new DateTime.now_local ().format ("%F")) {
            return -1;
        }
        return state.get_int_member ("used-today");
    }

    public override async string get_app_usage (string date) throws Error {
        var service = yield FamilyService.get_default ();
        return yield service.get_device_app_usage (link_id, user_name, date);
    }

    public override async string get_activity (string date) throws Error {
        var service = yield FamilyService.get_default ();
        return yield service.get_device_activity (link_id, user_name, date);
    }

    public override DateTime? lists_updated () {
        var when = state != null ? state.get_int_member ("lists-updated") : 0;
        return when > 0 ? new DateTime.from_unix_local (when) : null;
    }
}
