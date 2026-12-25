/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

// The window, the report flow and the investigators. Every program they run is a shell script here, the model service
// and the desktop's D-Bus services are stand-ins on a private bus: nothing leaves this computer.

using Feedback;

[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

private string root;
private Gtk.Application app;
private FakeDesktop desktop;
private FakeModels local_models;
private FakeModels paired_models;

/* Helpers */

private string at (string name) {
    return Path.build_filename (root, name);
}

private void put (string name, string text) {
    try {
        DirUtils.create_with_parents (Path.get_dirname (at (name)), 0700);
        FileUtils.set_contents (at (name), text);
    } catch (FileError e) {
        error ("%s", e.message);
    }
}

private string got (string name) {
    string text = "";
    try {
        FileUtils.get_contents (at (name), out text);
    } catch (FileError e) {
        // Not written yet; the failed read leaves the out argument null
        text = "";
    }
    return text;
}

private void drop (string name) {
    FileUtils.unlink (at (name));
}

private delegate bool Check ();

private void spin (uint ms) {
    var loop = new MainLoop ();
    Timeout.add (ms, () => {
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
}

private void until (Check check, string what, int seconds = 15) {
    var end = get_monotonic_time () + seconds * TimeSpan.SECOND;
    while (!check ()) {
        if (get_monotonic_time () > end) {
            error ("Gave up waiting for %s", what);
        }
        spin (20);
    }
}

private void collect (Gtk.Widget widget, Type type, GenericArray<Gtk.Widget> found) {
    if (widget.get_type ().is_a (type)) {
        found.add (widget);
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        collect (child, type, found);
    }
}

private GenericArray<Gtk.Widget> all (Gtk.Widget widget, Type type) {
    var found = new GenericArray<Gtk.Widget> ();
    collect (widget, type, found);
    return found;
}

/* Shown, as far as the widgets above it go: pages of a stack that are not the current one do not count */
private bool shown (Gtk.Widget widget) {
    for (Gtk.Widget? w = widget; w != null; w = w.get_parent ()) {
        if (!w.visible || !w.get_child_visible ()) {
            return false;
        }
    }
    return true;
}

private Gtk.Button? find_button (Gtk.Widget widget, string label) {
    var widgets = all (widget, typeof (Gtk.Button));
    foreach (unowned var found in widgets.data) {
        var button = (Gtk.Button) found;
        if (button.label != null && button.label.replace ("_", "") == label && shown (button)) {
            return button;
        }
    }
    return null;
}

private void click (Gtk.Widget widget, string label) {
    until (() => find_button (widget, label) != null, "the button " + label);
    find_button (widget, label).clicked ();
}

private bool says (Gtk.Widget widget, string text) {
    var widgets = all (widget, typeof (Gtk.Label));
    foreach (unowned var found in widgets.data) {
        if (((Gtk.Label) found).label.contains (text) && shown (found)) {
            return true;
        }
    }
    return false;
}

private Gtk.Window? window_titled (string part) {
    foreach (unowned var window in Gtk.Window.list_toplevels ()) {
        var dialog = window as Gtk.Window;
        if (dialog != null && dialog.visible && says (dialog, part)) {
            return dialog;
        }
    }
    return null;
}

private Gtk.TextView[] text_views (Gtk.Widget widget) {
    Gtk.TextView[] views = {};
    var widgets = all (widget, typeof (Gtk.TextView));
    foreach (unowned var found in widgets.data) {
        views += (Gtk.TextView) found;
    }
    return views;
}

private string text_in (Gtk.TextView view) {
    Gtk.TextIter start, end;
    view.buffer.get_bounds (out start, out end);
    return view.buffer.get_text (start, end, false);
}

/* The stand-ins for programs */

private void program (string name, string body) {
    var path = "bin/" + name;
    put (path, "#!/bin/sh\nF='" + root + "'\n" + body + "\n");
    FileUtils.chmod (at (path), 0700);
}

private const string REPORT = """{"type":"report","question":"","options":[],"title":"Drift freezes","what_happened":"It froze on start","steps":"1. Open it","cause":"A lock","evidence":"A stack","logs":"drift: stuck","code":"src/MainWindow.vala:3 waits","area":"Pantheon desktop"}""";
private const string QUESTION = """{"type":"question","question":"Does it happen every time?","options":["Yes","No"],"title":"","what_happened":"","steps":"","cause":"","evidence":"","logs":"","code":"","area":""}""";

private void write_programs () {
    program ("gh", """case "$1 $2" in
"auth status") test -e "$F/signed-in" ;;
"auth login") echo '! First copy your one-time code: AB12-CD34'
    while [ ! -e "$F/accept" ] && [ ! -e "$F/refuse" ]; do sleep 0.05; done
    if [ -e "$F/accept" ]; then rm "$F/accept"; touch "$F/signed-in"; else rm "$F/refuse"; exit 1; fi ;;
"issue create") cat > "$F/body"; echo "$*" > "$F/issue"
    if [ -e "$F/post-fails" ]; then echo 'HTTP 502' >&2; exit 1; fi
    echo https://github.com/oculus-desktop/os-image/issues/7 ;;
esac""");
    program ("journalctl", """case "$*" in
*--follow*) cat "$F/follow.json" 2>/dev/null; exec sleep 30 ;;
*COREDUMP_PID=4242*) cat "$F/coredump.json" 2>/dev/null ;;
*COREDUMP_PID=*) ;;
*_PID=*) echo 'drift: last words'; echo 'ANOM_ABEND pid=4242' ;;
*) echo "$*" >> "$F/journal-calls"; cat "$F/journal" ;;
esac""");
    program ("coredumpctl", """case "$1" in
list) cat "$F/coredumps" 2>/dev/null ;;
info) echo 'PID: 77'; echo 'Boot ID: abc'; echo 'Signal: 6' ;;
dump) while [ $# -gt 0 ] && [ "$1" != "-o" ]; do shift; done
    if [ $# -gt 0 ]; then echo core > "$2"; else printf 'x\0thing-ERROR **: the lock was lost\0'; fi ;;
esac""");
    program ("eu-stack", """printf 'PID 4242 - core\nTID 4242:\n#0  0x0000000000001000 drift_main_window_load\n    /src/MainWindow.vala:3\nTID 4243:\n#0  0x1 poll\n'""");
    program ("rpm", """case "$1" in
-qf) case "$*" in
    */usr/bin/oculus-thing*) printf 'oculus-thing\n' ;;
    *oculus-drift*) printf 'oculus-drift-27.0-3.fc45' ;;
    *) exit 1 ;;
    esac ;;
-q) case "$*" in
    *nothing*) exit 1 ;;
    *) echo 'oculus-drift-27.0-3.fc45' ;;
    esac ;;
esac""");
    program ("flatpak", """case "$1" in
list) printf 'com.oculusdesktop.Drift\toculus\norg.example.Paint\toculus\n' ;;
info) case "$*" in
    *--show-origin*org.example.Flat*) echo oculus ;;
    *--show-origin*) exit 1 ;;
    *--show-permissions*) echo '[Context]'; echo 'shared=network;' ;;
    *nothing*) exit 1 ;;
    *Drift*) echo '  Version: 27.0-5'; echo '  Commit: 0123' ;;
    *Paint*) echo '  Commit: abcdef' ;;
    *) exit 1 ;;
    esac ;;
esac""");
    program ("rpm-ostree", """cat <<'END'
{"deployments":[{"booted":false},{"booted":true,"container-image-reference":"ostree-image-signed:docker://ghcr.io/oculus-desktop/os-image:latest","container-image-reference-digest":"sha256:feed","version":"45.1","requested-packages":["htop","tmux"]}]}
END""");
    program ("uname", "echo 7.3.0-test");
    program ("lspci", "echo '00:02.0 VGA compatible controller [0300]: Test GPU'; echo '00:1f.0 ISA bridge: other'");
    program ("mokutil", "echo 'SecureBoot enabled'");
    program ("git", """case "$*" in
clone*) for last; do :; done; mkdir -p "$last/.git" "$last/src"
    printf 'public class Drift.MainWindow : Gtk.Window {\n    // waits here\n    private void load () {\n    }\n}\n' > "$last/src/MainWindow.vala" ;;
*rev-parse*) echo 0123abcd ;;
*ls-files*) echo src/MainWindow.vala ;;
*grep*) echo 'src/MainWindow.vala:2:    // waits here' ;;
esac""");
    program ("claude", """if [ "$1 $2" = "auth status" ]; then test -e "$F/claude"; exit; fi
echo "$*" >> "$F/claude-calls"
cat >> "$F/claude-prompt"
mode=$(cat "$F/claude-mode" 2>/dev/null)
echo '{"type":"assistant","session_id":"s1","message":{"model":"claude-test","content":[{"type":"text","text":"Reading the logs"},{"type":"tool_use","name":"Bash","input":{"command":"journalctl -b"}}]}}'
case "$mode" in
fail) echo '{"type":"result","is_error":true,"result":"Out of credit"}'; exit 0 ;;
hang) exec sleep 30 ;;
ask) case "$*" in
    *--resume*) ;;
    *) printf '{"type":"result","session_id":"s1","structured_output":%s}\n' "$(cat "$F/question")"; exit 0 ;;
    esac ;;
esac
printf '{"type":"result","session_id":"s1","structured_output":%s}\n' "$(cat "$F/report")" """);
    program ("codex", """if [ "$1 $2" = "login status" ]; then test -e "$F/codex"; exit; fi
echo "$*" >> "$F/codex-calls"
cat >/dev/null
echo '{"type":"thread.started","thread_id":"t1"}'
echo '{"type":"item.started","item":{"type":"command_execution","command":"/bin/bash -lc '"'"'rpm -q thing'"'"'"}}'
printf '{"type":"item.completed","item":{"type":"agent_message","text":%s}}\n' "$(cat "$F/report-string")" """);
    put ("question", QUESTION);
    put ("report", REPORT);
    put ("report-string", "\"" + REPORT.escape ("") + "\"");
}

/* The model service */

private class FakeModels {
    public bool enabled = true;
    public string catalog = "{\"models\":[]}";
    public string models = "{\"data\":[]}";
    public string listed = "{\"models\":[]}";
    // What each chat request is answered with, in turn: the last one stays
    public string[] answers = {};
    public string[] requests = {};
    private Soup.Server server = new Soup.Server (null);

    public FakeModels (string socket) {
        server.add_handler (null, (s, message, path, query) => {
            var body = "{}";
            switch (path) {
                case "/oculus/v1/status": body = "{\"enabled\": %s}".printf (enabled.to_string ()); break;
                case "/v1/models": body = models; break;
                case "/oculus/v1/catalog": body = catalog; break;
                case "/oculus/v1/models": body = listed; break;
                case "/oculus/v1/installs": body = "{\"installs\":[]}"; break;
                case "/v1/chat/completions":
                    requests += (string) message.get_request_body ().flatten ().get_data ();
                    var answer = answers.length > 0 ? answers[0] : said ("nothing");
                    if (answers.length > 1) {
                        answers = answers[1:answers.length];
                    }
                    message.set_response ("text/event-stream", Soup.MemoryUse.COPY,
                                          ("data: " + answer + "\n\ndata: [DONE]\n\n").data);
                    message.set_status (200, null);
                    return;
                default:
                    message.set_status (404, null);
                    return;
            }
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
            message.set_status (200, null);
        });
        try {
            server.listen (new UnixSocketAddress (socket), 0);
        } catch (Error e) {
            error ("%s", e.message);
        }
    }

    private static string choice (Json.Object delta) {
        var object = new Json.Object ();
        var choices = new Json.Array ();
        var first = new Json.Object ();
        first.set_object_member ("delta", delta);
        choices.add_object_element (first);
        object.set_array_member ("choices", choices);
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (object);
        return Json.to_string (node, false);
    }

    public static string said (string content) {
        var delta = new Json.Object ();
        delta.set_string_member ("content", content);
        return choice (delta);
    }

    public static string called (string tool, string arguments) {
        var function = new Json.Object ();
        function.set_string_member ("name", tool);
        function.set_string_member ("arguments", arguments);
        var call = new Json.Object ();
        call.set_string_member ("id", "call-" + tool);
        call.set_object_member ("function", function);
        var calls = new Json.Array ();
        calls.add_object_element (call);
        var delta = new Json.Object ();
        delta.set_array_member ("tool_calls", calls);
        return choice (delta);
    }
}

/* The desktop's services on the private bus */

[DBus (name = "org.freedesktop.Notifications")]
private class FakeNotifications : Object {
    [DBus (visible = false)]
    public string[] shown = {};

    public uint notify (string app_name, uint replaces, string icon, string summary, string body, string[] actions,
                        HashTable<string, Variant> hints, int timeout) throws Error {
        shown += summary;
        return 9;
    }

    public signal void action_invoked (uint id, string action);
}

[DBus (name = "com.oculusdesktop.Pairing1")]
private class FakePairing : Object {
    [DBus (visible = false)]
    public string list = "[]";

    public string peers () throws Error {
        return list;
    }

    public string open_channel (string peer, string service) throws Error {
        return at ("paired.sock");
    }
}

[DBus (name = "com.oculusdesktop.Models1")]
private class FakeInstaller : Object {
    [DBus (visible = false)]
    public string[] started = {};

    public void start_install (string id) throws Error {
        started += id;
    }
}

private class FakeDesktop {
    public FakeNotifications notifications = new FakeNotifications ();
    public FakePairing pairing = new FakePairing ();
    public FakeInstaller installer = new FakeInstaller ();

    public FakeDesktop () {
        try {
            var bus = Bus.get_sync (BusType.SESSION);
            bus.register_object ("/org/freedesktop/Notifications", notifications);
            bus.register_object ("/com/oculusdesktop/Pairing1", pairing);
            bus.register_object ("/com/oculusdesktop/Models1", installer);
            foreach (unowned var name in new string[] { "org.freedesktop.Notifications", "com.oculusdesktop.Pairing1",
                                                        "com.oculusdesktop.Models1" }) {
                bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                               new Variant ("(su)", name, 4), null, DBusCallFlags.NONE, -1);
            }
        } catch (Error e) {
            error ("%s", e.message);
        }
    }
}

/* Fixtures */

private const string CATALOG = """{"models":[
{"id":"big","name":"Big Model","kind":"coding","debug_rank":9,"download_bytes":1000,"licence":"MIT","fit":{"placement":"cpu"}},
{"id":"small","name":"Small Model","kind":"coding","debug_rank":2,"download_bytes":10,"fit":{"placement":"gpu"}}]}""";
private const string LISTED = """{"models":[
{"id":"small","name":"Small Model","kind":"coding","where":"local","tools":true},
{"id":"cloud:claude","name":"Cloudy","kind":"chat","where":"cloud:anthropic","tools":true}]}""";

/* Before each test: signed in, AI on, no agent, one small local model, nothing paired */
private void set_up () {
    foreach (unowned var name in new string[] { "claude", "codex", "claude-mode", "claude-calls", "claude-prompt",
                                                "codex-calls", "post-fails", "accept", "refuse", "body", "issue",
                                                "policy/%u".printf ((uint) Posix.getuid ()) }) {
        drop (name);
    }
    put ("signed-in", "");
    put ("journal", "Dec 25 host com.oculusdesktop.Drift[4]: cannot open /home/someone/x\nDec 25 host other[5]: quiet\n");
    local_models.enabled = true;
    local_models.catalog = CATALOG;
    local_models.models = "{\"data\":[{\"id\":\"small\"}]}";
    local_models.listed = LISTED;
    local_models.answers = { FakeModels.said (REPORT) };
    local_models.requests = {};
    desktop.pairing.list = "[]";
    Feedback.Application.settings.set_string ("engine", "");
    Marble.AiGate.get_default ().refresh ();
    until (() => Marble.AiGate.get_default ().available, "AI to be on");
}

private void tear_down () {
    // What asked for a window's handle, as opening a link does, is answered first
    spin (300);
    foreach (var window in app.get_windows ().copy ()) {
        window.destroy ();
    }
    foreach (unowned var window in Gtk.Window.list_toplevels ()) {
        ((Gtk.Window) window).destroy ();
    }
    spin (50);
}

private Component drift () {
    return new Component () {
        id = "com.oculusdesktop.Drift", name = "Drift", category = APPS, flatpak = true,
        bugtracker = "https://github.com/oculus-desktop/oculus-drift/issues"
    };
}

private Gtk.Window hold (Gtk.Widget child) {
    var window = new Gtk.Window () { child = child, default_width = 600, default_height = 700, application = app };
    window.present ();
    return window;
}

private ReportFlow open_flow (Component component, string crash_pid = "", Draft? draft = null) {
    var flow = new ReportFlow (component, crash_pid, draft);
    hold (flow);
    return flow;
}

private Gtk.DropDown engine_drop (ReportFlow flow) {
    var drops = all (flow, typeof (Gtk.DropDown));
    return (Gtk.DropDown) drops.data[0];
}

private void choose (ReportFlow flow, string title) {
    var drop = engine_drop (flow);
    var names = (Gtk.StringList) drop.model;
    for (uint i = 0; i < names.get_n_items (); i++) {
        if (names.get_string (i).has_prefix (title)) {
            drop.selected = i;
            return;
        }
    }
    error ("No engine called %s", title);
}

private void describe (ReportFlow flow) {
    until (() => find_button (flow, "Review…") != null || find_button (flow, "Write It Myself") != null,
           "the description page");
    text_views (flow)[0].buffer.text = "It froze";
}

private void wait_for_engines (ReportFlow flow) {
    until (() => find_button (flow, "Investigate") != null, "the engines");
}

/* The report as it stands on the review page */
private string reviewed (ReportFlow flow) {
    until (() => find_button (flow, "Post Report") != null, "the review page", 30);
    foreach (unowned var view in text_views (flow)) {
        if (view.monospace) {
            return text_in (view);
        }
    }
    assert_not_reached ();
}

/* Programs */

private void test_system_info () {
    var loop = new MainLoop ();
    SystemInfo.collect.begin ((obj, res) => {
        var info = SystemInfo.collect.end (res);
        assert_cmpstr (info.image_digest, CompareOperator.EQ, "sha256:feed");
        assert_true (info.status.contains ("Booted image: ghcr.io/oculus-desktop/os-image:latest\n"));
        assert_true (info.status.contains ("Layered packages: htop tmux"));
        assert_true (info.hardware.contains ("Kernel: 7.3.0-test"));
        assert_true (info.hardware.contains ("Test GPU"));
        assert_false (info.hardware.contains ("ISA bridge"));
        assert_true (info.hardware.contains ("SecureBoot enabled"));
        loop.quit ();
    });
    loop.run ();
}

private string version_of (Component component) {
    var loop = new MainLoop ();
    var version = "";
    SystemInfo.version_of.begin (component, (obj, res) => {
        version = SystemInfo.version_of.end (res);
        loop.quit ();
    });
    loop.run ();
    return version;
}

private void test_versions () {
    assert_cmpstr (version_of (drift ()), CompareOperator.EQ, "27.0-5");
    assert_cmpstr (version_of (new Component () { id = "org.example.Paint", flatpak = true }),
                   CompareOperator.EQ, "commit abcdef");
    assert_cmpstr (version_of (new Component () { id = "org.example.nothing", flatpak = true }), CompareOperator.EQ, "");
    assert_cmpstr (version_of (new Component () { id = "panel" }), CompareOperator.EQ, "");
    assert_cmpstr (version_of (new Component () { id = "drift", desktop_file = "/x/oculus-drift.desktop" }),
                   CompareOperator.EQ, "oculus-drift-27.0-3.fc45");
}

private Json.Object core_entry () {
    var object = new Json.Object ();
    object.set_string_member ("COREDUMP_PID", "4242");
    object.set_string_member ("COREDUMP_TID", "4242");
    object.set_string_member ("COREDUMP_UID", "1000");
    object.set_string_member ("COREDUMP_EXE", "/usr/bin/oculus-thing");
    object.set_string_member ("COREDUMP_SIGNAL", "6");
    object.set_string_member ("COREDUMP_SIGNAL_NAME", "SIGABRT");
    object.set_string_member ("COREDUMP_TIMESTAMP", "1766600000000000");
    object.set_string_member ("COREDUMP_CMDLINE", "oculus-thing --start");
    object.set_string_member ("COREDUMP_FILENAME", at ("journal"));
    object.set_string_member ("COREDUMP_ENVIRON", "G_DEBUG=fatal-criticals\nSECRET=x");
    object.set_string_member ("COREDUMP_PROC_MAPS", "00-01 r-xp 0 0 0 /opt/addon/libextra.so\n");
    object.set_string_member ("COREDUMP_PROC_STATUS", "Threads:\t2\n");
    object.set_string_member ("COREDUMP_OPEN_FDS", "0:/dev/null\npos: 0\n1:/dev/null\n");
    object.set_string_member ("COREDUMP_PROC_LIMITS", "Max open files            1024  4096  files\n");
    object.set_string_member ("MESSAGE", "Process dumped core.\nStack trace of thread 4242:\n#0  0x1 abort (libc.so.6 + 0x1)\nStack trace of thread 4243:\n#0  0x2 poll (libc.so.6 + 0x2)");
    return object;
}

private void write_crash () {
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (core_entry ());
    put ("coredump.json", Json.to_string (node, false) + "\n");
}

private void test_crash_record () {
    write_crash ();
    put ("coredumps", "Thu 2025-12-25 08:26:15 EST 4242 1000 1000 SIGABRT present /usr/bin/oculus-thing 1M\n");
    var loop = new MainLoop ();
    CrashRecord.collect.begin ("4242", 20000, (obj, res) => {
        var record = CrashRecord.collect.end (res);
        assert_true (record.contains ("Installed from:"));
        assert_true (record.contains ("Signal: SIGABRT (6)"));
        assert_true (record.contains ("drift: last words"));
        assert_false (record.contains ("ANOM_ABEND"));
        assert_true (record.contains ("thing-ERROR **: the lock was lost"));
        assert_true (record.contains ("drift_main_window_load"));
        assert_true (record.contains ("G_DEBUG=fatal-criticals"));
        assert_false (record.contains ("SECRET=x"));
        assert_true (record.contains ("/opt/addon/libextra.so"));
        loop.quit ();
    });
    loop.run ();
    // The core unpacked to read the stack is not left behind
    var cache = Path.build_filename (Environment.get_user_cache_dir (), "oculus-feedback");
    try {
        var dir = Dir.open (cache);
        unowned string? name;
        while ((name = dir.read_name ()) != null) {
            assert_false (name.has_prefix ("core-"));
        }
    } catch (FileError e) {
        error ("%s", e.message);
    }

    // With no journal entry, what coredumpctl prints, without what identifies the PC
    loop = new MainLoop ();
    Diagnostics.crash_of.begin ("com.oculusdesktop.Thing", "77", 2000, (obj, res) => {
        var record = Diagnostics.crash_of.end (res);
        assert_true (record.contains ("Signal: 6"));
        assert_false (record.contains ("Boot ID"));
        loop.quit ();
    });
    loop.run ();

    // The newest crash of the component, found by the program's path
    loop = new MainLoop ();
    Diagnostics.crash_of.begin ("com.oculusdesktop.Thing", "", 2000, (obj, res) => {
        assert_true (Diagnostics.crash_of.end (res).contains ("SIGABRT"));
        loop.quit ();
    });
    loop.run ();
    drop ("coredumps");
}

private void test_source_tree () {
    var loop = new MainLoop ();
    SourceTree? tree = null;
    SourceTree.fetch.begin ("com.oculusdesktop.Drift", "oculus-drift-27.0-3.fc45", (obj, res) => {
        tree = SourceTree.fetch.end (res);
        loop.quit ();
    });
    loop.run ();
    assert_nonnull (tree);
    assert_cmpstr (tree.repository, CompareOperator.EQ, "oculus-drift");
    assert_cmpstr (tree.commit, CompareOperator.EQ, "0123abcd");
    assert_true (tree.read ("src/MainWindow.vala", 2, 1).contains ("waits here"));
    assert_cmpstr (tree.read ("../../etc/passwd", 1), CompareOperator.EQ, "");

    loop = new MainLoop ();
    tree.search.begin ("waits", (obj, res) => {
        assert_true (tree.search.end (res).has_prefix ("src/MainWindow.vala:2:"));
        loop.quit ();
    });
    loop.run ();

    loop = new MainLoop ();
    tree.locate.begin ("#0  0x1000 drift_main_window_load (com.oculusdesktop.Drift + 0x10)\n", 4, (obj, res) => {
        var frames = tree.locate.end (res);
        assert_cmpint (frames.length, CompareOperator.EQ, 1);
        assert_cmpstr (frames[0].path, CompareOperator.EQ, "src/MainWindow.vala");
        assert_cmpint (frames[0].line, CompareOperator.EQ, 3);
        loop.quit ();
    });
    loop.run ();
}

/* The report flow */

private void test_sign_in () {
    drop ("signed-in");
    var flow = open_flow (drift ());
    var left = 0;
    flow.back.connect (() => left++);
    put ("refuse", "");
    click (flow, "Sign In");
    until (() => says (flow, "GitHub did not sign you in"), "the refusal");

    click (flow, "Sign In");
    until (() => says (flow, "AB12-CD34"), "the code");
    click (flow, "Copy and Open GitHub");
    put ("accept", "");
    until (() => find_button (flow, "Review…") != null || find_button (flow, "Write It Myself") != null,
           "the description page");
    click (flow, "Back");
    assert_cmpint (left, CompareOperator.EQ, 1);
}

private void test_write_by_hand () {
    local_models.models = "{\"data\":[]}";
    local_models.catalog = "{\"models\":[]}";
    local_models.listed = "{\"models\":[]}";
    write_crash ();
    var flow = open_flow (drift (), "4242");
    var closed = 0;
    flow.close_requested.connect (() => closed++);
    until (() => text_in (text_views (flow)[0]).contains ("closed unexpectedly"), "the crash's words");

    // Nothing said, nothing to review
    text_views (flow)[0].buffer.text = "";
    click (flow, "Review…");
    until (() => says (flow, "Say what happened first."), "the reminder");

    text_views (flow)[0].buffer.text = "It froze";
    text_views (flow)[1].buffer.text = "It opens";
    click (flow, "Review…");
    var body = reviewed (flow);
    assert_true (body.contains ("It froze"));
    assert_true (body.contains ("It opens"));
    assert_true (body.contains ("com.oculusdesktop.Drift"));
    assert_true (body.contains ("SIGABRT"));
    // What names the person is gone
    assert_false (body.contains ("/home/someone"));

    click (flow, "Back");
    until (() => find_button (flow, "Review…") != null, "the description again");
    click (flow, "Review…");
    reviewed (flow);
    put ("post-fails", "");
    click (flow, "Post Report");
    until (() => says (flow, "It was not posted: HTTP 502"), "the failure");
    drop ("post-fails");
    click (flow, "Post Report");
    until (() => says (flow, "Your report is filed."), "the thanks");
    assert_true (got ("body").contains ("It froze"));
    assert_true (got ("issue").contains ("--title"));
    click (flow, "Close");
    assert_cmpint (closed, CompareOperator.EQ, 1);
}

private void test_draft () {
    var draft = Draft.parse ("""{"component":"com.oculusdesktop.Drift","title":"Agent's title","what_happened":"It hung","expected":"No hang","steps":"1. Start","cause":"A loop","area":"Pantheon desktop","written_by":"Some Agent"}""");
    assert_nonnull (draft);
    drop ("signed-in");
    var flow = open_flow (drift (), "", draft);
    // Signed in first, then straight on to the review
    put ("accept", "");
    click (flow, "Sign In");
    var body = reviewed (flow);
    assert_true (body.contains ("It hung"));
    assert_true (body.contains ("A loop"));
    assert_true (body.contains ("Some Agent"));
    click (flow, "Back");
    assert_cmpstr (text_in (text_views (flow)[0]), CompareOperator.EQ, "It hung");
}

private void test_outside_app () {
    var paint = new Component () {
        id = "org.example.Paint", name = "Paint", category = APPS, flatpak = true,
        bugtracker = "https://example.invalid/bugs"
    };
    var flow = open_flow (paint);
    var closed = 0;
    flow.close_requested.connect (() => closed++);
    click (flow, "Report Upstream");
    until (() => closed == 1, "the flow to ask to close");
    assert_cmpint (closed, CompareOperator.EQ, 1);
}

/* Investigations */

private void test_claude () {
    put ("claude", "");
    put ("claude-mode", "ask");
    var flow = open_flow (drift ());
    describe (flow);
    wait_for_engines (flow);
    choose (flow, "Claude Code");

    // Nothing runs until it is allowed
    click (flow, "Investigate");
    until (() => window_titled ("Let Claude Code investigate?") != null, "the question");
    click (window_titled ("Let Claude Code investigate?"), "Cancel");
    assert_cmpstr (got ("claude-calls"), CompareOperator.EQ, "");

    click (flow, "Investigate");
    until (() => window_titled ("Let Claude Code investigate?") != null, "the question");
    click (window_titled ("Let Claude Code investigate?"), "Investigate");
    until (() => says (flow, "Does it happen every time?"), "its question", 30);
    assert_true (says (flow, "Bash: journalctl -b"));
    click (flow, "Yes");
    var body = reviewed (flow);
    assert_true (body.contains ("It froze on start"));
    assert_true (body.contains ("claude-test"));
    assert_true (body.contains ("src/MainWindow.vala"));
    assert_true (got ("claude-calls").contains ("--resume s1"));
    assert_true (got ("claude-prompt").contains ("They answered: Yes"));
    assert_cmpstr (Feedback.Application.settings.get_string ("engine"), CompareOperator.EQ, "agent:claude");
}

private void allow (ReportFlow flow, string title) {
    click (flow, "Investigate");
    until (() => window_titled ("Let %s investigate?".printf (title)) != null, "the question");
    click (window_titled ("Let %s investigate?".printf (title)), "Investigate");
}

private void test_agent_failures () {
    put ("claude", "");
    put ("claude-mode", "fail");
    var flow = open_flow (drift ());
    describe (flow);
    wait_for_engines (flow);
    choose (flow, "Claude Code");
    allow (flow, "Claude Code");
    until (() => says (flow, "The investigation failed: Out of credit"), "the failure", 30);

    // Stopped by the person: back to the description, with nothing to complain of
    put ("claude-mode", "hang");
    allow (flow, "Claude Code");
    until (() => says (flow, "Bash: journalctl -b"), "its first step", 30);
    click (flow, "Stop");
    until (() => find_button (flow, "Write It Myself") != null, "the description", 30);
    assert_false (says (flow, "The investigation failed"));
}

private void test_codex () {
    put ("codex", "");
    var flow = open_flow (drift ());
    describe (flow);
    wait_for_engines (flow);
    choose (flow, "Codex");
    allow (flow, "Codex");
    var body = reviewed (flow);
    assert_true (body.contains ("It froze on start"));
    assert_true (got ("codex-calls").contains ("--ignore-user-config"));
}

private void test_local_model () {
    write_crash ();
    put ("coredumps", "Thu 2025-12-25 08:26:15 EST 4242 1000 1000 SIGABRT present /usr/bin/oculus-drift 1M\n");
    local_models.answers = {
        FakeModels.called ("system_info", "{}"),
        FakeModels.called ("app_info", "{}"),
        FakeModels.called ("app_info", "{\"id\":\"-bad\"}"),
        FakeModels.called ("app_info", "{\"id\":\"org.example.nothing\"}"),
        FakeModels.called ("read_journal", "{\"contains\":\"cannot open\",\"unit\":\"x\",\"warnings_only\":true}"),
        FakeModels.called ("read_journal", "{\"previous_boot\":true}"),
        FakeModels.called ("list_crashes", "{}"),
        FakeModels.called ("crash_backtrace", "{\"pid\":\"4242\"}"),
        FakeModels.called ("crash_backtrace", "{\"pid\":\"; rm\"}"),
        FakeModels.called ("search_code", "{\"text\":\"waits\"}"),
        FakeModels.called ("read_code", "{\"path\":\"src/MainWindow.vala\",\"line\":3}"),
        FakeModels.called ("ask_user", "{\"question\":\"When did it start?\",\"options\":[\"Today\"]}"),
        FakeModels.said (REPORT)
    };
    var flow = open_flow (drift ());
    describe (flow);
    wait_for_engines (flow);
    choose (flow, "Small Model");
    click (flow, "Investigate");
    until (() => says (flow, "When did it start?"), "its question", 30);
    var entry = (Gtk.Entry) null;
    var widgets = all (flow, typeof (Gtk.Entry));
    foreach (unowned var found in widgets.data) {
        if (shown (found)) {
            entry = (Gtk.Entry) found;
        }
    }
    entry.text = "Yesterday";
    click (flow, "Answer");
    var body = reviewed (flow);
    assert_true (body.contains ("It froze on start"));
    assert_true (body.contains ("Small Model"));
    assert_true (body.contains ("on this computer"));

    // What the tools gave the model, with the person's folders taken out
    var last = local_models.requests[local_models.requests.length - 1];
    assert_true (last.contains ("sha256:feed"));
    assert_true (last.contains ("shared=network"));
    assert_true (last.contains ("That is not an app id."));
    assert_true (last.contains ("cannot open"));
    assert_true (last.contains ("pid must be the number"));
    assert_true (last.contains ("waits here"));
    assert_true (last.contains ("Yesterday"));
    assert_false (last.contains ("/home/someone"));
    assert_true (got ("journal-calls").contains ("--boot=-1"));
    drop ("coredumps");
}

private void test_model_without_a_report () {
    local_models.answers = { FakeModels.said ("I looked around."), FakeModels.said (QUESTION),
                             FakeModels.said ("Still thinking.") };
    var flow = open_flow (drift ());
    describe (flow);
    wait_for_engines (flow);
    choose (flow, "Small Model");
    click (flow, "Investigate");
    until (() => says (flow, "Does it happen every time?"), "its question", 30);
    click (flow, "No");
    until (() => says (flow, "The model did not write a report."), "the failure", 30);
    var last = local_models.requests[local_models.requests.length - 1];
    assert_true (last.contains ("You did not end with the JSON object"));
    assert_true (last.contains ("They answered: No"));
}

private void test_cloud_model () {
    var flow = open_flow (drift ());
    describe (flow);
    wait_for_engines (flow);
    choose (flow, "Cloudy");
    click (flow, "Investigate");
    // Leaving this computer asks first
    until (() => window_titled ("Cloudy") != null || window_titled ("Anthropic") != null, "the consent sheet");
    assert_cmpint (local_models.requests.length, CompareOperator.EQ, 0);
}

private void test_paired_and_offer () {
    desktop.pairing.list = """[{"id":"p0","name":"Off","online":false},{"id":"p1","name":"Desktop","online":true}]""";
    paired_models.catalog = CATALOG;
    paired_models.models = "{\"data\":[{\"id\":\"big\"}]}";
    paired_models.listed = """{"models":[{"id":"big","name":"Big Model","kind":"coding","where":"local","tools":true}]}""";
    var flow = open_flow (drift ());
    describe (flow);
    wait_for_engines (flow);
    var names = (Gtk.StringList) engine_drop (flow).model;
    assert_cmpstr (names.get_string (0), CompareOperator.EQ, "Big Model on Desktop");

    // A better model this PC could run is offered for download
    click (flow, "Install Big Model");
    until (() => desktop.installer.started.length == 1, "the install to start");
    assert_cmpstr (desktop.installer.started[0], CompareOperator.EQ, "big");
}

private void test_parents_rules () {
    put ("claude", "");
    put ("policy/%u".printf ((uint) Posix.getuid ()), "ask\n");
    var flow = open_flow (drift ());
    describe (flow);
    wait_for_engines (flow);
    var names = (Gtk.StringList) engine_drop (flow).model;
    for (uint i = 0; i < names.get_n_items (); i++) {
        assert_cmpstr (names.get_string (i), CompareOperator.NE, "Claude Code");
    }
    assert_null (find_button (flow, "Install Big Model"));
}

/* The window */

private Gtk.ListBox category_list (Gtk.Widget window) {
    var rows = all (window, typeof (CategoryRow));
    return (Gtk.ListBox) rows.data[0].get_parent ();
}

private MainWindow open_window () {
    var window = new MainWindow (app);
    window.present ();
    // The components are only in the window once a category is chosen
    var categories = category_list (window);
    categories.row_activated (categories.get_row_at_index (0));
    until (() => row (window, "Drift") != null && row (window, "Paint") != null, "the apps", 60);
    return window;
}

private RepoRow? row (Gtk.Widget window, string name) {
    var widgets = all (window, typeof (RepoRow));
    foreach (unowned var found in widgets.data) {
        if (((RepoRow) found).component.name == name) {
            return (RepoRow) found;
        }
    }
    return null;
}

private void test_window_lists () {
    var window = open_window ();
    assert_cmpstr (row (window, "Drift").component.bugtracker, CompareOperator.EQ,
                   "https://github.com/oculus-desktop/oculus-drift/issues");
    assert_true (row (window, "Drift").component.flatpak);
    var send = find_button (window, "Send Feedback…");
    assert_false (send.sensitive);

    var apps = (Gtk.ListBox) row (window, "Drift").get_parent ();
    apps.select_row (row (window, "Drift"));
    assert_true (row (window, "Drift").selected);
    assert_false (row (window, "Paint").selected);
    assert_true (send.sensitive);

    var entries = all (window, typeof (Gtk.SearchEntry));
    var search = (Gtk.SearchEntry) entries.data[0];
    search.text = "pain";
    until (() => row (window, "Paint").get_child_visible () && !row (window, "Drift").get_child_visible (), "the search");
    search.text = "nothing like this";
    until (() => says (window, "No results found"), "no results");
    search.text = "";

    apps.row_activated (row (window, "Drift"));
    until (() => find_button (window, "Review…") != null || find_button (window, "Write It Myself") != null,
           "the report");
    click (window, "Back");
    until (() => find_button (window, "Send Feedback…") != null, "the list");
}

private void test_window_draft_and_crash () {
    var window = new MainWindow (app);
    window.present ();
    // Asked before the apps are known: opened once they are
    window.report_draft (Draft.parse ("""{"component":"com.oculusdesktop.Drift","what_happened":"It hung"}"""));
    assert_true (reviewed_in (window).contains ("It hung"));

    var other = open_window ();
    other.report_draft (Draft.parse ("""{"component":"nothing","what_happened":"x"}"""));
    until (() => window_titled ("This report cannot be filed here") != null, "the refusal");
    // Part of the image, with no launcher
    other.report_draft (Draft.parse ("""{"component":"oculus-thing","what_happened":"Part of the image"}"""));
    assert_true (reviewed_in (other).contains ("Part of the image"));

    write_crash ();
    var third = new MainWindow (app);
    third.present ();
    third.report_crash ("4242");
    until (() => text_views (third).length > 0 && text_in (text_views (third)[0]).contains ("closed unexpectedly"),
           "the crash report", 60);
}

private string reviewed_in (Gtk.Widget window) {
    until (() => find_button (window, "Post Report") != null, "the review page", 60);
    foreach (unowned var view in text_views (window)) {
        if (view.monospace) {
            return text_in (view);
        }
    }
    assert_not_reached ();
}

private void test_window_without_ai () {
    local_models.enabled = false;
    Marble.AiGate.get_default ().refresh ();
    until (() => !Marble.AiGate.get_default ().available, "AI to be off");
    var window = open_window ();
    var closed = false;
    window.close_request.connect (() => {
        closed = true;
        return false;
    });
    var paint = row (window, "Paint");
    // Somebody else's app goes to its own tracker, in the browser, and Feedback is done
    ((Gtk.ListBox) paint.get_parent ()).row_activated (paint);
    until (() => closed, "the window to close");
}

/* The program itself */

private Subprocess run_program (string[] args, SubprocessFlags flags) {
    var argv = new string[] { Environment.get_variable ("FEEDBACK_PROGRAM") };
    foreach (unowned var arg in args) {
        argv += arg;
    }
    try {
        return new Subprocess.newv (argv, flags);
    } catch (Error e) {
        error ("%s", e.message);
    }
}

private int check_command (string input) {
    var process = run_program ({ "--check-command" }, SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDERR_SILENCE);
    try {
        process.communicate_utf8 (input, null, null, null);
    } catch (Error e) {
        error ("%s", e.message);
    }
    return process.get_exit_status ();
}

private void test_check_command () {
    assert_cmpint (check_command ("{\"tool_input\":{\"command\":\"rpm -q oculus-drift\"}}"), CompareOperator.EQ, 0);
    assert_cmpint (check_command ("{\"tool_input\":{\"command\":\"rm -rf /\"}}"), CompareOperator.EQ, 2);
    assert_cmpint (check_command ("not json"), CompareOperator.EQ, 2);
}

private void test_watching_for_crashes () {
    // A keyfile, so that what the watcher sets can be read here
    Environment.set_variable ("GSETTINGS_BACKEND", "keyfile", true);
    var entry = core_entry ();
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (entry);
    var crash = Json.to_string (node, false);
    put ("follow.json", "not json\n" + crash.replace ("\"COREDUMP_SIGNAL\":\"6\"", "\"COREDUMP_SIGNAL\":\"15\"")
         + "\n" + crash + "\n" + crash + "\n");
    var watcher = run_program ({ "--watch-crashes" }, SubprocessFlags.NONE);
    var shown = desktop.notifications.shown.length;
    until (() => desktop.notifications.shown.length > shown, "the offer");
    spin (1000);
    // Once a day for one program, and nothing for one that was told to stop
    assert_cmpint (desktop.notifications.shown.length, CompareOperator.EQ, shown + 1);
    assert_cmpstr (desktop.notifications.shown[shown], CompareOperator.EQ, "Oculus-thing closed unexpectedly");

    desktop.notifications.action_invoked (1, "off");
    desktop.notifications.action_invoked (9, "off");
    var keyfile = "config/glib-2.0/settings/keyfile";
    until (() => got (keyfile).contains ("notify-crashes=false"), "the offers to be turned off");
    watcher.force_exit ();
    Environment.set_variable ("GSETTINGS_BACKEND", "memory", true);
}

private void test_bad_draft () {
    put ("bad.json", "{}");
    var process = run_program ({ "--draft", at ("bad.json") }, SubprocessFlags.STDERR_PIPE);
    string errors;
    try {
        process.communicate_utf8 (null, null, null, out errors);
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpint (process.get_exit_status (), CompareOperator.EQ, 1);
    assert_true (errors.contains ("is not a report draft"));
}

/* The world */

private void remove_tree (string path) {
    if (!FileUtils.test (path, FileTest.IS_SYMLINK) && FileUtils.test (path, FileTest.IS_DIR)) {
        try {
            var dir = Dir.open (path);
            unowned string? name;
            while ((name = dir.read_name ()) != null) {
                remove_tree (Path.build_filename (path, name));
            }
        } catch (FileError e) {
        }
        DirUtils.remove (path);
    } else {
        FileUtils.unlink (path);
    }
}

private void install_app (string id, string name, string tracker) {
    var share = "flatpak/exports/share/";
    put (share + "applications/" + id + ".desktop",
         "[Desktop Entry]\nType=Application\nName=" + name + "\nExec=true\nX-Flatpak=" + id + "\n");
    put (share + "metainfo/" + id + ".metainfo.xml",
         "<?xml version=\"1.0\"?>\n<component type=\"desktop-application\"><id>" + id + "</id><name>" + name +
         "</name><summary>x</summary><url type=\"bugtracker\">" + tracker + "</url></component>\n");
}

private void add (TestSuite suite, string name, TestFixtureFunc test) {
    suite.add (new TestCase (name, set_up, test, tear_down));
}

public static int main (string[] args) {
    if (Environment.get_variable ("DISPLAY") == null && Environment.get_variable ("WAYLAND_DISPLAY") == null) {
        return 77;
    }
    try {
        root = DirUtils.make_tmp ("feedback-ui-XXXXXX");
    } catch (FileError e) {
        error ("%s", e.message);
    }
    foreach (unowned var name in new string[] { "home", "data", "config", "cache", "state", "run", "bin", "policy" }) {
        DirUtils.create (at (name), 0700);
    }
    Environment.set_variable ("HOME", at ("home"), true);
    Environment.set_variable ("XDG_DATA_HOME", at ("data"), true);
    Environment.set_variable ("XDG_CONFIG_HOME", at ("config"), true);
    Environment.set_variable ("XDG_CACHE_HOME", at ("cache"), true);
    Environment.set_variable ("XDG_STATE_HOME", at ("state"), true);
    Environment.set_variable ("XDG_RUNTIME_DIR", at ("run"), true);
    Environment.set_variable ("XDG_DATA_DIRS", at ("flatpak/exports/share") + ":/usr/share", true);
    Environment.set_variable ("PATH", at ("bin") + ":/usr/bin:/bin", true);
    Environment.set_variable ("OCULUS_MODELS_SOCKET", at ("models.sock"), true);
    Environment.set_variable ("OCULUS_AI_POLICY_DIR", at ("policy"), true);
    Environment.set_variable ("GSETTINGS_BACKEND", "memory", true);
    Environment.set_variable ("GIO_USE_VFS", "local", true);
    write_programs ();
    // Links open in a stand-in: on a real desktop the tests must not start a browser
    put ("data/applications/browser.desktop",
         "[Desktop Entry]\nType=Application\nName=Browser\nExec=true %u\nNoDisplay=true\n"
         + "MimeType=x-scheme-handler/http;x-scheme-handler/https;\n");
    put ("config/mimeapps.list", "[Default Applications]\nx-scheme-handler/http=browser.desktop\n"
         + "x-scheme-handler/https=browser.desktop\n");
    install_app ("com.oculusdesktop.Drift", "Drift", "https://github.com/oculus-desktop/oculus-drift/issues");
    install_app ("org.example.Paint", "Paint", "https://example.invalid/bugs");

    Test.init (ref args);
    // Before GTK starts its threads: GTestDBus forks a watcher
    var bus = new TestDBus (TestDBusFlags.NONE);
    var display = Environment.get_variable ("DISPLAY");
    bus.up ();
    if (display != null) {
        Environment.set_variable ("DISPLAY", display, true);
    }
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", bus.get_bus_address (), true);
    if (!Gtk.init_check ()) {
        remove_tree (root);
        return 77;
    }
    // The private bus has no portal or accounts service, and AppStream warns about the image's own apps
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR);

    local_models = new FakeModels (at ("models.sock"));
    paired_models = new FakeModels (at ("paired.sock"));
    desktop = new FakeDesktop ();
    app = new Feedback.Application ();
    app.application_id = "com.oculusdesktop.feedback.test";
    try {
        app.register (null);
    } catch (Error e) {
        error ("%s", e.message);
    }
    app.hold ();
    app.get_dbus_connection ().exit_on_close = false;

    var programs = new TestSuite ("programs");
    add (programs, "system-info", test_system_info);
    add (programs, "versions", test_versions);
    add (programs, "crash-record", test_crash_record);
    add (programs, "source-tree", test_source_tree);
    add (programs, "check-command", test_check_command);
    add (programs, "watching-for-crashes", test_watching_for_crashes);
    add (programs, "bad-draft", test_bad_draft);
    TestSuite.get_root ().add_suite ((owned) programs);
    var flow = new TestSuite ("flow");
    add (flow, "sign-in", test_sign_in);
    add (flow, "write-by-hand", test_write_by_hand);
    add (flow, "draft", test_draft);
    add (flow, "outside-app", test_outside_app);
    TestSuite.get_root ().add_suite ((owned) flow);
    var investigate = new TestSuite ("investigate");
    add (investigate, "claude", test_claude);
    add (investigate, "agent-failures", test_agent_failures);
    add (investigate, "codex", test_codex);
    add (investigate, "local-model", test_local_model);
    add (investigate, "model-without-a-report", test_model_without_a_report);
    add (investigate, "cloud-model", test_cloud_model);
    add (investigate, "paired-and-offer", test_paired_and_offer);
    add (investigate, "parents-rules", test_parents_rules);
    TestSuite.get_root ().add_suite ((owned) investigate);
    var windows = new TestSuite ("window");
    add (windows, "lists", test_window_lists);
    add (windows, "draft-and-crash", test_window_draft_and_crash);
    add (windows, "without-ai", test_window_without_ai);
    TestSuite.get_root ().add_suite ((owned) windows);

    var result = Test.run ();
    remove_tree (root);
    bus.stop ();
    return result;
}
