/* The family page and its requests against a fake oculus-familyd, a linked account's page, and the screen viewer
 * with a fake xfreerdp */

/* A folder of the case's own for the fake viewer, first on PATH */
string viewer_dir;
string search_path;

void viewer_up () {
    try {
        viewer_dir = DirUtils.make_tmp ("screentime-test-XXXXXX");
    } catch (FileError e) {
        error (e.message);
    }
    search_path = Environment.get_variable ("PATH");
    Environment.set_variable ("PATH", "%s:%s".printf (viewer_dir, search_path), true);
}

void viewer_down () {
    // GLib also calls this for a case it frees without having run it (-p, a subprocess)
    if (viewer_dir == null) {
        return;
    }

    Environment.set_variable ("PATH", search_path, true);
    foreach (unowned var name in new string[] { "arguments", "input", "xfreerdp" }) {
        FileUtils.remove (Path.build_filename (viewer_dir, name));
    }
    assert_cmpint (DirUtils.remove (viewer_dir), CompareOperator.EQ, 0);
    viewer_dir = null;
}

/* The window a case has shown its page in, and the service behind the page */
Gtk.Window? window = null;

void page_up () {
    viewer_up ();
    family_up ();
}

void page_down () {
    // GLib also calls this for a case it frees without having run it (-p, a subprocess)
    if (window == null) {
        return;
    }

    window.destroy ();
    window = null;
    family_down ();
    viewer_down ();
}

Gtk.Window show (Gtk.Widget widget) {
    var window = new Gtk.Window () { child = widget, default_width = 700, default_height = 700 };
    window.present ();
    return window;
}

const string SCREEN = """{"address": "fd7a::1", "port": 3390, "username": "parent", "password": "s3cret",
                          "fingerprint": "ab:cd"}""";

/* A viewer that keeps what it was given, and exits as `status` says */
void fake_viewer (int status) {
    var script = "#!/bin/sh\necho \"$@\" > '%s/arguments'\ncat > '%s/input'\nexit %d\n".printf (
        viewer_dir, viewer_dir, status);
    var path = Path.build_filename (viewer_dir, "xfreerdp");
    FileUtils.remove (Path.build_filename (viewer_dir, "input"));
    try {
        FileUtils.set_contents (path, script);
    } catch (FileError e) {
        error (e.message);
    }
    FileUtils.chmod (path, 0755);
}

void test_viewer_gets_secret_on_stdin () {
    fake_viewer (0);
    var opened = false;
    var failed = false;
    PC.RemoteScreen.open.begin (SCREEN, "Kim's screen", () => failed = true, (obj, res) => {
        try {
            PC.RemoteScreen.open.end (res);
        } catch (Error e) {
            error (e.message);
        }
        opened = true;
    });
    wait_for (() => opened);
    settle (500);
    string input = "", arguments = "";
    try {
        FileUtils.get_contents (Path.build_filename (viewer_dir, "input"), out input);
        FileUtils.get_contents (Path.build_filename (viewer_dir, "arguments"), out arguments);
    } catch (FileError e) {
        error (e.message);
    }
    var lines = input.split ("\n");
    assert_true ("/v:[fd7a::1]:3390" in lines);
    assert_true ("/p:s3cret" in lines);
    assert_true ("/cert:fingerprint:sha256:ab:cd" in lines);
    assert_cmpstr (arguments.strip (), CompareOperator.EQ, "/args-from:stdin");
    assert_false (failed);
}

void test_viewer_that_never_starts () {
    fake_viewer (1);
    var failed = false;
    PC.RemoteScreen.open.begin (SCREEN, "t", () => failed = true);
    wait_for (() => failed);
}

void test_family_page () {
    var expired = new DateTime.now_utc ().to_unix () + 3 * 24 * 3600;
    family.state = """{
        "relaying": true,
        "parents": [ {"id": "p1", "person": "Pat", "device-name": "desk", "account": "parent-pat"} ],
        "invitations": [ {"device-id": "d9", "device-name": "laptop", "users": ["nobody-here"]} ],
        "devices": [ {"id": "c1", "device-name": "tablet", "account": "parent-me", "key-expired": false,
                      "key-expires": %s},
                     {"id": "c2", "device-name": "old", "account": "parent-me", "key-expired": true,
                      "key-expires": 5} ]
    }""".printf (expired.to_string ());
    family.requests = "[]";
    family.calls = {};
    var page = new PC.Widgets.FamilyPage ();
    window = show (page);
    wait_for (() => find_row (page, "Pat, on desk") != null);
    assert_cmpstr (((Adw.ActionRow) find_row (page, "Pat, on desk")).subtitle, CompareOperator.EQ, "Signs in as parent-pat");
    assert_true (((Adw.ActionRow) find_row (page, "Waiting for laptop")).subtitle.has_suffix ("nobody-here"));
    var tablet = (Adw.ActionRow) find_row (page, "tablet");
    assert_true ("ssh parent-me@tablet" in tablet.subtitle);
    assert_true ("sign-in expires on" in tablet.subtitle);
    assert_true ("sign-in has expired" in ((Adw.ActionRow) find_row (page, "old")).subtitle);

    find_button (find_row (page, "Pat, on desk"), "Remove…").clicked ();
    find_button (find_row (page, "Waiting for laptop"), "Cancel").clicked ();
    wait_for (() => "remove_parent p1" in family.calls && "cancel_invitation d9" in family.calls);

    find_button (tablet, "Check").clicked ();
    wait_for (() => tablet.subtitle.has_prefix ("Reachable."));

    family.fail = "Tailscale is off";
    find_button (tablet, "Check").clicked ();
    wait_for (() => tablet.subtitle == "Tailscale is off");
    family.fail = null;

    // Nothing to choose from: said on the page instead of an empty dialog
    find_button (page, "Add Computer…").clicked ();
    wait_for (() => has_text (page, "There is no other Oculus computer on your tailnet."));

    fake_viewer (1);
    family.screen = SCREEN;
    find_button (tablet, "Open Desktop").clicked ();
    wait_for (() => has_text (page, "Could not show the desktop on tablet."));
    assert_true ("open_desktop c1" in family.calls);

    // A change announced by the service is shown
    family.state = """{ "relaying": false, "parents": [], "invitations": [], "devices": [] }""";
    family.changed ();
    wait_for (() => find_row (page, "tablet") == null && find_row (page, "Pat, on desk") == null);
}

void test_requests () {
    family.state = """{ "relaying": true, "parents": [], "invitations": [], "devices": [] }""";
    family.requests = """[
        {"device": "tablet", "request": {"id": "1", "state": "waiting", "incoming": true, "kind": "install",
             "message": "Chess", "age": "12", "person": "Kim"}},
        {"device": "tablet", "request": {"id": "2", "state": "waiting", "incoming": true, "kind": "time",
             "detail": "30|x", "message": "", "person": "Kim"}},
        {"device": "", "request": {"id": "3", "state": "approved", "incoming": false, "kind": "website",
             "detail": "example.com", "message": ""}},
        {"device": "", "request": {"id": "4", "state": "waiting", "incoming": false, "kind": "ai",
             "detail": "creative", "message": ""}},
        {"device": "tablet", "request": {"id": "5", "state": "declined", "incoming": true, "kind": "app",
             "message": "Gone", "person": "Kim"}},
        {"device": "", "request": {"id": "6", "state": "waiting", "incoming": false, "kind": "time",
             "detail": "0", "message": ""}}
    ]""";
    family.may_ask = true;
    family.calls = {};
    var requests = new PC.Widgets.Requests ();
    window = show (requests);
    var done = false;
    PC.FamilyService.get_default.begin ((obj, res) => {
        try {
            requests.connect_service (PC.FamilyService.get_default.end (res));
        } catch (Error e) {
            error (e.message);
        }
        done = true;
    });
    wait_for (() => done && find_row (requests, "Install Chess (ages 12 and up)") != null);
    assert_cmpstr (((Adw.ActionRow) find_row (requests, "Install Chess (ages 12 and up)")).subtitle, CompareOperator.EQ, "Kim, on tablet");
    assert_nonnull (find_row (requests, "30 more minutes"));
    assert_cmpstr (((Adw.ActionRow) find_row (requests, "Visit example.com")).subtitle, CompareOperator.EQ, "Approved. Try again.");
    assert_cmpstr (((Adw.ActionRow) find_row (requests, "Use the creative AI apps")).subtitle, CompareOperator.EQ, "Waiting for a parent");
    assert_nonnull (find_row (requests, "The rest of the day"));
    // Answered ones need nothing more
    assert_null (find_row (requests, "Use Gone"));

    var entry = (Gtk.Entry) find_all (requests, typeof (Gtk.Entry))[0];
    var ask = find_button (requests, "Ask a Parent");
    entry.text = "not a site";
    assert_false (ask.sensitive);
    entry.text = "https://Games.Example.com/play";
    assert_true (ask.sensitive);
    ask.clicked ();
    wait_for (() => "ask_website games.example.com" in family.calls);
    wait_for (() => has_text (requests, "Asked for games.example.com."));
    assert_cmpstr (entry.text, CompareOperator.EQ, "");

    family.fail = "You already asked";
    entry.text = "games.example.com";
    ask.clicked ();
    wait_for (() => has_text (requests, "You already asked"));
    family.fail = null;

    var relay = (Adw.SwitchRow) find_row (requests, "Hold family requests for other devices");
    assert_true (relay.active);
    family.calls = {};
    relay.active = false;
    wait_for (() => "set_relaying false" in family.calls);
}

string device (bool offline) {
    var builder = new Json.Builder ();
    builder.begin_object ();
    builder.set_member_name ("full-name").add_string_value ("Kim Child");
    builder.set_member_name ("offline").add_boolean_value (offline);
    builder.set_member_name ("fetched").add_int_value (new DateTime.now_utc ().to_unix ());
    builder.set_member_name ("activity").add_string_value ("{'record': <true>}");
    builder.set_member_name ("activity-revision").add_string_value ("a1");
    builder.set_member_name ("applications").begin_array ().end_array ();
    builder.set_member_name ("lists-updated").add_int_value (0);
    builder.end_object ();
    return Json.to_string (builder.get_root (), false);
}

void test_linked_account_page () {
    family.device = device (false);
    family.calls = {};
    var backend = new PC.RemoteBackend ("link-1", "kim");
    var page = new PC.Widgets.ControlPage.remote (backend, "Family tablet");
    window = show (page);
    wait_for (() => page.title == "Kim Child");
    // Only an account on another computer has AI settings
    assert_nonnull (page.stack.get_child_by_name ("ai"));
    assert_true (page.stack.get_child_by_name ("apps").sensitive);

    fake_viewer (1);
    family.screen = SCREEN;
    find_button (page, "View Screen").clicked ();
    wait_for (() => has_text (page, "Could not show the screen of Kim Child."));
    assert_true ("view_screen link-1 kim" in family.calls);

    family.device = device (true);
    backend.load.begin ();
    wait_for (() => has_text (page, "Family tablet can't be reached."));
    assert_false (page.stack.get_child_by_name ("apps").sensitive);
}

public int main (string[] args) {
    var skip = start (ref args);
    if (skip != 0) {
        return skip;
    }
    var screen = new TestSuite ("screen");
    screen.add (new TestCase ("stdin", viewer_up, test_viewer_gets_secret_on_stdin, viewer_down));
    screen.add (new TestCase ("failure", viewer_up, test_viewer_that_never_starts, viewer_down));
    TestSuite.get_root ().add_suite ((owned) screen);
    var pages = new TestSuite ("family");
    pages.add (new TestCase ("page", page_up, test_family_page, page_down));
    pages.add (new TestCase ("requests", page_up, test_requests, page_down));
    pages.add (new TestCase ("linked-account", page_up, test_linked_account_page, page_down));
    TestSuite.get_root ().add_suite ((owned) pages);
    return finish ();
}
