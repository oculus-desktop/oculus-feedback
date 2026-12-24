/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/** The person's GitHub CLI: reports are filed as them */
namespace Feedback.GitHub {
    public const string DEVICE_URL = "https://github.com/login/device";

    public async bool signed_in () {
        return (yield Run.command ({ "gh", "auth", "status", "--active", "--hostname", "github.com" })).ok;
    }

    /** The one-time code in what `gh auth login` prints, "" when the line has none */
    public string code_in (string line) {
        try {
            MatchInfo match;
            if (new Regex ("one-time code:?\\s*([A-Z0-9]{4}-[A-Z0-9]{4})").match (line, 0, out match)) {
                return match.fetch (1);
            }
        } catch (RegexError e) {
            error (e.message);
        }

        return "";
    }

    /**
     * Signs in through the browser. `show_code` gets the code to type at DEVICE_URL; the call returns once GitHub
     * has accepted it. Cancelling stops gh.
     */
    public async bool sign_in (owned CodeFunc show_code, Cancellable cancel) throws Error {
        var launcher = new SubprocessLauncher (SubprocessFlags.STDERR_MERGE | SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDIN_PIPE);
        // We open the page ourselves, once the person has seen the code
        launcher.setenv ("GH_BROWSER", "true", true);
        launcher.setenv ("BROWSER", "true", true);
        var process = launcher.spawnv ({ "gh", "auth", "login", "--hostname", "github.com", "--web",
                                         "--git-protocol", "https", "--skip-ssh-key" });
        var output = new DataInputStream (process.get_stdout_pipe ());
        try {
            string? line;
            while ((line = yield output.read_line_utf8_async (Priority.DEFAULT, cancel)) != null) {
                var code = code_in (line);
                if (code != "") {
                    show_code (code);
                }
            }

            yield process.wait_async (cancel);
        } catch (Error e) {
            process.force_exit ();
            throw e;
        }

        return process.get_successful ();
    }

    public delegate void CodeFunc (string code);

    /** Files the issue and returns its address */
    public async string create_issue (string title, string body) throws Error {
        var argv = new string[] {
            "gh", "issue", "create", "--repo", Routing.CENTRAL_REPO, "--title", title, "--body-file", "-"
        };
        // Only people with access to the repository may set labels; for everyone else gh refuses the whole issue
        var labelled = argv;
        labelled += "--label";
        labelled += "bug";

        var result = yield Run.command (labelled, body);
        if (!result.ok && result.errors.contains ("label")) {
            result = yield Run.command (argv, body);
        }

        if (!result.ok) {
            throw new IOError.FAILED (result.errors.strip ());
        }

        return result.output.strip ();
    }
}
