[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

/* What the tests share: the start of a test program, waiting, walking a widget tree, a backend that keeps its
 * policies in memory, and a stand-in for oculus-familyd on the test's own bus, taken for the system one. */

delegate bool Condition ();

/* The desktop's settings portal, which Granite asks about the person as it starts: without one it turns to
 * AccountsService, which nothing here stands in for */
[DBus (name = "org.freedesktop.portal.Settings")]
class FakePortal : Object {
    public Variant read (string space, string key) throws Error {
        return new Variant.variant (read_one (space, key));
    }

    public Variant read_one (string space, string key) throws Error {
        switch (key) {
            case "color-scheme":
                return new Variant.uint32 (0);
            case "accent-color":
                return new Variant ("(ddd)", 0.2, 0.4, 0.6);
            default:
                throw new IOError.NOT_FOUND ("no such setting");
        }
    }

    public HashTable<string, HashTable<string, Variant>> read_all (string[] namespaces) throws Error {
        return new HashTable<string, HashTable<string, Variant>> (str_hash, str_equal);
    }
}

/* Answers from a thread of its own, as the portal is asked synchronously */
void serve_portal () {
    var ready = new AsyncQueue<bool> ();
    new Thread<void> ("portal", () => {
        var context = new MainContext ();
        context.push_thread_default ();
        try {
            var connection = new DBusConnection.for_address_sync (
                test_bus.get_bus_address (),
                DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
            connection.exit_on_close = false;
            connection.register_object ("/org/freedesktop/portal/desktop", new FakePortal ());
            connection.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                  "RequestName", new Variant ("(su)", "org.freedesktop.portal.Desktop", 0), null,
                                  DBusCallFlags.NONE, -1);
        } catch (Error e) {
            error (e.message);
        }
        ready.push (true);
        new MainLoop (context).run ();
    });
    ready.pop ();
}

/* The test program's own bus, taken for the session and the system one */
TestDBus? test_bus = null;

/* Zero once the bus is up and GTK started; otherwise what the program is to exit with */
int start (ref unowned string[] args) {
    // Portals would be started on the bus, and keep the test's output open after it ends
    Environment.set_variable ("GDK_DEBUG", "no-portals", true);
    Environment.set_variable ("ADW_DISABLE_PORTAL", "1", true);
    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    // Nothing here may reach the computer's own services
    Environment.set_variable ("DBUS_SESSION_BUS_ADDRESS", "unix:path=/nonexistent", true);
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", "unix:path=/nonexistent", true);
    if (Environment.find_program_in_path ("dbus-daemon") == null) {
        return 77;
    }

    // Starting a private bus forgets the display. It starts before GTK, so its watcher inherits no drivers.
    string[] names = { "DISPLAY", "WAYLAND_DISPLAY", "XAUTHORITY", "XDG_RUNTIME_DIR" };
    string?[] values = {};
    foreach (unowned string name in names) {
        values += Environment.get_variable (name);
    }
    test_bus = new TestDBus (TestDBusFlags.NONE);
    test_bus.up ();
    for (var i = 0; i < names.length; i++) {
        if (values[i] != null) {
            Environment.set_variable (names[i], values[i], true);
        }
    }
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", test_bus.get_bus_address (), true);
    serve_portal ();

    if (!Gtk.init_check ()) {
        test_bus.stop ();
        return 77;
    }
    Adw.init ();
    Granite.init ();
    return 0;
}

/* Runs the cases, then stops the bus: taking it down would wait for connections that are never let go */
int finish () {
    var status = Test.run ();
    test_bus.stop ();
    return status;
}

/* Iterates the main loop until `done`, failing the test after five seconds */
void wait_for (owned Condition done) {
    var until = get_monotonic_time () + 5 * TimeSpan.SECOND;
    while (!done ()) {
        assert_cmpint64 (get_monotonic_time (), CompareOperator.LT, until);
        if (!MainContext.default ().iteration (false)) {
            Thread.usleep (1000);
        }
    }
}

/* Lets what was started run, for checking that nothing happens */
void settle (int milliseconds = 150) {
    var until = get_monotonic_time () + milliseconds * 1000;
    while (get_monotonic_time () < until) {
        if (!MainContext.default ().iteration (false)) {
            Thread.usleep (1000);
        }
    }
}

/* Every widget of a type under `root`, in order. Time pickers are not looked into. */
GenericArray<Gtk.Widget> find_all (Gtk.Widget root, Type type) {
    var found = new GenericArray<Gtk.Widget> ();
    walk (root, type, found);
    return found;
}

void walk (Gtk.Widget widget, Type type, GenericArray<Gtk.Widget> found) {
    if (widget.get_type ().is_a (type)) {
        found.add (widget);
    }
    if (widget is Granite.TimePicker) {
        return;
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        walk (child, type, found);
    }
}

/* A visible-or-not label with exactly this text */
Gtk.Label? find_label (Gtk.Widget root, string text) {
    // Kept in a variable: the loop only borrows what is in it
    var all = find_all (root, typeof (Gtk.Label));
    foreach (unowned var widget in all.data) {
        if (((Gtk.Label) widget).label == text) {
            return (Gtk.Label) widget;
        }
    }
    return null;
}

bool has_text (Gtk.Widget root, string part) {
    // Kept in a variable: the loop only borrows what is in it
    var all = find_all (root, typeof (Gtk.Label));
    foreach (unowned var widget in all.data) {
        if (part in ((Gtk.Label) widget).label) {
            return true;
        }
    }
    return false;
}

Adw.PreferencesRow? find_row (Gtk.Widget root, string title) {
    // Kept in a variable: the loop only borrows what is in it
    var all = find_all (root, typeof (Adw.PreferencesRow));
    foreach (unowned var widget in all.data) {
        if (((Adw.PreferencesRow) widget).title == title) {
            return (Adw.PreferencesRow) widget;
        }
    }
    return null;
}

Gtk.Button? find_button (Gtk.Widget root, string label) {
    // Kept in a variable: the loop only borrows what is in it
    var all = find_all (root, typeof (Gtk.Button));
    foreach (unowned var widget in all.data) {
        if (((Gtk.Button) widget).label == label) {
            return (Gtk.Button) widget;
        }
    }
    return null;
}

Variant dict (string text) {
    try {
        return Variant.parse (new VariantType ("a{sv}"), text);
    } catch (VariantParseError e) {
        error ("%s: %s", e.message, text);
    }
}

/* Policies kept in memory, written the way a real backend writes them */
class FakeBackend : PC.Backend {
    public HashTable<string, Variant> policies = new HashTable<string, Variant> (str_hash, str_equal);
    public GenericArray<PC.AppEntry> apps = new GenericArray<PC.AppEntry> ();
    public string[] writes = {};
    public string? refuse = null;
    public string[] errors = {};
    public int list_updates = 0;
    public int64 used = -1;
    public string usage = "";
    public string activity = "{ \"events\": [] }";
    public string[] usage_asked = {};

    public FakeBackend () {
        can_edit = true;
        failed.connect ((message) => errors += message);
    }

    public override async Variant get_policy (string kind) throws Error {
        var value = policies[kind];
        if (value == null) {
            throw new IOError.NOT_SUPPORTED ("no %s here", kind);
        }
        return value;
    }

    protected override async void write_policy (string kind, Variant values, owned string[] keys) throws Error {
        if (refuse != null) {
            throw new IOError.PERMISSION_DENIED (refuse);
        }
        var old = policies[kind] ?? dict ("@a{sv} {}");
        policies[kind] = merge (old, values, keys);
        writes += kind;
    }

    public override async GenericArray<PC.AppEntry> get_apps () {
        return apps;
    }

    public override DateTime? lists_updated () {
        return null;
    }

    public override async void update_lists () throws Error {
        list_updates++;
    }

    public override async int64 used_today () {
        return used;
    }

    public override async string get_app_usage (string date) throws Error {
        usage_asked += date;
        if (usage == "") {
            throw new IOError.NOT_SUPPORTED ("Nothing records it on this computer.");
        }
        return usage;
    }

    public override async string get_activity (string date) throws Error {
        return activity;
    }
}

[DBus (name = "com.oculusdesktop.Family1")]
class FakeFamily : Object {
    public signal void changed ();
    public signal void requests_changed ();

    [DBus (visible = false)]
    public string[] calls = {};
    [DBus (visible = false)]
    public string state = "{ \"parents\": [], \"invitations\": [], \"devices\": [], \"relaying\": false }";
    [DBus (visible = false)]
    public string requests = "[]";
    [DBus (visible = false)]
    public string device = "";
    [DBus (visible = false)]
    public string? fail = null;
    [DBus (visible = false)]
    public bool may_ask = true;
    [DBus (visible = false)]
    public string screen = "";

    private void note (string call) throws Error {
        calls += call;
        if (fail != null) {
            throw new IOError.FAILED (fail);
        }
    }

    public string get_state () throws Error {
        return state;
    }

    public string get_requests () throws Error {
        return requests;
    }

    public bool can_ask () throws Error {
        return may_ask;
    }

    public void ask_website (string host) throws Error {
        note ("ask_website " + host);
    }

    public void set_relaying (bool enabled) throws Error {
        note ("set_relaying " + enabled.to_string ());
    }

    public void remove_parent (string link_id) throws Error {
        note ("remove_parent " + link_id);
    }

    public void cancel_invitation (string device_id) throws Error {
        note ("cancel_invitation " + device_id);
    }

    public string get_device_status (string link_id) throws Error {
        note ("get_device_status " + link_id);
        return "{}";
    }

    public string get_peers () throws Error {
        return "[]";
    }

    public string open_desktop (string link_id) throws Error {
        note ("open_desktop " + link_id);
        return screen;
    }

    public string view_screen (string link_id, string user) throws Error {
        note ("view_screen %s %s".printf (link_id, user));
        return screen;
    }

    public string get_device_policy (string link_id, string user) throws Error {
        note ("get_device_policy %s %s".printf (link_id, user));
        return device;
    }

    public string set_device_policy (string link_id, string user, string kind, string value,
                                     string base_revision) throws Error {
        note ("set_device_policy %s %s %s".printf (kind, base_revision, value));
        var builder = new Json.Builder ();
        builder.begin_object ();
        builder.set_member_name ("value").add_string_value (value);
        builder.set_member_name ("revision").add_string_value (base_revision + "+1");
        builder.end_object ();
        return Json.to_string (builder.get_root (), false);
    }

    public string get_device_app_usage (string link_id, string user, string date) throws Error {
        note ("get_device_app_usage " + date);
        return "usage of " + user;
    }

    public string get_device_activity (string link_id, string user, string date) throws Error {
        note ("get_device_activity " + date);
        return "activity of " + user;
    }
}

/* The stand-in for oculus-familyd: each case that asks for one gets its own, under the name the program owns */
FakeFamily family;
uint family_object = 0;
bool family_named = false;

void family_up () {
    family = new FakeFamily ();
    try {
        var connection = Bus.get_sync (BusType.SYSTEM);
        family_object = connection.register_object ("/com/oculusdesktop/Family1", family);
    } catch (Error e) {
        error (e.message);
    }
    if (!family_named) {
        var owned_name = false;
        Bus.own_name (BusType.SYSTEM, "com.oculusdesktop.Family1", BusNameOwnerFlags.NONE, null,
                      () => owned_name = true, () => error ("the name was lost"));
        wait_for (() => owned_name);
        family_named = true;
    }
}

void family_down () {
    // GLib also calls this for a case it frees without having run it (-p, a subprocess)
    if (family_object == 0) {
        return;
    }

    try {
        Bus.get_sync (BusType.SYSTEM).unregister_object (family_object);
    } catch (Error e) {
        error (e.message);
    }
    family_object = 0;
}
