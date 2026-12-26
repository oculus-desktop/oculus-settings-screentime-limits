/* The pages of one account, over policies kept in memory */

[CCode (cname = "g_assert_cmpuint", cheader_filename = "glib.h")]
extern void assert_cmpuint64 (uint64 n1, CompareOperator cmp, uint64 n2);

Variant limits (bool enforced, uint start, uint end, bool budgeted, uint daily) {
    var builder = new Mct.SessionLimitsBuilder ();
    builder.set_daily_schedule (enforced, start, end);
    builder.set_daily_limit (budgeted, daily);
    return builder.end ().serialize ();
}

Mct.SessionLimits read_limits (Variant value) {
    try {
        return Mct.SessionLimits.deserialize (value, 0);
    } catch (Error e) {
        error (e.message);
    }
}

/* Switches in the order they are on the page: weekends, daily schedule, time per day */
/* Each case's own policies, and for the ones that show a page, the window it is shown in */
FakeBackend backend;
Gtk.Window window;

void backend_up () {
    backend = new FakeBackend ();
}

void backend_down () {
    backend = null;
}

void window_up () {
    backend_up ();
    window = new Gtk.Window ();
}

void window_down () {
    // GLib also calls this for a case it frees without having run it (-p, a subprocess)
    if (window == null) {
        return;
    }

    window.destroy ();
    window = null;
    backend_down ();
}

void test_time_limits () {
    backend.policies["limits"] = limits (true, 8 * 3600, 20 * 3600, true, 90 * 60);
    backend.used = 45 * 60;
    var view = new PC.Widgets.TimeLimitView (backend, "Kim");
    wait_for (() => has_text (view, "Used today: 45 minutes"));

    var switches = find_all (view, typeof (Gtk.Switch));
    var weekend = (Gtk.Switch) switches[0];
    var schedule = (Gtk.Switch) switches[1];
    var budget = (Gtk.Switch) switches[2];
    var pickers = find_all (view, typeof (Granite.TimePicker));
    var from = (Granite.TimePicker) pickers[0];
    var to = (Granite.TimePicker) pickers[1];
    var choice = (Gtk.DropDown) find_all (view, typeof (Gtk.DropDown))[0];

    assert_true (schedule.active);
    assert_true (budget.active);
    assert_false (weekend.active);
    assert_cmpint (from.time.get_hour (), CompareOperator.EQ, 8);
    assert_cmpint (to.time.get_hour (), CompareOperator.EQ, 20);
    assert_cmpstr (((Gtk.StringObject) choice.selected_item).string, CompareOperator.EQ, "1 hour 30 minutes");
    assert_true (has_text (view, "Kim can only use the computer during this time"));
    // Reading it must not write it back
    settle ();
    assert_cmpint (backend.writes.length, CompareOperator.EQ, 0);
    // Nothing keeps weekend hours here, so they are not offered
    assert_false (weekend.get_parent ().visible);

    schedule.active = false;
    wait_for (() => backend.writes.length == 1);
    assert_cmpstr (backend.writes[0], CompareOperator.EQ, "limits");
    assert_true (has_text (view, "Screen Time is not limited."));
    var written = read_limits (backend.policies["limits"]);
    uint start, end, daily;
    assert_false (written.get_daily_schedule (out start, out end));
    assert_true (written.get_daily_limit (out daily));
    assert_cmpuint (daily, CompareOperator.EQ, 90 * 60);

    budget.active = false;
    wait_for (() => backend.writes.length == 2);
    assert_true (has_text (view, "No daily time limit."));
}

void test_weekend_hours () {
    backend.policies["limits"] = limits (true, 9 * 3600, 18 * 3600, false, 0);
    backend.policies["week"] = dict ("@a{sv} {}");
    var view = new PC.Widgets.TimeLimitView (backend, "Kim");
    var weekend = (Gtk.Switch) find_all (view, typeof (Gtk.Switch))[0];
    wait_for (() => weekend.get_parent ().visible);
    settle ();

    weekend.active = true;
    wait_for (() => "week" in backend.writes);
    settle ();
    // With weekends apart the family service writes today's hours, so malcontent's are left alone
    assert_false ("limits" in backend.writes);
    var week = backend.policies["week"];
    bool scheduled = false;
    assert_true (week.lookup ("Scheduled", "b", out scheduled));
    assert_true (scheduled);
    uint start, end, daily;
    week.lookup_value ("Weekend", new VariantType ("(uuu)")).get ("(uuu)", out start, out end, out daily);
    assert_cmpuint (start, CompareOperator.EQ, 9 * 3600);
    assert_cmpuint (end, CompareOperator.EQ, 18 * 3600);

    weekend.active = false;
    wait_for (() => "limits" in backend.writes);
    assert_cmpuint64 (backend.policies["week"].n_children (), CompareOperator.EQ, 0);
}

void test_weekend_hours_shown () {
    backend.policies["limits"] = limits (true, 0, 3600, false, 0);
    backend.policies["week"] = dict ("{'Scheduled': <true>, 'Budgeted': <true>, "
        + "'Weekdays': <(uint32 25200, uint32 68400, uint32 3600)>, "
        + "'Weekend': <(uint32 36000, uint32 79200, uint32 14400)>}");
    var view = new PC.Widgets.TimeLimitView (backend, "Kim");
    var switches = find_all (view, typeof (Gtk.Switch));
    wait_for (() => ((Gtk.Switch) switches[0]).active);
    var pickers = find_all (view, typeof (Granite.TimePicker));
    assert_cmpint (((Granite.TimePicker) pickers[0]).time.get_hour (), CompareOperator.EQ, 7);
    assert_cmpint (((Granite.TimePicker) pickers[1]).time.get_hour (), CompareOperator.EQ, 19);
    assert_cmpint (((Granite.TimePicker) pickers[2]).time.get_hour (), CompareOperator.EQ, 10);
    assert_cmpint (((Granite.TimePicker) pickers[3]).time.get_hour (), CompareOperator.EQ, 22);
    var choices = find_all (view, typeof (Gtk.DropDown));
    assert_cmpstr (((Gtk.StringObject) ((Gtk.DropDown) choices[0]).selected_item).string, CompareOperator.EQ, "1 hour");
    assert_cmpstr (((Gtk.StringObject) ((Gtk.DropDown) choices[1]).selected_item).string, CompareOperator.EQ, "4 hours");
}

void test_refused_limits () {
    backend.policies["limits"] = limits (false, 0, 3600, false, 0);
    var view = new PC.Widgets.TimeLimitView (backend, "Kim");
    settle ();
    backend.refuse = "Not allowed";
    ((Gtk.Switch) find_all (view, typeof (Gtk.Switch))[1]).active = true;
    wait_for (() => backend.errors.length == 1);
    assert_cmpstr (backend.errors[0], CompareOperator.EQ, "Not allowed");
}

void test_ai () {
    backend.policies["ai"] = dict ("{'allowed': <['creative', 'cloud']>}");
    var box = new PC.Widgets.AiBox (backend);
    var switches = find_all (box, typeof (Gtk.Switch));
    assert_cmpint (switches.length, CompareOperator.EQ, 6);
    wait_for (() => ((Gtk.Switch) switches[1]).active);
    assert_false (((Gtk.Switch) switches[0]).active);
    assert_true (((Gtk.Switch) switches[4]).active);
    assert_cmpint (backend.writes.length, CompareOperator.EQ, 0);

    ((Gtk.Switch) switches[0]).active = true;
    wait_for (() => backend.writes.length == 1);
    var allowed = backend.policies["ai"].lookup_value ("allowed", new VariantType ("as")).dup_strv ();
    assert_cmpstr (string.joinv (",", allowed), CompareOperator.EQ, "ask,creative,cloud");

    // A refused change goes back to what is in force
    backend.refuse = "No";
    ((Gtk.Switch) switches[2]).active = true;
    wait_for (() => backend.errors.length == 1 && !((Gtk.Switch) switches[2]).active);
}

Variant web_filter (Mct.WebFilterType type, string[] blocked = {}) {
    var builder = new Mct.WebFilterBuilder ();
    builder.set_filter_type (type);
    foreach (unowned var host in blocked) {
        builder.add_custom_block_list_entry (host);
    }
    return builder.end ().serialize ();
}

string[] custom (FakeBackend backend, string key) {
    var value = backend.policies["web"].lookup_value (key, null);
    if (value == null) {
        return {};
    }
    if (value.get_type_string () == "(bas)") {
        value = value.get_child_value (1);
    }
    return value.dup_strv ();
}

void add_website (Adw.EntryRow entry, string text) {
    entry.text = text;
    entry.apply ();
}

void test_websites () {
    backend.policies["web"] = web_filter (Mct.WebFilterType.NONE);
    var box = new PC.Widgets.InternetBox (backend);
    var filtering = (Adw.SwitchRow) find_row (box, "Filter Websites");
    var safe = (Adw.SwitchRow) find_row (box, "Safe Search");
    // The policy is read first
    settle ();
    assert_true (filtering.sensitive);
    assert_false (filtering.active);

    filtering.active = true;
    wait_for (() => backend.list_updates == 1);
    // Turning it on the first time also turns on safe search
    assert_true (safe.active);
    bool forced = false;
    assert_true (backend.policies["web"].lookup ("ForceSafeSearch", "b", out forced));
    assert_true (forced);

    var block = (Adw.EntryRow) find_row (box, "Website to block");
    add_website (block, "  HTTPS://www.Bad.Example/page?x=1 ");
    wait_for (() => backend.list_updates == 2);
    assert_cmpstr (block.text, CompareOperator.EQ, "");
    assert_cmpstr (string.joinv (",", custom (backend, "CustomBlockList")), CompareOperator.EQ, "bad.example");

    // Not a site: marked, and nothing written
    add_website (block, "nonsense");
    settle ();
    assert_true (block.has_css_class (Granite.STYLE_CLASS_ERROR));
    assert_cmpint (backend.list_updates, CompareOperator.EQ, 2);

    // Allowing a site takes it off the blocked list, with and without "www."
    add_website ((Adw.EntryRow) find_row (box, "Website to allow"), "bad.example");
    wait_for (() => backend.list_updates == 3);
    assert_cmpint (custom (backend, "CustomBlockList").length, CompareOperator.EQ, 0);
    assert_cmpstr (string.joinv (",", custom (backend, "CustomAllowList")), CompareOperator.EQ, "bad.example,www.bad.example");
    // Shown once, under the domain
    assert_nonnull (find_row (box, "bad.example"));
    assert_null (find_row (box, "www.bad.example"));

    var remove = (Gtk.Button) find_all (find_row (box, "bad.example"), typeof (Gtk.Button))[0];
    remove.clicked ();
    wait_for (() => backend.list_updates == 4);
    assert_cmpint (custom (backend, "CustomAllowList").length, CompareOperator.EQ, 0);
    assert_null (find_row (box, "bad.example"));
}

void test_websites_failure () {
    backend.policies["web"] = web_filter (Mct.WebFilterType.BLOCKLIST, { "one.example" });
    var box = new PC.Widgets.InternetBox (backend);
    wait_for (() => find_row (box, "one.example") != null);
    backend.refuse = "Administrator said no";
    ((Adw.SwitchRow) find_row (box, "Safe Search")).active = true;
    wait_for (() => has_text (box, "Could not apply the changes: Administrator said no"));
}

void test_websites_unavailable () {
    var box = new PC.Widgets.InternetBox (backend);
    var filtering = (Adw.SwitchRow) find_row (box, "Filter Websites");
    // The page warns that there is no filter to read
    wait_for (() => has_text (box, "Website blocking is not available."));
    assert_false (filtering.sensitive);
}

PC.AppEntry app (string name, string app_ref, string path) {
    return new PC.AppEntry () {
        id = name + ".desktop", name = name, description = "The %s program".printf (name),
        icon = new ThemedIcon ("application-default-icon"), app_ref = app_ref, path = path
    };
}

string[] blocked_apps (FakeBackend backend) {
    var filter = backend.policies["apps"].lookup_value ("AppFilter", new VariantType ("(bas)"));
    return filter.get_child_value (1).dup_strv ();
}

int shown_rows (Gtk.Widget root) {
    return find_all (root, typeof (PC.Widgets.AppRow)).length;
}

void test_blocked_apps () {
    backend.apps.add (app ("Zeta", "", "/usr/bin/zeta"));
    backend.apps.add (app ("Game", "app/org.example.Game/x86_64/stable", ""));
    backend.apps.add (app ("Phone", "android/com.example.phone", ""));
    backend.policies["apps"] = dict ("{'AppFilter': <(false, ['/usr/bin/zeta', 'android/com.example.phone', "
        + "'/usr/bin/elsewhere'])>}");
    var box = new PC.Widgets.AppsBox (backend);
    wait_for (() => shown_rows (box) == 2);

    // Unblocking one keeps the others, and what was blocked by other means
    var rows = find_all (box, typeof (PC.Widgets.AppRow));
    assert_cmpstr (((PC.Widgets.AppRow) rows[0]).app.name, CompareOperator.EQ, "Zeta");
    ((Gtk.Button) find_all (rows[0], typeof (Gtk.Button))[0]).clicked ();
    wait_for (() => backend.writes.length == 1);
    assert_cmpstr (string.joinv (",", blocked_apps (backend)), CompareOperator.EQ, "/usr/bin/elsewhere,android/com.example.phone");
    assert_cmpint (shown_rows (box), CompareOperator.EQ, 1);

    // Clear All
    // Kept in a variable: the loop only borrows what is in it
    var all = find_all (box, typeof (Gtk.Button));
    foreach (unowned var button in all.data) {
        if (button.tooltip_text == "Clear All") {
            assert_true (button.sensitive);
            ((Gtk.Button) button).clicked ();
        }
    }
    wait_for (() => backend.writes.length == 2);
    assert_cmpstr (string.joinv (",", blocked_apps (backend)), CompareOperator.EQ, "/usr/bin/elsewhere");
    assert_cmpint (shown_rows (box), CompareOperator.EQ, 0);
}

void test_age_rating () {
    backend.policies["apps"] = dict ("@a{sv} {}");
    var box = new PC.Widgets.AppsBox (backend);
    settle ();
    var age = (Gtk.DropDown) find_all (box, typeof (Gtk.DropDown))[0];
    assert_cmpuint (age.selected, CompareOperator.EQ, 0);
    age.selected = 2;
    wait_for (() => backend.writes.length == 1);
    var oars = backend.policies["apps"].lookup_value ("OarsFilter", new VariantType ("(sa{ss})"));
    assert_cmpstr (oars.get_child_value (0).get_string (), CompareOperator.EQ, "oars-1.1");
    assert_cmpuint64 (oars.get_child_value (1).n_children (), CompareOperator.GT, 0);

    // The same filter read back shows the same age
    var again = new PC.Widgets.AppsBox (backend);
    var shown = (Gtk.DropDown) find_all (again, typeof (Gtk.DropDown))[0];
    wait_for (() => shown.selected == 2);

    age.selected = 0;
    wait_for (() => backend.writes.length >= 2);
    assert_null (backend.policies["apps"].lookup_value ("OarsFilter", null));
}

void test_chooser () {
    var apps = new GenericArray<PC.AppEntry> ();
    apps.add (app ("Writer", "", "/usr/bin/writer"));
    apps.add (app ("Chess", "", "/usr/bin/chess"));
    var chooser = new PC.Widgets.AppChooser (apps);
    var list = (Gtk.ListBox) find_all (chooser, typeof (Gtk.ListBox))[0];
    // Sorted by name
    assert_cmpstr (((PC.Widgets.AppRow) list.get_row_at_index (0)).app.name, CompareOperator.EQ, "Chess");

    var search = (Gtk.SearchEntry) find_all (chooser, typeof (Gtk.SearchEntry))[0];
    chooser.present ();
    search.text = "writ";
    wait_for (() => list.get_row_at_index (0).get_child_visible () == false);
    assert_true (list.get_row_at_index (1).get_child_visible ());

    PC.AppEntry? chosen = null;
    chooser.app_chosen.connect ((entry) => chosen = entry);
    list.row_activated (list.get_row_at_index (1));
    assert_cmpstr (chosen.name, CompareOperator.EQ, "Writer");
    assert_false (chooser.visible);
    chooser.destroy ();
}

void test_usage () {
    var now = new DateTime.now_local ();
    var yesterday = now.add_days (-1).format ("%F");
    var start = now.to_unix () - 3600;
    backend.usage = """{ "date": "%s", "days": ["%s"],
        "apps": [ {"id": "game.desktop", "name": "Game", "icon": "", "seconds": 5400},
                  {"id": "", "name": "", "icon": "", "seconds": 90},
                  {"id": "?", "name": "", "icon": "", "seconds": 30} ],
        "timeline": [ {"id": "game.desktop", "start": %s, "seconds": 600},
                      {"id": "?", "start": %s, "seconds": 20},
                      {"id": "game.desktop", "start": %s, "seconds": 600} ] }""".printf (
        now.format ("%F"), yesterday, start.to_string (), (start + 600).to_string (), (start + 620).to_string ());
    var view = new PC.Widgets.UsageView (backend);
    window.child = view;
    window.present ();
    wait_for (() => has_text (view, "1 hour 30 minutes"));
    assert_true (has_text (view, "Desktop"));
    assert_true (has_text (view, "Not reported"));
    assert_true (has_text (view, "Under a minute"));
    var bars = find_all (view, typeof (Gtk.ProgressBar));
    assert_cmpfloat (((Gtk.ProgressBar) bars[0]).fraction, CompareOperator.EQ, 1.0);
    assert_cmpfloat (((Gtk.ProgressBar) bars[1]).fraction, CompareOperator.LT, 0.02);
    // The glance in between is left out, which joins the two stretches of the game into one
    var lists = find_all (view, typeof (Gtk.ListBox));
    assert_nonnull (((Gtk.ListBox) lists[1]).get_row_at_index (0));
    assert_null (((Gtk.ListBox) lists[1]).get_row_at_index (1));
    // An account nobody supervises has no activity to show
    settle ();
    assert_false (find_label (view, "Nothing was recorded on this day.").get_mapped ());

    var days = (Gtk.DropDown) find_all (view, typeof (Gtk.DropDown))[0];
    assert_cmpstr (((Gtk.StringObject) days.model.get_item (0)).string, CompareOperator.EQ, "Today");
    assert_cmpstr (((Gtk.StringObject) days.model.get_item (1)).string, CompareOperator.EQ, "Yesterday");
    days.selected = 1;
    wait_for (() => yesterday in backend.usage_asked);
}

void test_usage_unreadable () {
    var view = new PC.Widgets.UsageView (backend);
    window.child = view;
    window.present ();
    wait_for (() => has_text (view, "What was used can't be read: Nothing records it on this computer."));
}

public int main (string[] args) {
    var skip = start (ref args);
    if (skip != 0) {
        return skip;
    }
    // Refusals and missing policies are reported with warnings, which are what is being provoked
    var time = new TestSuite ("time");
    time.add (new TestCase ("limits", backend_up, test_time_limits, backend_down));
    time.add (new TestCase ("weekend", backend_up, test_weekend_hours, backend_down));
    time.add (new TestCase ("weekend-shown", backend_up, test_weekend_hours_shown, backend_down));
    time.add (new TestCase ("refused", backend_up, test_refused_limits, backend_down));
    TestSuite.get_root ().add_suite ((owned) time);
    var ai = new TestSuite ("ai");
    ai.add (new TestCase ("switches", backend_up, test_ai, backend_down));
    TestSuite.get_root ().add_suite ((owned) ai);
    var web = new TestSuite ("web");
    web.add (new TestCase ("sites", backend_up, test_websites, backend_down));
    web.add (new TestCase ("failure", backend_up, test_websites_failure, backend_down));
    web.add (new TestCase ("unavailable", backend_up, test_websites_unavailable, backend_down));
    TestSuite.get_root ().add_suite ((owned) web);
    var apps = new TestSuite ("apps");
    apps.add (new TestCase ("blocked", backend_up, test_blocked_apps, backend_down));
    apps.add (new TestCase ("age", backend_up, test_age_rating, backend_down));
    TestSuite.get_root ().add_suite ((owned) apps);
    Test.add_func ("/apps/chooser", test_chooser);
    var usage = new TestSuite ("usage");
    usage.add (new TestCase ("day", window_up, test_usage, window_down));
    usage.add (new TestCase ("unreadable", window_up, test_usage_unreadable, window_down));
    TestSuite.get_root ().add_suite ((owned) usage);
    return finish ();
}
