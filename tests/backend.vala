/* Policy merging, one write at a time, and a linked computer's account read and written through a fake
 * oculus-familyd */

[CCode (cname = "g_assert_cmpuint", cheader_filename = "glib.h")]
extern void assert_cmpuint64 (uint64 n1, CompareOperator cmp, uint64 n2);

string device_json (bool offline, string extra = "") {
    var builder = new Json.Builder ();
    builder.begin_object ();
    builder.set_member_name ("full-name").add_string_value ("Kim Child");
    builder.set_member_name ("offline").add_boolean_value (offline);
    builder.set_member_name ("fetched").add_int_value (new DateTime.now_utc ().to_unix ());
    builder.set_member_name ("limits").add_string_value ("{'LimitType': <uint32 1>, 'Keep': <'yes'>}");
    builder.set_member_name ("limits-revision").add_string_value ("r1");
    builder.set_member_name ("lists-updated").add_int_value (extra == "" ? 0 : 1000);
    builder.set_member_name ("used-today").add_int_value (3600);
    builder.set_member_name ("applications").begin_array ();
    builder.begin_object ();
    builder.set_member_name ("id").add_string_value ("org.example.Game.desktop");
    builder.set_member_name ("name").add_string_value ("Game");
    builder.set_member_name ("description").add_string_value ("A game");
    builder.set_member_name ("icon").add_string_value ("");
    builder.set_member_name ("ref").add_string_value ("app/org.example.Game/x86_64/stable");
    builder.set_member_name ("path").add_string_value ("");
    builder.end_object ();
    builder.end_array ();
    builder.end_object ();
    return Json.to_string (builder.get_root (), false);
}

PC.RemoteBackend loaded_backend () {
    var backend = new PC.RemoteBackend ("link-1", "kim");
    var done = false;
    backend.load.begin (() => done = true);
    wait_for (() => done);
    return backend;
}

void test_merge () {
    var old = dict ("{'A': <1>, 'B': <2>, 'C': <3>}");
    var values = dict ("{'A': <10>, 'D': <40>, 'B': <20>}");
    // A is replaced, C is not named and stays, B is named and has a new value, D is not named and is ignored
    var merged = PC.Backend.merge (old, values, { "A", "B" });
    int32 number = 0;
    assert_true (merged.lookup ("A", "i", out number));
    assert_cmpint (number, CompareOperator.EQ, 10);
    assert_true (merged.lookup ("B", "i", out number));
    assert_cmpint (number, CompareOperator.EQ, 20);
    assert_true (merged.lookup ("C", "i", out number));
    assert_cmpint (number, CompareOperator.EQ, 3);
    assert_false (merged.lookup ("D", "i", out number));
    // A named key with no new value is removed
    var removed = PC.Backend.merge (old, dict ("@a{sv} {}"), { "B" });
    assert_cmpuint64 (removed.n_children (), CompareOperator.EQ, 2);
    assert_false (removed.lookup ("B", "i", out number));
}

class SlowBackend : FakeBackend {
    public int active = 0;
    public int most = 0;

    protected override async void write_policy (string kind, Variant values, owned string[] keys) throws Error {
        most = int.max (most, ++active);
        Timeout.add (20, write_policy.callback);
        yield;
        yield base.write_policy (kind, values, (owned) keys);
        active--;
    }
}

void test_writes_queue () {
    var backend = new SlowBackend ();
    var finished = 0;
    for (var i = 0; i < 3; i++) {
        backend.set_policy.begin ("p", dict ("{'k%d': <%d>}".printf (i, i)), { "k%d".printf (i) }, () => finished++);
    }
    assert_cmpint (backend.saving, CompareOperator.EQ, 3);
    wait_for (() => finished == 3);
    assert_cmpint (backend.most, CompareOperator.EQ, 1);
    assert_cmpint (backend.saving, CompareOperator.EQ, 0);
    // Each change was applied to the result of the one before
    assert_cmpuint64 (backend.policies["p"].n_children (), CompareOperator.EQ, 3);
}

void test_read_only_is_not_written () {
    var backend = new FakeBackend ();
    var writes = backend.writes;
    var locked = new ReadOnly ();
    var done = false;
    locked.set_policy.begin ("p", dict ("{'a': <1>}"), { "a" }, () => done = true);
    wait_for (() => done);
    assert_cmpint (locked.writes.length, CompareOperator.EQ, 0);
    assert_cmpint (writes.length, CompareOperator.EQ, 0);
}

class ReadOnly : FakeBackend {
    public ReadOnly () {
        can_edit = false;
    }
}

void test_remote_load () {
    family.device = device_json (false);
    var backend = loaded_backend ();
    assert_cmpstr (backend.person_name, CompareOperator.EQ, "Kim Child");
    assert_true (backend.can_edit);
    assert_false (backend.offline);
    assert_null (backend.picture);
    assert_null (backend.lists_updated ());

    var checked = false;
    backend.get_apps.begin ((obj, res) => {
        var apps = backend.get_apps.end (res);
        assert_cmpint (apps.length, CompareOperator.EQ, 1);
        assert_cmpstr (apps[0].name, CompareOperator.EQ, "Game");
        assert_cmpstr (apps[0].key, CompareOperator.EQ, "app/org.example.Game/x86_64/stable");
        checked = true;
    });
    wait_for (() => checked);

    var used = false;
    backend.used_today.begin ((obj, res) => {
        assert_cmpint64 (backend.used_today.end (res), CompareOperator.EQ, 3600);
        used = true;
    });
    wait_for (() => used);

    var refused = false;
    backend.get_policy.begin ("ai", (obj, res) => {
        try {
            backend.get_policy.end (res);
        } catch (Error e) {
            refused = e is IOError.NOT_SUPPORTED;
        }
    });
    wait_for (() => refused);
}

void test_remote_offline_is_read_only () {
    family.device = device_json (true, "lists");
    var backend = loaded_backend ();
    assert_true (backend.offline);
    assert_false (backend.can_edit);
    assert_nonnull (backend.fetched);
    assert_cmpint64 (backend.lists_updated ().to_unix (), CompareOperator.EQ, 1000);
}

void test_remote_unreachable () {
    family.fail = "Nobody answered";
    var backend = new PC.RemoteBackend ("link-1", "kim");
    string? message = null;
    backend.failed.connect ((text) => message = text);
    backend.load.begin ();
    wait_for (() => message != null);
    // The D-Bus error name is not part of what the person reads
    assert_cmpstr (message, CompareOperator.EQ, "Nobody answered");
    assert_true (backend.offline);
    assert_false (backend.can_edit);
    assert_null (backend.fetched);

    var apps_checked = false;
    backend.get_apps.begin ((obj, res) => {
        assert_cmpint (backend.get_apps.end (res).length, CompareOperator.EQ, 0);
        apps_checked = true;
    });
    wait_for (() => apps_checked);
}

void test_remote_write () {
    family.device = device_json (false);
    var backend = loaded_backend ();
    family.calls = {};
    var done = false;
    backend.set_policy.begin ("limits", dict ("{'LimitType': <uint32 7>}"), { "LimitType" }, () => done = true);
    wait_for (() => done);
    assert_cmpint (family.calls.length, CompareOperator.EQ, 1);
    // Sent against the revision that was read, with what was not being changed left in
    assert_true (family.calls[0].has_prefix ("set_device_policy limits r1 "));
    assert_true ("'Keep'" in family.calls[0]);
    assert_true ("uint32 7" in family.calls[0]);

    // The next one builds on the revision that came back
    done = false;
    backend.set_policy.begin ("limits", dict ("{'LimitType': <uint32 8>}"), { "LimitType" }, () => done = true);
    wait_for (() => done);
    assert_true (family.calls[1].has_prefix ("set_device_policy limits r1+1 "));
}

void test_remote_write_refused_reads_again () {
    family.device = device_json (false);
    var backend = loaded_backend ();
    family.calls = {};
    family.fail = "Changed meanwhile";
    var refused = false;
    backend.set_policy.begin ("limits", dict ("{'LimitType': <uint32 7>}"), { "LimitType" }, (obj, res) => {
        try {
            backend.set_policy.end (res);
        } catch (Error e) {
            refused = "Changed meanwhile" in e.message;
        }
    });
    wait_for (() => refused);
    assert_cmpint (family.calls.length, CompareOperator.EQ, 2);
    assert_cmpstr (family.calls[1], CompareOperator.EQ, "get_device_policy link-1 kim");
    assert_cmpint (backend.saving, CompareOperator.EQ, 0);
}

void test_remote_reports () {
    var backend = new PC.RemoteBackend ("link-1", "kim");
    var done = 0;
    backend.get_app_usage.begin ("2026-01-02", (obj, res) => {
        try {
            assert_cmpstr (backend.get_app_usage.end (res), CompareOperator.EQ, "usage of kim");
            done++;
        } catch (Error e) {
            error (e.message);
        }
    });
    backend.get_activity.begin ("", (obj, res) => {
        try {
            assert_cmpstr (backend.get_activity.end (res), CompareOperator.EQ, "activity of kim");
            done++;
        } catch (Error e) {
            error (e.message);
        }
    });
    wait_for (() => done == 2);
    assert_true ("get_device_app_usage 2026-01-02" in family.calls);
}

void test_app_entries () {
    var parser = new Json.Parser ();
    try {
        parser.load_from_data ("""[
            {"id": "a.desktop", "name": "A", "description": "", "icon": "/no/such/icon.png", "ref": "", "path": "/usr/bin/a"},
            {"id": "b.desktop", "name": "B", "description": "", "icon": "no-such-themed-icon", "image": "aGVsbG8=",
             "ref": "", "path": "/usr/bin/b"}
        ]""");
    } catch (Error e) {
        error (e.message);
    }
    var apps = PC.AppEntry.from_json (parser.get_root ().get_array ());
    assert_cmpint (apps.length, CompareOperator.EQ, 2);
    assert_cmpstr (apps[0].key, CompareOperator.EQ, "/usr/bin/a");
    assert_cmpstr (((ThemedIcon) apps[0].icon).names[0], CompareOperator.EQ, "application-default-icon");
    // An icon this computer does not have comes from the picture sent with the list
    var sent = (BytesIcon) apps[1].icon;
    assert_cmpint (sent.bytes.compare (new Bytes ("hello".data)), CompareOperator.EQ, 0);
}

void test_utils () {
    assert_cmpstr (PC.Utils.remove_comments ("# a\nb\n  # c\nd"), CompareOperator.EQ, "b\nd\n");
    var markup = PC.Utils.create_markup ("<Kim>", "a & b");
    assert_true ("&lt;Kim&gt;" in markup);
    assert_true ("a &amp; b" in markup);
}

public int main (string[] args) {
    var skip = start (ref args);
    if (skip != 0) {
        return skip;
    }
    Test.add_func ("/backend/merge", test_merge);
    Test.add_func ("/backend/writes-queue", test_writes_queue);
    Test.add_func ("/backend/read-only", test_read_only_is_not_written);
    var remote_cases = new TestSuite ("remote");
    remote_cases.add (new TestCase ("load", family_up, test_remote_load, family_down));
    remote_cases.add (new TestCase ("offline", family_up, test_remote_offline_is_read_only, family_down));
    remote_cases.add (new TestCase ("unreachable", family_up, test_remote_unreachable, family_down));
    remote_cases.add (new TestCase ("write", family_up, test_remote_write, family_down));
    remote_cases.add (new TestCase ("write-refused", family_up, test_remote_write_refused_reads_again, family_down));
    remote_cases.add (new TestCase ("reports", family_up, test_remote_reports, family_down));
    TestSuite.get_root ().add_suite ((owned) remote_cases);
    Test.add_func ("/apps/from-json", test_app_entries);
    Test.add_func ("/utils/text", test_utils);
    return finish ();
}
