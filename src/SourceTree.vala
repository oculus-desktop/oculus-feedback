/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * The source of a component Oculus builds, from its public repository, so that a report can name the code that failed.
 * What a model says about lines is not taken on trust: Feedback only repeats a file and line it can find there, and
 * quotes the line itself.
 */
public class Feedback.SourceTree : Object {
    private const string ORGANIZATION = "https://github.com/oculus-desktop/";
    private const int FOUND_MAX = 30;
    public const int SNIPPET_MAX = 30;

    public string repository { get; construct; }
    public string folder { get; construct; }
    public string commit { get; construct; }

    public SourceTree (string repository, string folder, string commit) {
        Object (repository: repository, folder: folder, commit: commit);
    }

    /** The repository a component is built from, "" when it is not one of ours by name */
    public static string repository_of (string component_id) {
        if (!component_id.has_prefix ("com.oculusdesktop.")) {
            return "";
        }

        var name = component_id.substring (component_id.last_index_of_char ('.') + 1).down ();
        return Regex.match_simple ("^[a-z0-9][a-z0-9-]*$", name) ? "oculus-" + name : "";
    }

    /** The release tag in an installed version such as "oculus-files-27.0-13.fc45", "" when there is none */
    public static string tag_of (string version) {
        MatchInfo match;
        try {
            return new Regex ("(\\d+\\.\\d+-\\d+)").match (version, 0, out match) ? match.fetch (1) : "";
        } catch (RegexError e) {
            return "";
        }
    }

    /** The source of the installed release, or the newest there is; null when it cannot be had */
    public static async SourceTree? fetch (string component_id, string version) {
        var repository = repository_of (component_id);
        if (repository == "") {
            return null;
        }

        var cache = Path.build_filename (Environment.get_user_cache_dir (), "oculus-feedback", "source");
        DirUtils.create_with_parents (cache, 0700);
        var folder = Path.build_filename (cache, repository);
        var tag = tag_of (version);

        if (!FileUtils.test (Path.build_filename (folder, ".git"), FileTest.IS_DIR)) {
            var cloned = yield git ({ "clone", "--quiet", "--depth", "1", ORGANIZATION + repository, folder });
            if (!cloned.ok) {
                return null;
            }
        }

        // The release that is installed when it has a tag, the newest code otherwise
        var fetched = tag != "" ? yield git ({ "-C", folder, "fetch", "--quiet", "--depth", "1", "origin", "refs/tags/" + tag }) : null;
        if (fetched == null || !fetched.ok) {
            fetched = yield git ({ "-C", folder, "fetch", "--quiet", "--depth", "1", "origin", "HEAD" });
        }
        if (fetched.ok) {
            yield git ({ "-C", folder, "reset", "--quiet", "--hard", "FETCH_HEAD" });
        }

        var head = yield git ({ "-C", folder, "rev-parse", "HEAD" });
        return head.ok ? new SourceTree (repository, folder, head.output.strip ()) : null;
    }

    private static async Run.Result git (string[] args) {
        // Never stop to ask for a password: a repository that wants one is not one to read
        string[] argv = { "timeout", "60", "env", "GIT_TERMINAL_PROMPT=0", "git" };
        foreach (unowned var arg in args) {
            argv += arg;
        }

        return yield Run.command (argv);
    }

    /** Lines of the source holding `text`, as "path:line:text" */
    public async string search (string text) {
        if (text.strip () == "") {
            return "";
        }

        var found = yield Run.command ({ "git", "-C", folder, "grep", "-n", "-I", "-F", "-e", text, "--", ".", ":(exclude)po" });
        var lines = found.output.strip ().split ("\n");
        var kept = new StringBuilder ();
        for (int i = 0; i < lines.length && i < FOUND_MAX; i++) {
            kept.append (Diagnostics.clip_line (lines[i])).append_c ('\n');
        }

        return kept.str.strip ();
    }

    // The lines of a file of the source; null for anything outside it
    private string[]? lines_of (string path) {
        if (path.has_prefix ("/") || path.has_prefix ("-") || ".." in path.split ("/") || path.has_prefix (".git/")) {
            return null;
        }

        var full = Path.build_filename (folder, path);
        // A link in a repository can point anywhere
        var real = Posix.realpath (full);
        var root = Posix.realpath (folder);
        if (real == null || root == null || !real.has_prefix (root + "/")) {
            return null;
        }

        try {
            string text;
            FileUtils.get_contents (real, out text);
            return text.split ("\n");
        } catch (FileError e) {
            return null;
        }
    }

    /** `count` numbered lines of `path` from `first` */
    public string read (string path, int first, int count = SNIPPET_MAX) {
        var lines = lines_of (path);
        if (lines == null) {
            return "";
        }

        var text = new StringBuilder ();
        for (int i = int.max (first, 1); i < int.max (first, 1) + count && i <= lines.length; i++) {
            text.append ("%d: %s\n".printf (i, Diagnostics.clip_line (lines[i - 1])));
        }

        return text.str;
    }

    private async string[] files () {
        var listed = yield Run.command ({ "git", "-C", folder, "ls-files", "*.vala" });
        return listed.output.strip ().split ("\n");
    }

    private static string snake (string name) {
        var text = new StringBuilder ();
        for (int i = 0; i < name.length; i++) {
            var c = name[i];
            if (c.isupper () && i > 0 && (name[i - 1].islower () || (i + 1 < name.length && name[i + 1].islower ()))) {
                text.append_c ('_');
            }
            text.append_c (c.tolower ());
        }

        return text.str;
    }

    /** A function of the program that is in a crash's stack, and where it starts */
    public class Frame : Object {
        public string symbol { get; set; }
        public string path { get; set; }
        public int line { get; set; }
    }

    /**
     * Where in the source the program's own frames of `stack` are. Vala names a C function after its class and method
     * (drift_main_window_construct), which is enough to find it without debug symbols.
     */
    public async GenericArray<Frame> locate (string stack, int most = 4) {
        var symbols = new GenericArray<string> ();
        foreach (unowned var line in stack.split ("\n")) {
            MatchInfo match;
            try {
                // "#12 0x00000000004215b6 drift_main_window_construct (com.example.Drift + 0x215b6)"
                if (new Regex ("^#\\d+\\s+0x[0-9a-f]+\\s+([A-Za-z_][A-Za-z0-9_]*)\\S*\\s+\\(([^ ]+) \\+ 0x").match (line, 0, out match)
                    && !match.fetch (2).contains (".so") && match.fetch (1) != "main" && match.fetch (1) != "_start") {
                    symbols.add (match.fetch (1));
                }
            } catch (RegexError e) {
                critical ("%s", e.message);
            }
        }

        var found = new GenericArray<Frame> ();
        if (symbols.length == 0) {
            return found;
        }

        var paths = yield files ();
        foreach (unowned var symbol in symbols.data) {
            var frame = find (symbol, paths);
            if (frame != null) {
                found.add (frame);
                if (found.length == most) {
                    break;
                }
            }
        }

        return found;
    }

    private Frame? find (string symbol, string[] paths) {
        string? best_path = null;
        var best_class = "";
        var best_method = "";
        var best_length = 0;

        foreach (unowned var path in paths) {
            var lines = lines_of (path);
            if (lines == null) {
                continue;
            }

            foreach (unowned var line in lines) {
                MatchInfo match;
                try {
                    if (!new Regex ("^\\s*(?:(?:public|private|internal|protected|abstract)\\s+)*(?:class|namespace)\\s+([A-Za-z0-9_.]+)").match (line, 0, out match)) {
                        continue;
                    }
                } catch (RegexError e) {
                    return null;
                }

                var name = match.fetch (1);
                name = name.substring (name.last_index_of_char ('.') + 1);
                var part = "_%s_".printf (snake (name));
                var at = ("_" + symbol).index_of (part);
                if (at >= 0 && part.length > best_length) {
                    best_path = path;
                    best_class = name;
                    best_method = ("_" + symbol).substring (at + part.length);
                    best_length = part.length;
                }
            }
        }

        if (best_path == null) {
            return null;
        }

        // What Vala adds to a method's name for its C functions
        foreach (unowned var suffix in new string[] { "_co", "_ready", "_finish" }) {
            if (best_method.has_suffix (suffix)) {
                best_method = best_method.substring (0, best_method.length - suffix.length);
            }
        }

        var constructor = best_method == "construct" || best_method == "new" || best_method == "constructor";
        var lines = lines_of (best_path);
        for (int i = 0; i < lines.length; i++) {
            var text = lines[i].strip ();
            if (constructor ? text.has_prefix ("public %s (".printf (best_class)) || text.has_prefix ("construct {")
                            : Regex.match_simple ("(^|\\s)%s \\(".printf (Regex.escape_string (best_method)), text)
                              && (text.has_suffix ("{") || text.has_suffix (",") || text.has_suffix ("("))) {
                return new Frame () { symbol = symbol, path = best_path, line = i + 1 };
            }
        }

        return null;
    }

    /** A link to a line at the commit that was read */
    private string link (string path, int line) {
        return "[`%s:%d`](%s%s/blob/%s/%s#L%d)".printf (path, line, ORGANIZATION, repository, commit, path, line);
    }

    /** The report's list of frames: what Feedback found itself */
    public string describe (GenericArray<Frame> frames) {
        var text = new StringBuilder ();
        var seen = new GenericSet<string> (str_hash, str_equal);
        foreach (unowned var frame in frames.data) {
            var place = "%s:%d".printf (frame.path, frame.line);
            if (place in seen) {
                continue;
            }
            seen.add (place);
            text.append ("- %s: `%s`\n".printf (link (frame.path, frame.line), frame.symbol));
        }

        return text.str;
    }

    /**
     * The lines a model names as suspect, each "path:line reason". Only files and lines that exist are kept, with the
     * line itself quoted, so that a made-up location never reaches the report.
     */
    public string cite (string suspects) {
        var text = new StringBuilder ();
        var seen = new GenericSet<string> (str_hash, str_equal);
        foreach (unowned var entry in suspects.split ("\n")) {
            MatchInfo match;
            try {
                if (!new Regex ("([A-Za-z0-9_][A-Za-z0-9_./-]*\\.[A-Za-z]+)(?::|#L|, line | line )(\\d+)(?:-\\d+)?(.*)$").match (entry, 0, out match)) {
                    continue;
                }
            } catch (RegexError e) {
                continue;
            }

            var path = match.fetch (1);
            var number = int.parse (match.fetch (2));
            var lines = lines_of (path);
            if (lines == null || number < 1 || number > lines.length || lines[number - 1].strip () == "") {
                continue;
            }

            if ("%s:%d".printf (path, number) in seen) {
                continue;
            }
            seen.add ("%s:%d".printf (path, number));

            var reason = match.fetch (3).strip ();
            while (reason.has_prefix (":") || reason.has_prefix ("-") || reason.has_prefix ("—") || reason.has_prefix ("`")) {
                reason = reason.substring (reason.index_of_nth_char (1)).strip ();
            }
            // A model often gives the line itself as its reason
            var quoted = lines[number - 1].strip ();
            if (reason.replace ("`", "").contains (quoted) || quoted.contains (reason)) {
                reason = "";
            }
            text.append ("- %s: `%s`%s\n".printf (link (path, number), Diagnostics.clip_line (lines[number - 1].strip ()).replace ("`", "'"),
                reason != "" ? " — " + reason : ""));
        }

        return text.str;
    }
}
