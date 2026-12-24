/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * Everything systemd-coredump kept about one crash, the parts that say most first so that cutting it short loses least.
 *
 * The record also holds the whole environment, which can carry tokens, and the names of the files that were open, which
 * can be the person's own. Only the settings named here and the number of files are taken. The result is still scrubbed
 * before it leaves this computer.
 */
namespace Feedback.CrashRecord {
    public const string COREDUMP_MESSAGE_ID = "fc2e22bc6ee647b6b90729ab34a250b1";

    // Environment that changes how a program behaves
    private const string[] SETTINGS = {
        "G_DEBUG", "G_MESSAGES_DEBUG", "GSETTINGS_BACKEND", "GSETTINGS_SCHEMA_DIR", "XDG_DATA_DIRS", "XDG_SESSION_TYPE",
        "XDG_CURRENT_DESKTOP", "GDK_BACKEND", "GSK_RENDERER", "GDK_DEBUG", "GTK_THEME", "GTK_DEBUG", "LANG", "LC_ALL",
        "LD_LIBRARY_PATH", "LD_PRELOAD", "FLATPAK_ID", "__GLX_VENDOR_LIBRARY_NAME", "__NV_PRIME_RENDER_OFFLOAD"
    };

    // What a message looks like that a program printed as it gave up
    private const string[] FATAL = {
        "-ERROR **:", "-CRITICAL **:", "):ERROR **:", "assertion failed", "Assertion `", "Assertion '", "panicked at",
        "terminate called", "what():  ", "double free or corruption", "free(): invalid", "malloc(): ",
        "stack smashing detected", "Bail out! "
    };

    private const int MESSAGES_MAX = 8;
    private const int OTHER_THREADS_MAX = 12;
    private const int OTHER_FRAMES_MAX = 6;
    private const int64 CORE_MAX = 500 * 1024 * 1024;
    // A browser's core can be many gigabytes; its message is not worth reading all of them
    private const int64 SCAN_MAX = 1024 * 1024 * 1024;

    /** The journal's entry for the newest core dump of process `pid`, null when there is none */
    public async Json.Object? entry_of (string pid) {
        var found = yield Run.command ({
            "journalctl", "--no-pager", "--all", "-o", "json", "-n", "1",
            "MESSAGE_ID=" + COREDUMP_MESSAGE_ID, "COREDUMP_PID=" + pid
        });
        return parse (found.output);
    }

    /** The record of the newest crash of process `pid`, at most `max` bytes, "" when there is none */
    public async string collect (string pid, int max) {
        var entry = yield entry_of (pid);
        if (entry == null) {
            // Without the journal entry, what coredumpctl prints
            var info = yield Run.command ({ "coredumpctl", "info", "--no-pager", pid });
            return cut (without_identifiers (info.output), max);
        }

        var exe = field (entry, "COREDUMP_EXE");
        var messages = yield fatal_messages (pid);

        var last = yield Run.command ({ "journalctl", "--no-pager", "-o", "cat", "-n", "20", "_PID=" + pid });
        var symbolized = yield with_symbols (pid, entry);

        var owner = "";
        if (exe.has_prefix ("/usr/")) {
            var rpm = yield Run.command ({ "rpm", "-qf", "--qf", "%{NAME}-%{VERSION}-%{RELEASE}\n", exe });
            owner = rpm.ok ? rpm.output.strip () : "";
        }

        var list = yield Run.command ({ "coredumpctl", "list", "--no-pager", "--no-legend", "--since=-7days", exe });
        var times = list.ok ? list.output.strip ().split ("\n").length : 0;

        var flatpak_id = "";
        foreach (unowned var line in field (entry, "COREDUMP_ENVIRON").split ("\n")) {
            if (line.has_prefix ("FLATPAK_ID=")) {
                flatpak_id = line.substring (11);
            }
        }
        var origin = "Installed from: %s\n".printf (installed_from (exe, flatpak_id, owner));
        if (changed_since (exe, field (entry, "COREDUMP_TIMESTAMP"))) {
            origin += "The program's file has been replaced since this crash.\n";
        }
        return cut (origin + format (entry, messages, without_audit (last.output), symbolized, times), max);
    }

    public Json.Object? parse (string json) {
        if (json.strip () == "") {
            return null;
        }

        try {
            var parser = new Json.Parser ();
            parser.load_from_data (json.strip ());
            return parser.get_root ().get_object ();
        } catch (Error e) {
            debug ("%s", e.message);
            return null;
        }
    }

    // A field that is not text comes as an array of bytes, which is left out
    public string field (Json.Object entry, string name) {
        if (!entry.has_member (name)) {
            return "";
        }

        var node = entry.get_member (name);
        return node.get_node_type () == Json.NodeType.VALUE ? node.get_string () ?? "" : "";
    }

    private void section (StringBuilder out_text, string title, string body) {
        if (body.strip () != "") {
            out_text.append ("\n%s:\n%s\n".printf (title, body.strip ()));
        }
    }

    public string format (Json.Object entry, string[] messages, string last_lines, string symbolized, int times) {
        var text = new StringBuilder ();
        var time = field (entry, "COREDUMP_TIMESTAMP");
        var when = time == "" ? "" : new DateTime.from_unix_local (int64.parse (time) / 1000000).format ("%F %T %Z");
        text.append ("Signal: %s (%s)\nTime: %s\nProgram: %s\nCommand line: %s\n".printf (
            field (entry, "COREDUMP_SIGNAL_NAME"), field (entry, "COREDUMP_SIGNAL"), when,
            field (entry, "COREDUMP_EXE"), Diagnostics.clip_line (field (entry, "COREDUMP_CMDLINE"))
        ));
        var unit = field (entry, "COREDUMP_USER_UNIT");
        unit = unit != "" ? unit : field (entry, "COREDUMP_UNIT");
        text.append ("Unit: %s\nThread: %s\n".printf (unit, field (entry, "COREDUMP_THREAD_NAME")));
        if (times > 1) {
            text.append ("This program crashed %d times in the last week.\n".printf (times));
        }

        section (text, "Error messages still in its memory (not all need be why it stopped)", string.joinv ("\n", messages));
        section (text, "Its last log lines", last_lines);
        section (text, "Stack with debug symbols", symbolized);

        var message = field (entry, "MESSAGE");
        var start = message.index_of ("Stack trace of thread ");
        var threads = start < 0 ? new string[0] : message.substring (start).split ("Stack trace of thread ");
        var crashed = "";
        var others = new StringBuilder ();
        var shown = 0;
        var tid = field (entry, "COREDUMP_TID") + ":";
        // A sandboxed program numbers its threads its own way; the one that crashed is then the first of the core
        var numbered = start >= 0 && message.contains ("Stack trace of thread " + tid);
        foreach (unowned var thread in threads) {
            if (thread.strip () == "") {
                continue;
            }

            var lines = thread.strip ().split ("\n");
            if (numbered ? lines[0].strip () == tid : crashed == "") {
                crashed = string.joinv ("\n", lines[1:lines.length]);
            } else if (shown < OTHER_THREADS_MAX) {
                shown++;
                var frames = int.min (lines.length, OTHER_FRAMES_MAX + 1);
                others.append ("thread %s\n%s\n".printf (lines[0].strip ().replace (":", ""), string.joinv ("\n", lines[1:frames])));
            }
        }
        section (text, "Stack of the thread that crashed", crashed);
        section (text, "Libraries in that stack", packages (field (entry, "COREDUMP_PACKAGE_JSON"), crashed));
        section (text, "Settings in its environment", settings (field (entry, "COREDUMP_ENVIRON")));
        section (text, "Libraries loaded from outside the system", outside (field (entry, "COREDUMP_PROC_MAPS")));
        section (text, "Process", state (entry));
        section (text, "Top of the other threads", others.str);

        return text.str.strip ();
    }

    /** "library: package version" for the libraries named in `stack` */
    public string packages (string json, string stack) {
        var all = parse (json);
        if (all == null) {
            return "";
        }

        var result = new StringBuilder ();
        foreach (unowned var name in all.get_members ()) {
            var node = all.get_member (name);
            if (node.get_node_type () != Json.NodeType.OBJECT || !stack.contains ("(" + name + " + ") && !stack.contains ("/" + name + " + ")) {
                continue;
            }

            var package = node.get_object ();
            result.append ("%s: %s %s\n".printf (name, package.get_string_member_with_default ("name", "?"),
                package.get_string_member_with_default ("version", "")));
        }

        return result.str;
    }

    public string settings (string environment) {
        var result = new StringBuilder ();
        foreach (unowned var line in environment.split ("\n")) {
            var equals = line.index_of_char ('=');
            if (equals > 0 && line.substring (0, equals) in SETTINGS) {
                result.append (Diagnostics.clip_line (line)).append_c ('\n');
            }
        }

        return result.str;
    }

    /** Shared libraries mapped from somewhere other than the system or the sandbox: local builds and add-ons */
    public string outside (string maps) {
        var seen = new GenericSet<string> (str_hash, str_equal);
        var result = new StringBuilder ();
        foreach (unowned var line in maps.split ("\n")) {
            var slash = line.index_of_char ('/');
            if (slash < 0) {
                continue;
            }

            var path = line.substring (slash);
            if (!Regex.match_simple ("\\.so(\\.[0-9.]+)?$", path) || path.has_prefix ("/usr/") || path.has_prefix ("/app/")
                || path.has_prefix ("/var/lib/flatpak/runtime/") || (path in seen)) {
                continue;
            }

            seen.add (path);
            result.append (path).append_c ('\n');
        }

        return result.str;
    }

    private string state (Json.Object entry) {
        var result = new StringBuilder ();
        foreach (unowned var line in field (entry, "COREDUMP_PROC_STATUS").split ("\n")) {
            foreach (unowned var key in new string[] { "VmPeak:", "VmRSS:", "VmSwap:", "Threads:", "Seccomp:", "TracerPid:" }) {
                if (line.has_prefix (key)) {
                    result.append (line.replace ("\t", " ")).append_c ('\n');
                }
            }
        }

        // One block per file, each starting "number:path"
        var files = 0;
        foreach (unowned var line in field (entry, "COREDUMP_OPEN_FDS").split ("\n")) {
            if (line.length > 0 && line[0].isdigit () && line.contains (":/") || Regex.match_simple ("^[0-9]+:", line)) {
                files++;
            }
        }

        var limit = "";
        foreach (unowned var line in field (entry, "COREDUMP_PROC_LIMITS").split ("\n")) {
            if (line.has_prefix ("Max open files")) {
                var parts = Regex.split_simple ("\\s+", line);
                limit = parts.length > 3 ? parts[3] : "";
            }
        }

        if (files > 0) {
            result.append ("Open files: %d%s\n".printf (files, limit != "" ? " of " + limit + " allowed" : ""));
        }

        return result.str;
    }

    private bool is_fatal (string run) {
        // A format string in a library's own data is not a message
        if (run.contains ("%")) {
            return false;
        }

        foreach (unowned var marker in FATAL) {
            var at = run.index_of (marker);
            // The marker alone is the search string itself, or a library's table of them
            if (at >= 0 && run.length > marker.length + 12) {
                return true;
            }
        }

        return false;
    }

    // The words of a GLib message, without the program's name in front, which may have been partly overwritten
    private string said (string message) {
        var marker = message.index_of (" **:");
        return marker < 0 ? message : message.substring (marker);
    }

    /** Adds `run` to `found`, unless it says no more than a message already there; a longer one replaces it */
    public void keep (GenericArray<string> found, string run) {
        var text = run;
        var marker = text.index_of (" **:");
        if (marker > 0) {
            // What comes before "(program:pid):" is whatever happened to lie next to it
            var open = text.substring (0, marker).last_index_of_char ('(');
            if (open >= 0) {
                text = text.substring (open);
            } else if (text.substring (0, marker).contains ("): ")) {
                text = text.substring (text.index_of ("): ") + 3);
            }
        }
        text = Diagnostics.clip_line (text.strip ());

        for (uint i = 0; i < found.length; i++) {
            if (said (found[i]).contains (said (text))) {
                // Of two copies, the one that names the program from its start
                if (text.has_prefix ("(") && !found[i].has_prefix ("(") && said (found[i]) == said (text)) {
                    found[i] = text;
                }
                return;
            }

            if (said (text).contains (said (found[i]))) {
                found[i] = text;
                return;
            }
        }

        if (found.length < MESSAGES_MAX) {
            found.add (text);
        }
    }

    /** Looks through the printable runs of `data`, carrying an unfinished one over in `run` */
    public void scan (uint8[] data, StringBuilder run, GenericArray<string> found) {
        foreach (var byte in data) {
            if (byte >= 0x20 && byte < 0x7f) {
                if (run.len < 1000) {
                    run.append_c ((char) byte);
                }
            } else if (run.len > 0) {
                if (run.len > 16 && is_fatal (run.str)) {
                    keep (found, run.str);
                }
                run.truncate (0);
            }
        }
    }

    // A program says why it gave up on stderr, which often reaches no log. The words are still in its memory.
    private async string[] fatal_messages (string pid) {
        var found = new GenericArray<string> ();
        try {
            var process = new Subprocess.newv ({ "coredumpctl", "dump", "--no-pager", pid },
                SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
            var stream = process.get_stdout_pipe ();
            var buffer = new uint8[1 << 20];
            var run = new StringBuilder ();
            int64 total = 0;
            while (total < SCAN_MAX) {
                var read = yield stream.read_async (buffer);
                if (read <= 0) {
                    break;
                }

                total += read;
                scan (buffer[0:read], run, found);
            }

            process.force_exit ();
        } catch (Error e) {
            debug ("%s", e.message);
        }

        var result = new string[0];
        foreach (unowned var message in found.data) {
            result += message;
        }

        return result;
    }

    private bool changed_since (string exe, string crashed_at) {
        try {
            var info = File.new_for_path (exe).query_info (FileAttribute.TIME_MODIFIED, FileQueryInfoFlags.NONE);
            var written = info.get_modification_date_time ();
            // Files of the OS image carry no time
            return crashed_at != "" && written != null && written.to_unix () > int64.parse (crashed_at) / 1000000;
        } catch (Error e) {
            return false;
        }
    }

    // eu-stack asks the debug symbol servers named in DEBUGINFOD_URLS for function names, files and line numbers
    private async string with_symbols (string pid, Json.Object entry) {
        var exe = field (entry, "COREDUMP_EXE");
        // A sandboxed app's files are not at these paths on the host
        if (exe.has_prefix ("/app/") || Environment.find_program_in_path ("eu-stack") == null) {
            return "";
        }

        // A very large core takes too long to unpack for the answer to be worth it
        var stored = File.new_for_path (field (entry, "COREDUMP_FILENAME"));
        try {
            if (stored.query_info (FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE).get_size () > CORE_MAX) {
                return "";
            }
        } catch (Error e) {
            return "";
        }

        // The core holds the program's memory: it is unpacked where only this person can read, and removed at once
        var cache = Path.build_filename (Environment.get_user_cache_dir (), "oculus-feedback");
        DirUtils.create_with_parents (cache, 0700);
        var folder = DirUtils.mkdtemp (Path.build_filename (cache, "core-XXXXXX"));
        if (folder == null) {
            return "";
        }

        var core = Path.build_filename (folder, "core");
        var frames = "";
        var dumped = yield Run.command ({ "coredumpctl", "dump", "--no-pager", "-o", core, pid });
        if (dumped.ok) {
            // Not told where the program is: its file may have been rebuilt or updated since, and would give wrong names.
            // eu-stack finds each file by the build id in the core.
            var result = yield Run.command ({ "timeout", "180", "eu-stack", "-s", "--core=" + core });
            frames = first_thread (result.output);
            // Without a single source line it says no more than the stack already recorded
            if (!frames.contains ("\n    ")) {
                frames = "";
            }
        }

        FileUtils.unlink (core);
        DirUtils.remove (folder);
        return frames;
    }

    /** The frames of the first thread eu-stack prints, which is the one that crashed */
    public string first_thread (string output) {
        var frames = new StringBuilder ();
        var threads = 0;
        foreach (unowned var line in output.split ("\n")) {
            if (line.has_prefix ("TID ")) {
                threads++;
            } else if (threads == 1 && (line.has_prefix ("#") || line.has_prefix ("    "))) {
                frames.append (Diagnostics.clip_line (line)).append_c ('\n');
            }
        }

        return frames.str;
    }

    /** How the program that crashed came to be on this computer; `owner` is the package that owns its file, if any */
    public string installed_from (string exe, string flatpak_id, string owner) {
        if (exe.has_prefix ("/app/") || flatpak_id != "") {
            return flatpak_id != "" ? "the Flatpak " + flatpak_id : "a Flatpak";
        }

        if (owner != "") {
            return "the OS package " + owner;
        }

        if (exe.has_prefix ("/usr/")) {
            return "a system folder, though no package owns the file";
        }

        return "no package or Flatpak: it is a program run from a folder, such as a local build";
    }

    // The kernel's note that the program died says nothing more than the record does
    private string without_audit (string lines) {
        var kept = new StringBuilder ();
        foreach (unowned var line in lines.split ("\n")) {
            if (!line.has_prefix ("ANOM_ABEND")) {
                kept.append (line).append_c ('\n');
            }
        }

        return Diagnostics.clip_lines (kept.str);
    }

    private string without_identifiers (string info) {
        var kept = new StringBuilder ();
        foreach (unowned var line in info.split ("\n")) {
            var trimmed = line.strip ();
            if (!trimmed.has_prefix ("Module ") && !trimmed.has_prefix ("Machine ID:") && !trimmed.has_prefix ("Hostname:")
                && !trimmed.has_prefix ("Boot ID:")) {
                kept.append (line).append_c ('\n');
            }
        }

        return kept.str.strip ();
    }

    private string cut (string text, int max) {
        if (text.length <= max) {
            return text;
        }

        var at = max;
        while (at > 0 && (text[at] & 0xC0) == 0x80) {
            at--;
        }

        return text.substring (0, at) + "\n[rest left out]";
    }
}
