/*
 * SPDX-License-Identifier: LGPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 *                         2015 Adam Bieńkowski
 *                         2026 Oculus Desktop Project
 */

/* Website blocking for one account: maintained block lists by category, plus sites blocked or allowed by hand.
 * The policy is malcontent's web filter; malcontent-webd downloads the lists and the resolver applies them. */
public class PC.Widgets.InternetBox : Gtk.Box {
    private const string CATALOG = "/usr/share/oculus-family/filter-lists.json";

    private class Category : Object {
        public string id;
        public string name;
        public string description;
        public string url;
        public bool recommended;
        public Adw.SwitchRow row;
    }

    public PC.Backend backend { get; construct; }

    private Category[] categories = {};
    private Category? bypass = null;
    private string[] always_allow = {};
    private string source = "";

    // What the filter holds, as last read or about to be written
    private Mct.WebFilterType filter_type = NONE;
    private bool safe_search = false;
    private HashTable<string, string> block_lists = new HashTable<string, string> (str_hash, str_equal);
    private HashTable<string, string> allow_lists = new HashTable<string, string> (str_hash, str_equal);
    private GenericArray<string> blocked = new GenericArray<string> ();
    private GenericArray<string> allowed = new GenericArray<string> ();

    private bool loading = false;
    private Adw.SwitchRow filter_row;
    private Adw.SwitchRow safe_row;
    private Adw.PreferencesGroup category_group;
    private Adw.PreferencesGroup blocked_group;
    private Adw.PreferencesGroup allowed_group;
    private GenericArray<Gtk.Widget> blocked_rows = new GenericArray<Gtk.Widget> ();
    private GenericArray<Gtk.Widget> allowed_rows = new GenericArray<Gtk.Widget> ();
    private Gtk.Box details;
    private Gtk.Spinner spinner;
    private Gtk.Label status_label;

    public InternetBox (PC.Backend backend) {
        Object (backend: backend);
    }

    construct {
        orientation = VERTICAL;
        load_catalog ();

        filter_row = new Adw.SwitchRow () {
            title = _("Filter Websites"),
            subtitle = _("Applies to the web browser and other apps made for Oculus")
        };
        filter_row.notify["active"].connect (() => {
            if (!loading) {
                set_filtering (filter_row.active);
            }
        });
        var filter_group = new Adw.PreferencesGroup ();
        filter_group.add (filter_row);

        category_group = new Adw.PreferencesGroup () {
            title = _("Block Categories"),
            description = source != "" ? _("Lists from %s, updated daily").printf (source) : null
        };
        foreach (unowned var category in categories) {
            category.row = new Adw.SwitchRow () {
                title = category.name,
                subtitle = category.description
            };
            category.row.notify["active"].connect (() => {
                if (!loading) {
                    toggle_categories ();
                }
            });
            category_group.add (category.row);
        }

        safe_row = new Adw.SwitchRow () {
            title = _("Safe Search"),
            subtitle = _("Make search engines leave out explicit results")
        };
        safe_row.notify["active"].connect (() => {
            if (!loading) {
                safe_search = safe_row.active;
                save.begin ();
            }
        });
        var search_group = new Adw.PreferencesGroup ();
        search_group.add (safe_row);

        blocked_group = entry_group (_("Also Block"), _("Website to block"), (host) => {
            drop_site (allowed, host);
            add_site (blocked, host);
        });
        allowed_group = entry_group (_("Always Allow"), _("Website to allow"), (host) => {
            // Both names: an entry for "www." on a list would otherwise win over allowing the domain
            foreach (unowned var name in new string[] { host, "www." + host }) {
                drop_site (blocked, name);
                add_site (allowed, name);
            }
        });

        details = new Gtk.Box (VERTICAL, 24);
        details.append (category_group);
        details.append (search_group);
        details.append (blocked_group);
        details.append (allowed_group);

        spinner = new Gtk.Spinner ();
        status_label = new Gtk.Label ("") {
            wrap = true,
            xalign = 0,
            hexpand = true
        };
        status_label.add_css_class (Granite.STYLE_CLASS_DIM_LABEL);
        var status_box = new Gtk.Box (HORIZONTAL, 6);
        status_box.append (spinner);
        status_box.append (status_label);

        var box = new Gtk.Box (VERTICAL, 24) {
            margin_top = 6,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12
        };
        box.append (filter_group);
        box.append (status_box);
        box.append (details);

        append (new Gtk.ScrolledWindow () {
            child = new Adw.Clamp () {
                child = box,
                maximum_size = 640
            },
            hscrollbar_policy = NEVER,
            vexpand = true
        });

        // Changed elsewhere: the blocked page's "allow", or another administrator
        backend.changed.connect (() => load.begin ());
        backend.notify["saving"].connect (() => spinner.spinning = backend.saving > 0);
        load.begin ();
    }

    private void load_catalog () {
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (CATALOG);
            var root = parser.get_root ().get_object ();
            source = root.get_string_member ("source");
            foreach (var element in root.get_array_member ("lists").get_elements ()) {
                categories += category_from (element.get_object ());
            }
            bypass = category_from (root.get_object_member ("always_block"));
            foreach (var element in root.get_array_member ("always_allow").get_elements ()) {
                always_allow += element.get_string ();
            }
        } catch (Error e) {
            warning ("No list catalog: %s", e.message);
        }
    }

    private static Category category_from (Json.Object object) {
        return new Category () {
            id = object.get_string_member ("id"),
            name = object.get_string_member ("name"),
            description = object.get_string_member ("description"),
            url = object.get_string_member ("url"),
            recommended = object.get_boolean_member ("default")
        };
    }

    private delegate void HostAction (string host);

    /* A list of sites with a field to add one */
    private Adw.PreferencesGroup entry_group (string title, string placeholder, owned HostAction action) {
        var group = new Adw.PreferencesGroup () {
            title = title
        };
        var entry = new Adw.EntryRow () {
            title = placeholder,
            show_apply_button = true,
            input_purpose = URL
        };
        entry.apply.connect (() => {
            var host = host_from (entry.text);
            if (host == null) {
                entry.add_css_class (Granite.STYLE_CLASS_ERROR);
                return;
            }
            entry.text = "";
            action (host);
            show_sites ();
            save.begin ();
        });
        entry.changed.connect (() => entry.remove_css_class (Granite.STYLE_CLASS_ERROR));
        group.add (entry);
        return group;
    }

    /* "https://www.Example.com/page" and "example.com" both mean the site example.com (and its subdomains) */
    private static string? host_from (string text) {
        var host = text.strip ().down ();
        var scheme = host.index_of ("://");
        if (scheme >= 0) {
            host = host.substring (scheme + 3);
        }
        var end = 0;
        while (end < host.length && host[end] != '/' && host[end] != '?' && host[end] != '#') {
            end++;
        }
        host = host.substring (0, end);
        if (host.has_prefix ("www.") && host.index_of_char ('.', 4) > 0) {
            host = host.substring (4);
        }
        return "." in host && Mct.WebFilter.validate_domain_name (host) ? host : null;
    }

    private static void add_site (GenericArray<string> list, string host) {
        if (!list.find_with_equal_func (host, str_equal)) {
            list.add (host);
        }
    }

    private static void drop_site (GenericArray<string> list, string host) {
        uint index;
        if (list.find_with_equal_func (host, str_equal, out index)) {
            list.remove_index (index);
        }
    }

    private async void load () {
        try {
            var filter = Mct.WebFilter.deserialize (yield backend.get_policy ("web"), 0);
            filter_type = filter.get_filter_type ();
            safe_search = filter.get_force_safe_search ();
            block_lists = new HashTable<string, string> (str_hash, str_equal);
            allow_lists = new HashTable<string, string> (str_hash, str_equal);
            var lists = filter.get_block_lists ();
            if (lists != null) {
                lists.foreach ((id, url) => block_lists[id] = url);
            }
            lists = filter.get_allow_lists ();
            if (lists != null) {
                lists.foreach ((id, url) => allow_lists[id] = url);
            }
            blocked = new GenericArray<string> ();
            foreach (unowned var host in filter.get_custom_block_list ()) {
                blocked.add (host);
            }
            allowed = new GenericArray<string> ();
            foreach (unowned var host in filter.get_custom_allow_list ()) {
                allowed.add (host);
            }
            filter_row.sensitive = true;
            show ();
        } catch (Error e) {
            warning ("Unable to get the web filter: %s", e.message);
            filter_type = NONE;
            status_label.label = _("Website blocking is not available.");
            filter_row.sensitive = false;
            details.visible = false;
        }
    }

    private new void show () {
        loading = true;
        filter_row.active = filter_type != NONE;
        safe_row.active = safe_search;
        foreach (unowned var category in categories) {
            category.row.active = category.id in block_lists;
        }
        // "Only allowed sites" is set with other tools; categories don't apply to it
        category_group.visible = filter_type != ALLOWLIST && categories.length > 0;
        blocked_group.visible = filter_type != ALLOWLIST;
        details.visible = filter_type != NONE;
        loading = false;
        show_sites ();
        if (backend.saving == 0) {
            show_updated ();
        }
    }

    private void show_sites () {
        fill (blocked_group, blocked_rows, blocked);
        fill (allowed_group, allowed_rows, allowed);
    }

    private void fill (Adw.PreferencesGroup group, GenericArray<Gtk.Widget> rows, GenericArray<string> sites) {
        foreach (unowned var row in rows.data) {
            group.remove (row);
        }
        rows.remove_range (0, rows.length);
        foreach (unowned var host in sites.data) {
            // Allowed because the computer needs them, not by anyone's choice
            if (sites == allowed && host in always_allow) {
                continue;
            }
            // Shown with the domain it belongs to
            if (host.has_prefix ("www.") && sites.find_with_equal_func (host.substring (4), str_equal)) {
                continue;
            }
            var button = new Gtk.Button.from_icon_name ("edit-delete-symbolic") {
                valign = CENTER,
                tooltip_text = _("Remove %s").printf (host)
            };
            button.add_css_class ("flat");
            var row = new Adw.ActionRow () {
                title = Markup.escape_text (host)
            };
            row.add_suffix (button);
            var name = host;
            button.clicked.connect (() => {
                drop_site (sites, name);
                drop_site (sites, "www." + name);
                show_sites ();
                save.begin ();
            });
            group.add (row);
            rows.add (row);
        }
    }

    private void set_filtering (bool on) {
        if (on) {
            filter_type = BLOCKLIST;
            // The first time: the categories most parents would want, and safe search
            if (block_lists.size () == 0 && blocked.length == 0) {
                safe_search = true;
                foreach (unowned var category in categories) {
                    if (category.recommended) {
                        block_lists[category.id] = category.url;
                    }
                }
            }
            add_companions ();
        } else {
            filter_type = NONE;
        }
        show ();
        save.begin ();
    }

    private void toggle_categories () {
        foreach (unowned var category in categories) {
            if (category.row.active) {
                block_lists[category.id] = category.url;
            } else {
                block_lists.remove (category.id);
            }
        }
        add_companions ();
        save.begin ();
    }

    /* With any category on, also block the ways around it, and keep what the computer itself needs reachable */
    private void add_companions () {
        if (bypass == null) {
            return;
        }
        block_lists.remove (bypass.id);
        if (block_lists.size () > 0) {
            block_lists[bypass.id] = bypass.url;
            foreach (unowned var host in always_allow) {
                add_site (allowed, host);
            }
        }
    }

    private async void save () {
        if (!backend.can_edit) {
            return;
        }
        var builder = new Mct.WebFilterBuilder ();
        builder.set_filter_type (filter_type);
        builder.set_force_safe_search (safe_search);
        block_lists.foreach ((id, url) => builder.add_block_list (id, url));
        allow_lists.foreach ((id, url) => builder.add_allow_list (id, url));
        foreach (unowned var host in blocked.data) {
            builder.add_custom_block_list_entry (host);
        }
        foreach (unowned var host in allowed.data) {
            builder.add_custom_allow_list_entry (host);
        }
        var filter = builder.end ();

        status_label.label = _("Applying…");
        string? failure = null;
        try {
            yield backend.set_policy ("web", filter.serialize (), {
                "FilterType", "BlockLists", "AllowLists", "CustomBlockList", "CustomAllowList", "ForceSafeSearch"
            });
            yield backend.update_lists ();
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            failure = e.message;
        }

        if (backend.saving == 0) {
            if (failure == null) {
                show_updated ();
            } else {
                status_label.label = _("Could not apply the changes: %s").printf (failure);
            }
        }
    }

    private void show_updated () {
        status_label.label = "";
        if (filter_type == NONE) {
            return;
        }
        var when = backend.lists_updated ();
        status_label.label = when != null
            ? _("Lists last updated %s").printf (Granite.DateTime.get_relative_datetime (when.to_local ()))
            : _("The lists have not been downloaded yet.");
    }
}
