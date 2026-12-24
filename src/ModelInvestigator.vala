/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * Investigates with a model of a model service: this computer's, a paired computer's or a cloud provider through it.
 * The tools run here, whatever computer the model runs on, and everything they give the model is scrubbed first.
 */
public class Feedback.ModelInvestigator : Investigator {
    // Room is short: a local model may have 16k tokens for everything
    private const int OUTPUT_MAX = 4000;
    private const int CRASH_MAX = 8000;
    // A small model asks what it was already told, so the person is not asked more than this
    private const int QUESTIONS_MAX = 3;

    public Marble.ModelsClient client { get; construct; }
    public Marble.ChatModel model { get; construct; }
    public Scrubber scrubber { get; construct; }

    private Brief brief;
    private Cancellable cancel;
    private int questions;

    public ModelInvestigator (Marble.ModelsClient client, Marble.ChatModel model, Scrubber scrubber, string label) {
        Object (client: client, model: model, scrubber: scrubber, label: ran_on (model.name, model.id, model.origin));
    }

    private class Ask : Marble.Tool {
        public unowned ModelInvestigator owner;

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            var options = new string[0];
            if (args.has_member ("options") && args.get_member ("options").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var element in args.get_array_member ("options").get_elements ()) {
                    options += element.get_value_type () == typeof (string) ? element.get_string () : "";
                }
            }

            var question = args.get_string_member_with_default ("question", "");
            return new Marble.ToolResult (yield owner.ask_limited (question, options));
        }

        public override string describe (Json.Object args) {
            return _("Asking you a question");
        }
    }

    // A read-only command or file, scrubbed
    private class Read : Marble.Tool {
        public delegate string Title (Json.Object args);

        public unowned ModelInvestigator owner;
        public string kind;
        private Title title;

        public Read (ModelInvestigator owner, string kind, string name, string description, string schema, owned Title title) {
            Object (name: name, description: description, schema: schema, tier: Marble.ToolTier.READ,
                    permissions: new string[] { "diagnostics.read" }, taint_source: "this computer's logs");
            this.owner = owner;
            this.kind = kind;
            this.title = (owned) title;
        }

        public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
            var text = yield owner.read (kind, args);
            return new Marble.ToolResult (text.strip () == "" ? "Nothing was found." : owner.scrubber.scrub (text));
        }

        public override string describe (Json.Object args) {
            return title (args);
        }
    }

    private async string ask_limited (string text, string[] options) throws Error {
        if (questions >= QUESTIONS_MAX) {
            return "You have asked enough. Ask nothing more and write the report from what you have.";
        }

        questions++;
        return scrubber.scrub (yield ask_person (text, options, cancel));
    }

    private async string read (string kind, Json.Object args) {
        switch (kind) {
            case "system":
                var info = yield SystemInfo.collect ();
                return info.status + "\n" + info.hardware;
            case "app":
                var id = args.get_string_member_with_default ("id", brief.component_id);
                if (!Regex.match_simple ("^[A-Za-z0-9._-]+$", id) || id.has_prefix ("-")) {
                    return "That is not an app id.";
                }
                var flatpak = yield Run.command ({ "flatpak", "info", "--show-permissions", id });
                var details = yield Run.command ({ "flatpak", "info", id });
                if (details.ok) {
                    return Diagnostics.tail (details.output + "\nPermissions:\n" + flatpak.output, OUTPUT_MAX);
                }
                var rpm = yield Run.command ({ "rpm", "-q", "--qf", "%{NAME}-%{VERSION}-%{RELEASE}\n", "oculus-" + id.substring (id.last_index_of_char ('.') + 1) });
                return rpm.output;
            case "journal":
                var argv = new string[] { "journalctl", "--no-pager", "-n", "400" };
                argv += args.get_boolean_member_with_default ("previous_boot", false) ? "--boot=-1" : "--boot=0";
                if (args.get_boolean_member_with_default ("warnings_only", false)) {
                    argv += "--priority=warning";
                }
                var unit = args.get_string_member_with_default ("unit", "");
                if (unit != "") {
                    argv += "--user-unit=" + unit;
                }
                var journal = yield Run.command (argv);
                var word = args.get_string_member_with_default ("contains", "").down ();
                if (word == "") {
                    return Diagnostics.tail (Diagnostics.clip_lines (journal.output), OUTPUT_MAX);
                }
                // The whole boot, searched here
                argv[3] = "20000";
                journal = yield Run.command (argv);
                var found = new StringBuilder ();
                foreach (unowned var line in journal.output.split ("\n")) {
                    if (line.down ().contains (word)) {
                        found.append (Diagnostics.clip_line (line)).append_c ('\n');
                    }
                }
                return Diagnostics.tail (found.str, OUTPUT_MAX);
            case "crashes":
                var list = yield Run.command ({ "coredumpctl", "list", "--no-pager", "--since=-7days" });
                return Diagnostics.tail (list.output, OUTPUT_MAX);
            case "backtrace":
                var pid = args.has_member ("pid") && args.get_member ("pid").get_value_type () == typeof (int64)
                    ? args.get_int_member ("pid").to_string () : args.get_string_member_with_default ("pid", "");
                if (!Regex.match_simple ("^[0-9]+$", pid)) {
                    return "pid must be the number from list_crashes.";
                }
                return yield CrashRecord.collect (pid, CRASH_MAX);
            case "search_code":
                return yield brief.source.search (args.get_string_member_with_default ("text", ""));
            case "read_code":
                var line = args.has_member ("line") && args.get_member ("line").get_value_type () == typeof (int64)
                    ? (int) args.get_int_member ("line") : int.parse (args.get_string_member_with_default ("line", "1"));
                return brief.source.read (args.get_string_member_with_default ("path", ""), line - 5, 40);
            default:
                return "";
        }
    }

    private Marble.ToolRegistry tools () throws Error {
        var registry = new Marble.ToolRegistry ();
        registry.add (new Read (this, "system", "system_info", "The OS image and hardware of this computer.",
            """{"type":"object","properties":{}}""", (args) => _("Looking at this computer")));
        registry.add (new Read (this, "app", "app_info", "Version and permissions of an installed app.",
            """{"type":"object","properties":{"id":{"type":"string","description":"App id; the reported one when left out"}}}""",
            (args) => _("Looking at the app")));
        registry.add (new Read (this, "journal", "read_journal", "The end of the system log.",
            """{"type":"object","properties":{"contains":{"type":"string","description":"Only lines holding this text"},"unit":{"type":"string","description":"A user service"},"warnings_only":{"type":"boolean"},"previous_boot":{"type":"boolean"}}}""",
            (args) => {
                var word = args.get_string_member_with_default ("contains", "");
                return word == "" ? _("Reading the log") : _("Reading the log for %s").printf (word);
            }));
        registry.add (new Read (this, "crashes", "list_crashes", "Programs that crashed in the last week, with their pid.",
            """{"type":"object","properties":{}}""", (args) => _("Looking for crashes")));
        registry.add (new Read (this, "backtrace", "crash_backtrace", "All that was recorded about one crash: error messages, stacks, library versions and settings.",
            """{"type":"object","properties":{"pid":{"type":"string"}},"required":["pid"]}""",
            (args) => _("Reading a crash")));
        if (brief.source != null) {
            registry.add (new Read (this, "search_code", "search_code", "Lines of the component's source holding a text, with file and line.",
                """{"type":"object","properties":{"text":{"type":"string"}},"required":["text"]}""",
                (args) => _("Searching the source for %s").printf (args.get_string_member_with_default ("text", ""))));
            registry.add (new Read (this, "read_code", "read_code", "Numbered lines of a file of the component's source, around a line.",
                """{"type":"object","properties":{"path":{"type":"string"},"line":{"type":"integer"}},"required":["path"]}""",
                (args) => _("Reading %s").printf (args.get_string_member_with_default ("path", ""))));
        }
        var ask = (Ask) Object.new (typeof (Ask), name: "ask_user",
            description: "Ask the person reporting the fault one question and wait for the answer. Ask only what you cannot find out yourself and they have not already said; three questions at most.",
            schema: """{"type":"object","properties":{"question":{"type":"string"},"options":{"type":"array","items":{"type":"string"}}},"required":["question"]}""",
            tier: Marble.ToolTier.READ, permissions: new string[] { "answers.read" });
        ask.owner = this;
        registry.add (ask);
        return registry;
    }

    public override async Reply investigate (Brief brief, Cancellable cancel) throws Error {
        this.brief = brief;
        this.cancel = cancel;
        questions = 0;

        progress (_("Collecting logs"));
        var lines = yield Diagnostics.logs (brief.component_id, OUTPUT_MAX);
        var crash = yield Diagnostics.crash_of (brief.component_id, brief.crash_pid, CRASH_MAX);
        var bundle = "Recent log lines that name it:\n%s\n\nLast crash:\n%s".printf (
            lines != "" ? lines : "none", crash != "" ? crash : "none"
        );
        var notes = yield source_notes (brief, crash);
        if (notes != "") {
            bundle += "\n\n" + notes;
        }
        var question = scrubber.scrub (brief.description ());
        var visible = scrubber.scrub (bundle);

        var tools_work = Marble.ToolRunner.support_of (model) != Marble.ToolSupport.NONE;
        var registry = tools_work ? tools () : new Marble.ToolRegistry ();
        var runner = new Marble.ToolRunner (client, registry, "com.oculusdesktop.feedback") {
            max_rounds = 20,
            max_calls = 30,
            last_round_prompt = "This was your last step and you have no more tools. Reply with the JSON object now, "
                + "writing the report from what you have found.",
            visible_source = "this computer's logs"
        };
        runner.card.connect ((call) => progress (call.title));

        var system = INSTRUCTIONS + "\n\n" + REPLY_FORMAT;
        if (tools_work) {
            system += "\nUse the ask_user tool for questions rather than ending your turn with one.";
        }

        var history = "";
        for (int turn = 0; turn <= QUESTIONS_MAX + 1; turn++) {
            progress (_("Thinking"));
            // The person agreed on the consent sheet; the service wants it said with each request
            client.consent_given = !model.is_local;
            var answer = yield runner.run (model, system, question + history, visible, null, cancel);
            cancel.set_error_if_cancelled ();

            var reply = Reply.parse (answer);
            if (reply != null && !reply.is_question) {
                return reply;
            }

            if (reply != null && questions < QUESTIONS_MAX) {
                var said = yield ask_limited (reply.question, reply.options);
                history += "\n\nYou asked: %s\nThey answered: %s".printf (reply.question, said);
            } else if (reply != null || turn >= QUESTIONS_MAX) {
                history += "\n\nAsk nothing more. Reply with the report now.";
            } else {
                history += "\n\nYou did not end with the JSON object. What you said: %s\nReply with the JSON object now.".printf (
                    Diagnostics.tail (answer, 2000)
                );
            }
        }

        throw new IOError.FAILED (_("The model did not write a report."));
    }
}
