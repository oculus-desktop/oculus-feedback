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
    assert (create_issue (out url) == null);
    assert (url == "https://github.com/o/r/issues/1");
    assert (written ("body") == "The body");
    assert (written ("calls") == "issue create --repo %s --title Title --body-file - --label bug\n".printf (Routing.CENTRAL_REPO));
}

// Only people with access to the repository may set labels
private void test_retries_without_the_label () {
    fake_gh ("""cat >/dev/null
case "$*" in *--label*) echo "could not add label: not permitted" >&2; exit 1;; esac
echo https://github.com/o/r/issues/2""");
    string url;
    assert (create_issue (out url) == null);
    assert (url == "https://github.com/o/r/issues/2");
    assert (written ("calls").split ("\n").length == 3);
}

// Any other failure is not retried: it could file the report twice
private void test_reports_what_gh_said () {
    fake_gh ("cat >/dev/null; echo ' HTTP 502 ' >&2; exit 1");
    string url;
    assert (create_issue (out url) == "HTTP 502");
    assert (written ("calls").split ("\n").length == 2);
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
        assert (signed_in == expected);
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
    assert (accepted);
    assert (shown == "AB12-CD34");
    assert (GitHub.code_in ("no code here") == "");
}

private void test_missing_command () {
    var loop = new MainLoop ();
    Run.command.begin ({ Path.build_filename (scratch, "not-there") }, null, null, (object, res) => {
        var result = Run.command.end (res);
        assert (!result.ok && result.errors != "");
        loop.quit ();
    });
    loop.run ();
}

public static int main (string[] args) {
    Test.init (ref args);
    try {
        scratch = DirUtils.make_tmp ("github-test-XXXXXX");
    } catch (FileError e) {
        error ("%s", e.message);
    }

    // Only the stand-in and the shell's own tools
    Environment.set_variable ("PATH", scratch + ":/usr/bin:/bin", true);

    Test.add_func ("/github/label", test_files_with_a_label);
    Test.add_func ("/github/no-label", test_retries_without_the_label);
    Test.add_func ("/github/failure", test_reports_what_gh_said);
    Test.add_func ("/github/signed-in", test_signed_in);
    Test.add_func ("/github/sign-in", test_sign_in_shows_the_code);
    Test.add_func ("/run/missing", test_missing_command);
    return Test.run ();
}
