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
    assert (Feedback.Diagnostics.mentions ("Dec 24 08:00:00 pc com.oculusdesktop.files[12]: broke", files));
    assert (Feedback.Diagnostics.mentions ("Dec 24 08:00:00 pc io.elementary.files[12]: broke", files));
    assert (Feedback.Diagnostics.mentions ("Dec 24 08:00:00 pc systemd[1]: app-flatpak-com.oculusdesktop.files-9.scope: Failed", files));
    assert (!Feedback.Diagnostics.mentions ("Dec 24 08:00:00 pc podman[12]: createFiles=abc, files=3", files));
    assert (Feedback.Diagnostics.clip_line (string.nfill (5000, 'a')).length < 400);
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/logs/lines", test_log_lines);
    Test.add_func ("/models/choice", test_model_choice);
    Test.add_func ("/agents/claude", test_claude_events);
    Test.add_func ("/agents/codex", test_codex_events);
    return Test.run ();
}
