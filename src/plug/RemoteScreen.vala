/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/* Opens a viewer on a session of a linked computer, with what oculus-familyd answered to view_screen () or
 * open_desktop (). `failed` is called if the viewer never gets going. */
namespace PC.RemoteScreen {
    public delegate void Failed ();

    public async void open (string answer, string title, owned Failed failed) throws Error {
        var parser = new Json.Parser ();
        parser.load_from_data (answer);
        var reply = parser.get_root ().get_object ();

        var host = reply.get_string_member ("address");
        if (":" in host) {
            host = "[%s]".printf (host);
        }
        string[] arguments = {
            "/v:%s:%lld".printf (host, reply.get_int_member ("port")),
            "/u:%s".printf (reply.get_string_member ("username")),
            "/p:%s".printf (reply.get_string_member ("password")),
            "/cert:fingerprint:sha256:%s".printf (reply.get_string_member ("fingerprint")),
            "/t:%s".printf (title),
            "/smart-sizing",
            "+clipboard",
            "/log-level:ERROR"
        };
        var input_text = string.joinv ("\n", arguments) + "\n";

        // The password goes in on standard input, where other accounts can't read it
        var viewer = new Subprocess (SubprocessFlags.STDIN_PIPE, "xfreerdp", "/args-from:stdin");
        var input = viewer.get_stdin_pipe ();
        yield input.write_all_async (input_text.data, Priority.DEFAULT, null, null);
        yield input.close_async ();

        var opened = new DateTime.now_utc ();
        viewer.wait_async.begin (null, (obj, res) => {
            try {
                viewer.wait_async.end (res);
            } catch (Error e) {
                warning (e.message);
            }
            // Closing the window also ends with an error; one that never got going is worth saying
            if (!viewer.get_successful () && new DateTime.now_utc ().difference (opened) < 10 * TimeSpan.SECOND) {
                failed ();
            }
        });
    }
}
