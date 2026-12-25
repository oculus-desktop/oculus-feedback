/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

// Filing and signing in, against a stand-in for the GitHub CLI: nothing leaves this computer

using Feedback;

private string scratch;

private string written (string name) {
    var path = Path.build_filename (scratch, name);
    if (!FileUtils.test (path, FileTest.EXISTS)) {
        return "";
    }

    try {
        string text;
        FileUtils.get_contents (path, out text);
        return text;
    } catch (FileError e) {
        error ("%s", e.message);
    }
}

private void fake_gh (string script) {
    var path = Path.build_filename (scratch, "gh");
    try {
        FileUtils.set_contents (path, "#!/bin/sh\necho \"$*\" >> '%s/calls'\n%s\n".printf (scratch, script));
    } catch (FileError e) {
        error ("%s", e.message);
    }

    FileUtils.chmod (path, 0700);
    FileUtils.unlink (Path.build_filename (scratch, "calls"));
}

private string? create_issue (out string url) {
    var loop = new MainLoop ();
    string? failure = null;
    string filed = "";
    GitHub.create_issue.begin ("Title", "The body", (object, res) => {
        try {
            filed = GitHub.create_issue.end (res);
        } catch (Error e) {
            failure = e.message;
        }

        loop.quit ();
    });
    loop.run ();
    url = filed;
    return failure;
}

private void test_files_with_a_label () {
    fake_gh ("cat > '%s/body'; echo https://github.com/o/r/issues/1".printf (scratch));
    string url;
    assert_null (create_issue (out url));
    assert_cmpstr (url, CompareOperator.EQ, "https://github.com/o/r/issues/1");
    assert_cmpstr (written ("body"), CompareOperator.EQ, "The body");
    assert_cmpstr (written ("calls"), CompareOperator.EQ, "issue create --repo %s --title Title --body-file - --label bug\n".printf (Routing.CENTRAL_REPO));
}

// Only people with access to the repository may set labels
private void test_retries_without_the_label () {
    fake_gh ("""cat >/dev/null
case "$*" in *--label*) echo "could not add label: not permitted" >&2; exit 1;; esac
echo https://github.com/o/r/issues/2""");
    string url;
    assert_null (create_issue (out url));
    assert_cmpstr (url, CompareOperator.EQ, "https://github.com/o/r/issues/2");
    assert_cmpint (written ("calls").split ("\n").length, CompareOperator.EQ, 3);
}

// Any other failure is not retried: it could file the report twice
private void test_reports_what_gh_said () {
    fake_gh ("cat >/dev/null; echo ' HTTP 502 ' >&2; exit 1");
    string url;
    assert_cmpstr (create_issue (out url), CompareOperator.EQ, "HTTP 502");
    assert_cmpint (written ("calls").split ("\n").length, CompareOperator.EQ, 2);
}

private void test_signed_in () {
    foreach (var expected in new bool[] { true, false }) {
        fake_gh (expected ? "exit 0" : "exit 1");
        var loop = new MainLoop ();
        var signed_in = !expected;
        GitHub.signed_in.begin ((object, res) => {
            signed_in = GitHub.signed_in.end (res);
            loop.quit ();
        });
        loop.run ();
        assert_true (signed_in == expected);
    }
}

private void test_sign_in_shows_the_code () {
    fake_gh ("echo '! First copy your one-time code: AB12-CD34'; echo done; exit 0");
    var loop = new MainLoop ();
    string shown = "";
    var accepted = false;
    GitHub.sign_in.begin ((code) => { shown = code; }, new Cancellable (), (object, res) => {
        try {
            accepted = GitHub.sign_in.end (res);
        } catch (Error e) {
            error ("%s", e.message);
        }

        loop.quit ();
    });
    loop.run ();
    assert_true (accepted);
    assert_cmpstr (shown, CompareOperator.EQ, "AB12-CD34");
    assert_cmpstr (GitHub.code_in ("no code here"), CompareOperator.EQ, "");
}

private void test_missing_command () {
    var loop = new MainLoop ();
    Run.command.begin ({ Path.build_filename (scratch, "not-there") }, null, null, (object, res) => {
        var result = Run.command.end (res);
        assert_false (result.ok);
        assert_cmpstr (result.errors, CompareOperator.NE, "");
        loop.quit ();
    });
    loop.run ();
}

/* A GLib fixture: each test has a folder of its own for the stand-in and what it writes down */
private void scratch_up () {
    try {
        scratch = DirUtils.make_tmp ("github-test-XXXXXX");
    } catch (FileError e) {
        error ("%s", e.message);
    }

    // Only the stand-in and the shell's own tools
    Environment.set_variable ("PATH", scratch + ":/usr/bin:/bin", true);
}

private void scratch_down () {
    foreach (unowned var name in new string[] { "gh", "calls", "body" }) {
        FileUtils.unlink (Path.build_filename (scratch, name));
    }
    DirUtils.remove (scratch);
}

public static int main (string[] args) {
    Test.init (ref args);
    var suite = new TestSuite ("github");
    suite.add (new TestCase ("label", scratch_up, test_files_with_a_label, scratch_down));
    suite.add (new TestCase ("no-label", scratch_up, test_retries_without_the_label, scratch_down));
    suite.add (new TestCase ("failure", scratch_up, test_reports_what_gh_said, scratch_down));
    suite.add (new TestCase ("signed-in", scratch_up, test_signed_in, scratch_down));
    suite.add (new TestCase ("sign-in", scratch_up, test_sign_in_shows_the_code, scratch_down));
    suite.add (new TestCase ("missing", scratch_up, test_missing_command, scratch_down));
    TestSuite.get_root ().add_suite ((owned) suite);
    return Test.run ();
}
