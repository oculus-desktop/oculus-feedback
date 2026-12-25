/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * Takes personal data and secrets out of text before it reaches a model or the public tracker.
 */
public class Feedback.Scrubber : Object {
    public string user_name { get; construct; }
    public string real_name { get; construct; }
    public string host_name { get; construct; }
    public string home_dir { get; construct; }

    // What was replaced, and how often, for the review page
    private HashTable<string, int> counts = new HashTable<string, int> (str_hash, str_equal);

    public Scrubber (string user_name, string real_name, string host_name, string home_dir) {
        Object (user_name: user_name, real_name: real_name, host_name: host_name, home_dir: home_dir);
    }

    public static Scrubber for_this_session () {
        var real = Environment.get_real_name ();
        return new Scrubber (
            Environment.get_user_name (), real == "Unknown" ? "" : real, Environment.get_host_name (),
            Environment.get_home_dir ()
        );
    }

    /** "2 addresses, 1 token" */
    public string summary () {
        var kinds = new GenericArray<string> ();
        counts.foreach ((kind, count) => kinds.add (kind));
        kinds.sort (strcmp);

        var parts = new string[0];
        for (uint i = 0; i < kinds.length; i++) {
            parts += "%s: %d".printf (kinds[i], counts[kinds[i]]);
        }

        return string.joinv (", ", parts);
    }

    public string scrub (string text) {
        var result = text.validate () ? text : text.make_valid ();

        result = replace (result, "secrets", "-----BEGIN [A-Z ]*PRIVATE KEY-----.*?(-----END [A-Z ]*PRIVATE KEY-----|\\z)", "<private key>");
        result = replace (result, "secrets", "\\b(gh[pousr]_[A-Za-z0-9]{16,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{16,}|AIza[0-9A-Za-z_-]{30,}|xox[abprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|tskey-[A-Za-z0-9-]{10,})", "<token>");
        result = replace (result, "secrets", "\\beyJ[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}", "<token>");
        result = replace (result, "secrets", "(?i)\\b(bearer|basic)\\s+[A-Za-z0-9._~+/=-]{12,}", "\\1 <token>");
        result = replace (result, "secrets", "(?i)\\b([A-Za-z0-9_-]*(password|passwd|passphrase|secret|token|api[_-]?key|psk|cookie))(\"?\\s*[=:]\\s*\"?)(?!<)[^\\s\"',;&]+", "\\1\\3<secret>");
        result = replace (result, "addresses in links", "([a-z][a-z0-9+.-]*://)[^/\\s:@]+(:[^/\\s@]*)?@", "\\1<credentials>@");
        result = replace (result, "link queries", "([a-z][a-z0-9+.-]*://[^\\s?#\"'<>]*)\\?[^\\s\"'<>]+", "\\1?<query>");
        result = replace (result, "email addresses", "\\b[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)*\\.(?!(?:service|slice|scope|socket|timer|mount|target|path|device)\\b)[A-Za-z]{2,}\\b", "<email>");
        result = replace (result, "network names", "(?i)\\b(e?ssid)(\\s*[=:]\\s*|\\s+)(\"[^\"\\n]*\"|'[^'\\n]*'|[^\\s,;]+)", "\\1\\2<network>");
        result = replace (result, "network names", "(?i)\\b(connection|network)(\\s+)'[^'\\n]+'", "\\1\\2'<network>'");

        if (home_dir.length > 1) {
            // /home is a link to /var/home here, so either spelling names the same folder
            var spelled = home_dir.has_prefix ("/var/home/") ? home_dir.substring (4) : home_dir;
            var prefix = spelled.has_prefix ("/home/") ? "(?:/var)?" : "";
            result = replace (result, "home folder paths", prefix + Regex.escape_string (spelled) + "(?![\\w.-])", "~");
        }

        result = replace (result, "home folder paths", "(/var)?/home/(?!<)[^/\\s\"':]+", "/home/<user>");
        result = replace (result, "hardware addresses", "(?<![\\w:])([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}(?![\\w:])", "<mac>");
        result = replace (result, "IDs", "\\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\\b", "<id>");
        result = replace (result, "IDs", "(?i)\\b(machine[ _-]?id|boot[ _-]?id)(\\s*[=:]\\s*|\\s+)[0-9a-f]{32}\\b", "\\1\\2<id>");
        result = replace (result, "serial numbers", "(?i)\\b(serial(\\s*number)?)(\\s*[=:#]\\s*|\\s+is\\s+)(?!<)[A-Za-z0-9._-]{4,}", "\\1\\3<serial>");
        result = replace (result, "IP addresses", "(?<![\\w.])(?!127\\.0\\.0\\.|0\\.0\\.0\\.0)((25[0-5]|2[0-4]\\d|1?\\d?\\d)\\.){3}(25[0-5]|2[0-4]\\d|1?\\d?\\d)(?![\\w.])", "<ip>");
        // At least one digit, so that names such as "bad::add" stay
        result = replace (result, "IP addresses", "(?<![\\w:])(?=[A-Fa-f:]*\\d)(([0-9A-Fa-f]{1,4}:){4,7}[0-9A-Fa-f]{1,4}|([0-9A-Fa-f]{1,4}:){1,6}:([0-9A-Fa-f]{1,4}(:[0-9A-Fa-f]{1,4}){0,5})?)(?![\\w:])", "<ip>");

        result = replace_word (result, "computer name", host_name, "<computer>");
        result = replace_word (result, "your name", real_name, "<name>");
        // Before the parts of the real name, which the user name often matches
        result = replace_word (result, "user name", user_name, "<user>");
        foreach (unowned var part in real_name.split (" ")) {
            result = replace_word (result, "your name", part, "<name>");
        }

        return result;
    }

    private string replace_word (string text, string kind, string word, string replacement) {
        // Short words would hit ordinary text, and these are not personal. "oculus" is every PC's default name, and
        // replacing it would mangle package names and the system's own
        if (word.char_count () < 3 || word == "localhost" || word == "root" || word.down () == "oculus") {
            return text;
        }

        return replace (text, kind, "(?i)(?<![A-Za-z0-9])" + Regex.escape_string (word) + "(?![A-Za-z0-9])", replacement);
    }

    private string replace (string text, string kind, string pattern, string replacement) {
        try {
            var regex = new Regex (pattern, RegexCompileFlags.DOTALL);
            int found = 0;
            MatchInfo match;
            regex.match (text, 0, out match);
            while (match.matches ()) {
                found++;
                match.next ();
            }

            if (found == 0) {
                return text;
            }

            counts[kind] = counts[kind] + found;
            return regex.replace (text, -1, 0, replacement);
        } catch (RegexError e) {
            error ("Bad scrubbing rule %s: %s", pattern, e.message);
        }
    }
}
