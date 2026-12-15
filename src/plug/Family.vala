/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

namespace PC {
    /* oculus-familyd: links between computers, and the settings of the ones managed from here */
    [DBus (name = "com.oculusdesktop.Family1")]
    public interface FamilyService : Object {
        public signal void changed ();
        public signal void requests_changed ();

        public abstract async string get_state () throws GLib.Error;
        public abstract async string get_peers () throws GLib.Error;
        public abstract async void invite_parent (string device_id, string[] users) throws GLib.Error;
        public abstract async void cancel_invitation (string device_id) throws GLib.Error;
        public abstract async void remove_parent (string link_id) throws GLib.Error;
        public abstract async void add_device (string device_id, string password, string ssh_key) throws GLib.Error;
        public abstract async string get_device_status (string link_id) throws GLib.Error;
        public abstract async void remove_device (string link_id, bool force) throws GLib.Error;
        public abstract async string get_device_policy (string link_id, string user) throws GLib.Error;
        public abstract async string set_device_policy (string link_id, string user, string kind, string value,
                                                        string base_revision) throws GLib.Error;
        public abstract async string get_applications (string user) throws GLib.Error;
        public abstract async string get_week (string user) throws GLib.Error;
        public abstract async void set_week (string user, string plan) throws GLib.Error;
        public abstract async string get_app_usage (string user, string date) throws GLib.Error;
        public abstract async string get_device_app_usage (string link_id, string user, string date) throws GLib.Error;
        public abstract async string get_activity (string user, string date) throws GLib.Error;
        public abstract async string get_device_activity (string link_id, string user, string date) throws GLib.Error;
        public abstract async string view_screen (string link_id, string user) throws GLib.Error;
        public abstract async string open_desktop (string link_id) throws GLib.Error;
        public abstract async bool can_ask () throws GLib.Error;
        public abstract async string get_time_status (string user) throws GLib.Error;
        public abstract async void ask_website (string host) throws GLib.Error;
        public abstract async string get_requests () throws GLib.Error;
        public abstract async void set_relaying (bool enabled) throws GLib.Error;

        public static bool is_installed () {
            return FileUtils.test ("/usr/libexec/oculus-familyd", FileTest.EXISTS);
        }

        private static FamilyService? instance = null;

        public static async FamilyService get_default () throws GLib.Error {
            if (instance == null) {
                instance = yield Bus.get_proxy<FamilyService> (
                    BusType.SYSTEM, "com.oculusdesktop.Family1", "/com/oculusdesktop/Family1"
                );
                // Calls can wait for an administrator password
                ((DBusProxy) instance).g_default_timeout = int.MAX;
            }
            return instance;
        }
    }
}
