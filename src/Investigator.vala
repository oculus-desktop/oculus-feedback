/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/** A question an investigating AI asks the person */
public class Feedback.Question : Object {
    public string text { get; set; default = ""; }
    public string[] options;

    private string? answer_text = null;
    private SourceFunc? waiting = null;

    public void answer (string text) {
        if (answer_text != null) {
            return;
        }

        answer_text = text;
        if (waiting != null) {
            var callback = (owned) waiting;
            waiting = null;
            Idle.add ((owned) callback);
        }
    }

    /** The person's answer; "" when the investigation is stopped first */
    public async string wait (Cancellable cancel) {
        if (answer_text == null) {
            ulong stop = cancel.connect (() => answer (""));
            if (answer_text == null) {
                waiting = wait.callback;
                yield;
            }
            cancel.disconnect (stop);
        }

        return answer_text;
    }
}

/** What an investigation starts from */
public class Feedback.Brief : Object {
    public string component_id { get; set; default = ""; }
    public string component_name { get; set; default = ""; }
    public string what_happened { get; set; default = ""; }
    public string expected { get; set; default = ""; }
    // What Feedback knows without asking a model: how the component is installed, and the template's area for it
    public string installed_as { get; set; default = ""; }
    public string area { get; set; default = ""; }

    public string description () {
        var text = "Component: %s (%s)".printf (component_name, component_id);
        if (installed_as != "") {
            text += "\nInstalled as: " + installed_as;
        }
        if (area != "" && area != "Other") {
            text += "\nArea: %s (keep this unless the cause is clearly somewhere else)".printf (area);
        }
        text += "\nThe person reports: " + what_happened;
        if (expected.strip () != "") {
            text += "\nThey expected: " + expected;
        }

        return text;
    }
}

/** An engine that looks into a fault and writes it up */
public abstract class Feedback.Investigator : Object {
    public const string INSTRUCTIONS = """You investigate a bug report on Oculus Desktop, a Fedora-based image with the Pantheon desktop, for the person who is reporting it.
Find out what went wrong and why: read the logs, the crash backtraces and the system state. Do not change anything.
Ask the person when something only they know matters (what they did, when it happens, whether it happens again). Ask one short question at a time, and not more than you need.
Write for the maintainers, in English: what happened, the steps to reproduce it, the likely cause and the evidence for it, and only the log lines and stack frames that matter. Say plainly what you could not find out; never invent a log line or a cause.
Leave out names, addresses, file contents and anything else personal. The report is public.
"area" is one of: Boot / bootc / upgrades; Pantheon desktop; Epiphany / media / PWAs; Storage (stratis / composefs); Gaming (ntsync / Wine); Accounts (systemd-homed / oo7); Installer / images; Other.""";

    public const string REPLY_FORMAT = """End your turn with one JSON object and nothing after it, with these members, all strings except "options" (a list of strings): "type", "question", "options", "title", "what_happened", "steps", "cause", "evidence", "logs", "area".
To ask the person something, set "type" to "question" and fill "question" (and "options" when the answers are few). To finish, set "type" to "report". Leave unused members empty.""";

    /** What it is called in the report and on screen */
    public string label { get; construct; }

    /** A step it is taking */
    public signal void progress (string line);
    /** It waits for `question.answer ()` */
    public signal void asked (Question question);

    /** The report. Throws when the engine fails or is stopped. */
    public abstract async Reply investigate (Brief brief, Cancellable cancel) throws Error;

    protected async string ask_person (string text, string[] options, Cancellable cancel) throws Error {
        var question = new Question () { text = text };
        question.options = options;
        asked (question);
        var answer = yield question.wait (cancel);
        cancel.set_error_if_cancelled ();
        return answer;
    }
}
