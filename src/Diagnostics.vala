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

    // The words that name the component in a log line: the app id and the last part of it
    public string[] words_for (string component_id) {
        var dot = component_id.last_index_of_char ('.');
        var last = component_id.substring (dot + 1);
        return last.length >= 3 && last != component_id ? new string[] { component_id, last } : new string[] { component_id };
    }

    public bool mentions (string line, string[] words) {
        var lower = line.down ();
        foreach (unowned var word in words) {
            if (lower.contains (word.down ())) {
                return true;
            }
        }

        return false;
    }

    /** Recent journal lines that name the component, else this boot's warnings */
    public async string logs (string component_id, int max) {
        var words = words_for (component_id);
        var journal = yield Run.command ({ "journalctl", "-b", "--no-pager", "-o", "short", "-n", "20000" });
        var found = new StringBuilder ();
        foreach (unowned var line in journal.output.split ("\n")) {
            if (mentions (line, words)) {
                found.append (line).append_c ('\n');
            }
        }

        if (found.len == 0) {
            var warnings = yield Run.command ({ "journalctl", "-b", "--no-pager", "-p", "warning", "-n", "80" });
            return tail (warnings.output.strip (), max);
        }

        return tail (found.str.strip (), max);
    }

    /** The newest recorded crash whose program names the component, "" when there is none */
    public async string last_crash (string component_id, int max) {
        var list = yield Run.command ({ "coredumpctl", "list", "--no-pager", "--no-legend", "--since=-7days" });
        var words = words_for (component_id);
        string pid = "";
        foreach (unowned var line in list.output.split ("\n")) {
            if (mentions (line, words)) {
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
