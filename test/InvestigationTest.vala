/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

using Feedback;

const string CATALOG = """{"models":[
 {"id":"small","name":"Small","kind":"chat","debug_rank":10,"download_bytes":1,"fit":{"placement":"gpu"}},
 {"id":"mid","name":"Mid","kind":"coding","debug_rank":20,"download_bytes":2,"fit":{"placement":"gpu"}},
 {"id":"big","name":"Big","kind":"coding","debug_rank":30,"download_bytes":3,"fit":{"placement":"gpu-offload"}},
 {"id":"huge","name":"Huge","kind":"coding","debug_rank":40,"download_bytes":4,"fit":{"placement":"none"}},
 {"id":"draw","name":"Draw","kind":"image","debug_rank":99,"fit":{"placement":"gpu"}},
 {"id":"chatty","name":"Chatty","kind":"chat","fit":{"placement":"gpu"}}
]}""";

GenericSet<string> set_of (string id) {
    var set = new GenericSet<string> (str_hash, str_equal);
    set.add (id);
    return set;
}

void test_model_choice () {
    try {
        var ranked = ModelChoice.rank (CATALOG, set_of ("mid"));
        assert_cmpuint (ranked.length, CompareOperator.EQ, 4);
        assert_cmpstr (ModelChoice.best_installed (ranked).id, CompareOperator.EQ, "mid");
        // "huge" does not run here
        assert_cmpstr (ModelChoice.install_offer (ranked).id, CompareOperator.EQ, "big");
        var full = ModelChoice.rank (CATALOG, set_of ("big"));
        assert_true (ModelChoice.install_offer (full) == null);
        var old = ModelChoice.rank (
            """{"models":[{"id":"c","kind":"coding","fit":{"placement":"gpu"}},{"id":"d","kind":"chat","fit":{"placement":"gpu"}}]}""",
            set_of ("x")
        );
        assert_cmpuint (old.length, CompareOperator.EQ, 1);
        assert_true (ModelChoice.best_installed (old) == null);
    } catch (Error e) {
        error (e.message);
    }
}

void test_claude_events () {
    var tool = AgentEvents.claude ("""{"type":"assistant","session_id":"s1","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"journalctl -b"}}]}}""");
    assert_cmpstr (tool.progress, CompareOperator.EQ, "Bash: journalctl -b");
    assert_cmpstr (tool.session_id, CompareOperator.EQ, "s1");
    var done = AgentEvents.claude ("""{"type":"result","subtype":"success","is_error":false,"session_id":"s1","result":"","structured_output":{"type":"question","question":"When?"}}""");
    assert_true (Reply.parse (done.answer).is_question);
    var failed = AgentEvents.claude ("""{"type":"result","is_error":true,"result":"Not logged in"}""");
    assert_cmpstr (failed.error, CompareOperator.EQ, "Not logged in");
    assert_cmpstr (AgentEvents.claude ("not json").answer, CompareOperator.EQ, "");
}

void test_codex_events () {
    assert_cmpstr (AgentEvents.codex ("""{"type":"thread.started","thread_id":"t9"}""").session_id, CompareOperator.EQ, "t9");
    var command = AgentEvents.codex ("""{"type":"item.started","item":{"type":"command_execution","command":"coredumpctl list"}}""");
    assert_cmpstr (command.progress, CompareOperator.EQ, "coredumpctl list");
    var wrapped = AgentEvents.codex ("""{"type":"item.started","item":{"type":"command_execution","command":"/usr/bin/bash -lc 'coredumpctl info 7'"}}""");
    assert_cmpstr (wrapped.progress, CompareOperator.EQ, "coredumpctl info 7");
    var answer = AgentEvents.codex ("""{"type":"item.completed","item":{"type":"agent_message","text":"{\"type\":\"report\",\"what_happened\":\"x\"}"}}""");
    assert_false (Reply.parse (answer.answer).is_question);
    var failed = AgentEvents.codex ("""{"type":"turn.failed","error":{"message":"quota"}}""");
    assert_cmpstr (failed.error, CompareOperator.EQ, "quota");
}

private void test_log_lines () {
    var files = "com.oculusdesktop.files";
    assert_true (Feedback.Diagnostics.mentions ("Dec 24 08:00:00 pc com.oculusdesktop.files[12]: broke", files));
    assert_true (Feedback.Diagnostics.mentions ("Dec 24 08:00:00 pc io.elementary.files[12]: broke", files));
    assert_true (Feedback.Diagnostics.mentions ("Dec 24 08:00:00 pc systemd[1]: app-flatpak-com.oculusdesktop.files-9.scope: Failed", files));
    assert_false (Feedback.Diagnostics.mentions ("Dec 24 08:00:00 pc podman[12]: createFiles=abc, files=3", files));
    assert_cmpint (Feedback.Diagnostics.clip_line (string.nfill (5000, 'a')).length, CompareOperator.LT, 400);
}

private void test_crash_record () {
    var found = new GenericArray<string> ();
    var run = new StringBuilder ();
    var core = "\x01MR(app:12): GLib-GIO-ERR\x01\x01MRtop.App:12): GLib-GIO-ERROR **: 08:59:09.3: Settings schema 'x' is not installed\x01"
        + "(com.example.App:12): GLib-GIO-ERROR **: 08:59:09.3: Settings schema 'x' is not installed\x01%s:%d: assertion failed: %s\x01"
        + "thread 'main' pani";
    // Cut in the middle of a message, as two reads would
    Feedback.CrashRecord.scan (core.data, run, found);
    Feedback.CrashRecord.scan ("cked at src/main.rs:4: no\x01".data, run, found);
    assert_cmpint (found.length, CompareOperator.EQ, 2);
    assert_true (found[0].has_prefix ("(com.example.App:12): GLib-GIO-ERROR"));
    assert_cmpstr (found[1], CompareOperator.EQ, "thread 'main' panicked at src/main.rs:4: no");

    var entry = new Json.Object ();
    entry.set_string_member ("COREDUMP_SIGNAL_NAME", "SIGABRT");
    entry.set_string_member ("COREDUMP_EXE", "/usr/bin/app");
    entry.set_string_member ("COREDUMP_TID", "7");
    entry.set_string_member ("COREDUMP_ENVIRON", "API_TOKEN=secret\nG_DEBUG=fatal-warnings\nHOME=/home/sam");
    entry.set_string_member ("COREDUMP_PACKAGE_JSON",
        """{"libc.so.6":{"name":"glibc","version":"2.42"},"libother.so":{"name":"other","version":"1"}}""");
    entry.set_string_member ("COREDUMP_PROC_MAPS",
        "1-2 r-xp 0 0:1 1 /usr/lib64/libc.so.6\n2-3 r-xp 0 0:1 2 /opt/hook/libhook.so\n3-4 r--p 0 0:1 3 /home/sam/letter.txt");
    entry.set_string_member ("COREDUMP_OPEN_FDS", "0:/dev/null\npos:\t0\n\n1:/home/sam/letter.txt\npos:\t0");
    entry.set_string_member ("MESSAGE", "Process 7 dumped core.\n\nModule libc.so.6 from rpm glibc\n"
        + "Stack trace of thread 9:\n#0  poll (libc.so.6 + 0x1)\nStack trace of thread 7:\n#0  abort (libc.so.6 + 0x2)");
    var text = Feedback.CrashRecord.format (entry, { "gave up" }, "last words", "", 3);
    assert_true (text.contains ("crashed 3 times"));
    assert_true (text.contains ("gave up"));
    assert_true (text.contains ("last words"));
    assert_true (text.index_of ("abort (libc") < text.index_of ("poll (libc"));
    assert_true (text.contains ("libc.so.6: glibc 2.42"));
    assert_false (text.contains ("other 1"));
    assert_true (text.contains ("G_DEBUG=fatal-warnings"));
    assert_false (text.contains ("secret"));
    assert_true (text.contains ("/opt/hook/libhook.so"));
    assert_true (text.contains ("Open files: 2"));
    assert_false (text.contains ("letter.txt"));

    // A sandboxed program's threads are numbered from 1, and its stacks name whole paths
    entry.set_string_member ("MESSAGE", "Stack trace of thread 2:\n#0  n/a (/usr/lib64/libc.so.6 + 0x2)\n"
        + "Stack trace of thread 5:\n#0  poll (libc.so.6 + 0x1)");
    text = Feedback.CrashRecord.format (entry, {}, "", "", 1);
    assert_true (text.contains ("crashed:\n#0  n/a"));
    assert_true (text.contains ("libc.so.6: glibc 2.42"));
}

private void test_what_is_known () {
    var local = Feedback.CrashRecord.installed_from ("/home/sam/build/app", "", "");
    assert_true (local.contains ("local build"));
    assert_cmpstr (Feedback.CrashRecord.installed_from ("/app/bin/web", "com.oculusdesktop.web", ""), CompareOperator.EQ, "the Flatpak com.oculusdesktop.web");
    assert_cmpstr (Feedback.CrashRecord.installed_from ("/usr/bin/mutter", "", "mutter-50-1"), CompareOperator.EQ, "the OS package mutter-50-1");

    var brief = new Feedback.Brief () { component_name = "Drift", installed_as = "a Flatpak 1.0", area = "Pantheon desktop" };
    assert_true (brief.description ().contains ("Installed as: a Flatpak 1.0\nArea: Pantheon desktop"));

    assert_cmpstr (Feedback.CrashRecord.first_thread ("PID 7 - core\nTID 7:\n#0  0x1 abort\n    /s/a.c:3\nTID 8:\n#0  0x2 poll\n"), CompareOperator.EQ, "#0  0x1 abort\n    /s/a.c:3\n");
}

/* A GLib fixture: a folder for the source to be in */
private string scratch;

private void scratch_up () {
    try {
        scratch = DirUtils.make_tmp ("source-XXXXXX");
    } catch (FileError e) {
        error ("%s", e.message);
    }
}

private void scratch_down () {
    DirUtils.remove (scratch);
}

private void test_source () {
    assert_cmpstr (Feedback.SourceTree.repository_of ("com.oculusdesktop.Drift"), CompareOperator.EQ, "oculus-drift");
    assert_cmpstr (Feedback.SourceTree.repository_of ("org.gnome.Papers"), CompareOperator.EQ, "");
    assert_cmpstr (Feedback.SourceTree.tag_of ("oculus-files-27.0-13.fc45"), CompareOperator.EQ, "27.0-13");

    try {
        var folder = scratch;
        DirUtils.create (Path.build_filename (folder, "src"), 0700);
        var file = Path.build_filename (folder, "src", "A.vala");
        FileUtils.set_contents (file, "class A {\n    settings = new Settings (id);\n}\n");
        FileUtils.symlink ("/etc/hostname", Path.build_filename (folder, "src", "B.vala"));
        var source = new Feedback.SourceTree ("oculus-a", folder, "abc");

        var cited = source.cite ("src/A.vala:2 no schema\nsrc/A.vala:99 made up\nsrc/Nope.vala:1 made up\n"
            + "../../etc/passwd.txt:1 outside\nsrc/B.vala:1 a link out");
        assert_cmpstr (cited, CompareOperator.EQ, "- [`src/A.vala:2`](https://github.com/oculus-desktop/oculus-a/blob/abc/src/A.vala#L2): "
            + "`settings = new Settings (id);` — no schema\n");
        assert_false (source.cite ("src/A.vala:2 settings = new Settings (id);").contains ("—"));

        FileUtils.unlink (Path.build_filename (folder, "src", "B.vala"));
        FileUtils.unlink (file);
        DirUtils.remove (Path.build_filename (folder, "src"));
    } catch (Error e) {
        assert_not_reached ();
    }
}

private void test_who_investigated () {
    assert_cmpstr (Feedback.Investigator.ran_on ("Qwen3.5 9B", "qwen3.5-9b", "local"), CompareOperator.EQ, "Qwen3.5 9B (`qwen3.5-9b`), run on this computer");
    var paired = Feedback.Investigator.ran_on ("Qwen4", "shed:qwen4", "paired:Sam's PC");
    assert_cmpstr (paired, CompareOperator.EQ, "Qwen4 (`qwen4`), run on a paired computer");
    var claude = Feedback.AgentEvents.claude ("{\"type\":\"assistant\",\"message\":{\"model\":\"claude-x\",\"content\":[]}}");
    assert_cmpstr (claude.model, CompareOperator.EQ, "claude-x");
}

public int main (string[] args) {
    Test.add_func ("/report/who", test_who_investigated);
    Test.add_func ("/crash/known", test_what_is_known);
    Test.add_func ("/crash/record", test_crash_record);
    Test.init (ref args);
    var source = new TestSuite ("source");
    source.add (new TestCase ("cite", scratch_up, test_source, scratch_down));
    TestSuite.get_root ().add_suite ((owned) source);
    Test.add_func ("/logs/lines", test_log_lines);
    Test.add_func ("/models/choice", test_model_choice);
    Test.add_func ("/agents/claude", test_claude_events);
    Test.add_func ("/agents/codex", test_codex_events);
    return Test.run ();
}
