/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/** Logs and backtraces about one component */
namespace Feedback.Diagnostics {
    /** The end of `text`, at most `max` bytes, on a line boundary */
    public string tail (string text, int max) {
        if (text.length <= max) {
            return text;
        }

        var from = text.length - max;
        var newline = text.index_of_char ('\n', from);
        if (newline < 0) {
            while (from < text.length && (text[from] & 0xC0) == 0x80) {
                from++;
            }
        } else {
            from = newline + 1;
        }

        return "[earlier lines left out]\n" + text.substring (from);
    }

    // A container or a build can put thousands of characters on one line, its environment among them
    private const int LINE_MAX = 300;

    public string clip_line (string line) {
        if (line.length <= LINE_MAX) {
            return line;
        }

        var cut = LINE_MAX;
        while (cut > 0 && (line[cut] & 0xC0) == 0x80) {
            cut--;
        }

        return line.substring (0, cut) + " …";
    }

    private string short_name (string component_id) {
        var last = component_id.substring (component_id.last_index_of_char ('.') + 1);
        return last.down ();
    }

    /**
     * Whether a journal line is about the component: it holds the app id or the package name, or the program writing
     * it is named after the component. The last part of an id alone ("files", "code") is too common a word to search for.
     */
    public bool mentions (string line, string component_id) {
        var lower = line.down ();
        var name = short_name (component_id);
        if (lower.contains (component_id.down ()) || lower.contains ("oculus-" + name)) {
            return true;
        }

        // "Dec 24 08:26:15 host program[123]: message"
        var fields = lower.split (" ", 6);
        var colon = lower.index_of (": ");
        if (fields.length < 5 || colon < 0) {
            return false;
        }

        var program = lower.substring (0, colon);
        program = program.substring (program.last_index_of_char (' ') + 1);
        var bracket = program.index_of_char ('[');
        if (bracket >= 0) {
            program = program.substring (0, bracket);
        }

        return program == name || program.has_suffix ("." + name);
    }

    public string clip_lines (string text) {
        var kept = new StringBuilder ();
        foreach (unowned var line in text.strip ().split ("\n")) {
            kept.append (clip_line (line)).append_c ('\n');
        }

        return kept.str.strip ();
    }

    /**
     * Recent journal lines that name the component, "" when there are none. Other programs' lines are never a stand-in:
     * they say nothing about this fault and can hold anything.
     */
    public async string logs (string component_id, int max) {
        var journal = yield Run.command ({ "journalctl", "-b", "--no-pager", "-o", "short", "-n", "20000" });
        var found = new StringBuilder ();
        foreach (unowned var line in journal.output.split ("\n")) {
            if (mentions (line, component_id)) {
                found.append (clip_line (line)).append_c ('\n');
            }
        }

        return tail (found.str.strip (), max);
    }

    /** The newest recorded crash whose program names the component, "" when there is none */
    public async string last_crash (string component_id, int max) {
        var list = yield Run.command ({ "coredumpctl", "list", "--no-pager", "--no-legend", "--since=-7days" });
        string pid = "";
        foreach (unowned var line in list.output.split ("\n")) {
            // The path is the program that crashed
            var path = line.substring (int.max (line.index_of_char ('/'), 0)).down ();
            if (path.contains (component_id.down ()) || path.contains ("oculus-" + short_name (component_id))
                || path.contains ("/" + short_name (component_id) + " ")) {
                // "Thu 2026-12-24 08:26:15 EST 3361886  1000  1000 SIGABRT present  /path 10M"
                var fields = Regex.split_simple ("\\s+", line.strip ());
                if (fields.length > 4) {
                    pid = fields[4];
                }
            }
        }

        if (pid == "") {
            return "";
        }

        return yield backtrace (pid, max);
    }

    /** `coredumpctl info`, without the list of loaded libraries that would fill the room before the stack */
    public async string backtrace (string pid, int max) {
        var info = yield Run.command ({ "coredumpctl", "info", "--no-pager", pid });
        var kept = new StringBuilder ();
        foreach (unowned var line in info.output.split ("\n")) {
            var trimmed = line.strip ();
            if (!trimmed.has_prefix ("Module ") && !trimmed.has_prefix ("Machine ID:") && !trimmed.has_prefix ("Hostname:")) {
                kept.append (line).append_c ('\n');
            }
        }

        var text = kept.str.strip ();
        if (text.length <= max) {
            return text;
        }

        // The top of a stack says the most
        var cut = max;
        while (cut > 0 && (text[cut] & 0xC0) == 0x80) {
            cut--;
        }
        return text.substring (0, cut) + "\n[rest left out]";
    }
}
