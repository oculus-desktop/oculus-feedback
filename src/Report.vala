/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * The issue as it will be posted. The sections follow ISSUE_TEMPLATE/bug_report.yml of oculus-desktop/.github, so a
 * report from here reads like one from the web form. The text is not translated: the tracker is in English.
 */
public class Feedback.Report : Object {
    // The "Area" choices of the template
    public const string[] AREAS = {
        "Boot / bootc / upgrades", "Pantheon desktop", "Epiphany / media / PWAs", "Storage (stratis / composefs)",
        "Gaming (ntsync / Wine)", "Accounts (systemd-homed / oo7)", "Installer / images", "Other"
    };

    // GitHub refuses a longer body
    private const int MAX_BODY = 60000;

    public string component_id { get; set; default = ""; }
    public string component_name { get; set; default = ""; }
    public string component_version { get; set; default = ""; }
    // Set for somebody else's app, so that the report can be passed on
    public string upstream_tracker { get; set; default = ""; }
    public string status { get; set; default = ""; }
    public string image_digest { get; set; default = ""; }
    public string hardware { get; set; default = ""; }
    public string area { get; set; default = "Other"; }
    public string what_happened { get; set; default = ""; }
    public string expected { get; set; default = ""; }
    public string steps { get; set; default = ""; }
    public string cause { get; set; default = ""; }
    public string evidence { get; set; default = ""; }
    public string logs { get; set; default = ""; }
    // Which engine investigated, "" when none did
    public string investigator { get; set; default = ""; }
    public string title { get; set; default = ""; }

    public static string area_for (string component_id) {
        if (component_id.has_suffix (".web")) {
            return "Epiphany / media / PWAs";
        }

        if (component_id.has_suffix (".keyring")) {
            return "Accounts (systemd-homed / oo7)";
        }

        return component_id.has_prefix ("com.oculusdesktop.") ? "Pantheon desktop" : "Other";
    }

    public string full_title () {
        var summary = title.strip ();
        if (summary == "") {
            summary = what_happened.strip ();
            var newline = summary.index_of_char ('\n');
            if (newline >= 0) {
                summary = summary.substring (0, newline);
            }
            if (summary.char_count () > 72) {
                summary = summary.substring (0, summary.index_of_nth_char (72)) + "…";
            }
        }

        return summary.has_prefix ("[") ? summary : "[%s] %s".printf (component_name, summary);
    }

    public string body () {
        var head = new StringBuilder ();
        var component = "%s (`%s`)".printf (component_name, component_id);
        if (component_version != "") {
            component += " " + component_version;
        }
        if (upstream_tracker != "") {
            component += "\nUpstream tracker: " + upstream_tracker;
        }

        section (head, "Component", component);
        section (head, "`bootc status` output", fenced (status));
        section (head, "Image digest", image_digest);
        section (head, "Hardware information", fenced (hardware));
        section (head, "Area", area in AREAS ? area : "Other");

        var happened = what_happened.strip ();
        if (expected.strip () != "") {
            happened += "\n\n**Expected:** " + expected.strip ();
        }
        if (steps.strip () != "") {
            happened += "\n\n**Steps to reproduce:**\n" + steps.strip ();
        }
        section (head, "What happened?", happened);

        if (investigator != "") {
            var found = new StringBuilder ();
            if (cause.strip () != "") {
                found.append ("**Likely cause:** " + cause.strip () + "\n\n");
            }
            if (evidence.strip () != "") {
                found.append ("**Evidence:**\n" + evidence.strip () + "\n\n");
            }
            found.append ("*Investigated with %s and reviewed by the reporter. It may be wrong.*".printf (investigator));
            section (head, "Investigation", found.str);
        }

        if (logs.strip () == "") {
            return head.str;
        }

        // The logs go last and give way when the report is too long
        var room = MAX_BODY - head.len;
        var text = logs.strip ();
        if (text.length > room) {
            var from = text.length - (long) int64.max (room, 0);
            while (from < text.length && (text[from] & 0xC0) == 0x80) {
                from++;
            }
            text = "[earlier lines left out]\n" + text.substring (from);
        }

        section (head, "Relevant logs", fenced (text));
        return head.str;
    }

    private static string fenced (string text) {
        if (text.strip () == "") {
            return "";
        }

        // A fence longer than any in the text, so a log cannot break out of it
        var fence = "```";
        while (text.contains (fence)) {
            fence += "`";
        }

        return "%sshell\n%s\n%s".printf (fence, text.strip (), fence);
    }

    private static void section (StringBuilder out_text, string heading, string text) {
        if (text.strip () != "") {
            out_text.append_printf ("### %s\n\n%s\n\n", heading, text.strip ());
        }
    }
}
