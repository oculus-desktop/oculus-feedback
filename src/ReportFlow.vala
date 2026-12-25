/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * From a chosen component to a filed issue: sign in to GitHub, describe, optionally let an AI investigate, review, post.
 * Nothing is posted without the person pressing Post on the review page.
 */
public class Feedback.ReportFlow : Gtk.Box {
    public Component component { get; construct; }

    /** Leave, back to the list of components */
    public signal void back ();
    public signal void close_requested ();

    private Gtk.Stack stack;
    private Scrubber scrubber = Scrubber.for_this_session ();
    private Cancellable cancel = new Cancellable ();

    // Describe
    private Gtk.TextView happened_view;
    private Gtk.TextView expected_view;
    private Gtk.CheckButton logs_check;
    private Gtk.Box ai_box;
    private Gtk.DropDown engine_drop;
    private Gtk.StringList engine_names = new Gtk.StringList (null);
    private Gtk.Label engine_detail;
    private Gtk.Box offer_box;
    private Gtk.Button investigate_button;
    private Gtk.Button write_button;
    private Gtk.Label describe_error;
    private Engines.Found found = new Engines.Found ();

    // Investigate
    private Gtk.Box steps_box;
    private Gtk.ScrolledWindow steps_scroll;
    private Gtk.Box question_box;
    private Gtk.Spinner spinner;

    // Review
    private Gtk.Entry title_entry;
    private Gtk.TextView body_view;
    private Gtk.Label redacted_label;
    private Gtk.Label post_error;
    private Gtk.Button post_button;

    // The process of the crash being reported, "" when the person picked the component themselves
    public string crash_pid { get; construct; }

    // A report a coding agent prepared, shown for review as soon as the person is signed in
    private Draft? draft;

    public ReportFlow (Component component, string crash_pid = "", Draft? draft = null) {
        Object (component: component, crash_pid: crash_pid, orientation: Gtk.Orientation.VERTICAL, spacing: 12);
        this.draft = draft;
        // start() has already run; with a draft it goes on to the review page from here
        if (draft != null) {
            review_draft.begin ();
        }
    }

    private async void review_draft () {
        if (!yield GitHub.signed_in ()) {
            return;
        }

        stack.visible_child_name = "loading";
        var report = yield new_report ();
        var reply = draft.reply;
        report.title = reply.title;
        report.what_happened = reply.what_happened;
        report.expected = draft.expected;
        report.steps = reply.steps;
        report.cause = reply.cause;
        report.evidence = reply.evidence;
        report.logs = reply.logs;
        report.investigator = draft.written_by;
        if (reply.area in Report.AREAS && reply.area != "Other") {
            report.area = reply.area;
        }

        // For the Back button
        happened_view.buffer.text = reply.what_happened;
        expected_view.buffer.text = draft.expected;
        review (report);
    }

    construct {
        stack = new Gtk.Stack () {
            vexpand = true,
            transition_type = SLIDE_LEFT_RIGHT
        };
        stack.add_named (loading (), "loading");
        stack.add_named (describe_page (), "describe");
        stack.add_named (investigate_page (), "investigate");
        stack.add_named (review_page (), "review");
        append (stack);

        start.begin ();
    }

    public override void dispose () {
        cancel.cancel ();
        base.dispose ();
    }

    private async void start () {
        if (!yield GitHub.signed_in ()) {
            stack.add_named (sign_in_page (), "sign-in");
            stack.visible_child_name = "sign-in";
            return;
        }

        // With a draft, review_draft chooses the page
        if (draft == null) {
            stack.visible_child_name = "describe";
        }
        if (crash_pid != "" && text_of (happened_view) == "") {
            // For them to add to: what they were doing is what only they know
            happened_view.buffer.text = _("%s closed unexpectedly.").printf (component.name) + "\n";
            logs_check.active = true;
        }
        happened_view.grab_focus ();
        yield load_engines ();
    }

    private static Gtk.Widget loading () {
        var spinner = new Gtk.Spinner () { halign = CENTER, valign = CENTER };
        spinner.start ();
        return spinner;
    }

    private static Gtk.Label wrapped (string text, string? css_class = null) {
        var label = new Gtk.Label (text) { wrap = true, xalign = 0, max_width_chars = 40 };
        if (css_class != null) {
            label.add_css_class (css_class);
        }

        return label;
    }

    private static Gtk.Button button (string label, bool suggested = false) {
        var button = new Gtk.Button.with_label (label);
        if (suggested) {
            button.add_css_class (Granite.CssClass.SUGGESTED);
        }

        return button;
    }

    private static Gtk.Box button_row (Gtk.Widget[] buttons) {
        var row = new Gtk.Box (HORIZONTAL, 6) { halign = END };
        foreach (var widget in buttons) {
            row.append (widget);
        }

        return row;
    }

    private static Gtk.Box page (Gtk.Widget content, Gtk.Box buttons) {
        var box = new Gtk.Box (VERTICAL, 12);
        box.append (new Gtk.ScrolledWindow () {
            child = content,
            hscrollbar_policy = NEVER,
            vexpand = true
        });
        box.append (buttons);
        return box;
    }

    private static Gtk.TextView text_view () {
        return new Gtk.TextView () {
            wrap_mode = WORD_CHAR,
            accepts_tab = false,
            top_margin = 6,
            bottom_margin = 6,
            left_margin = 6,
            right_margin = 6
        };
    }

    private static Gtk.Widget framed (Gtk.TextView view, string label, int height) {
        var box = new Gtk.Box (VERTICAL, 4);
        var heading = new Gtk.Label (label) { xalign = 0, mnemonic_widget = view };
        heading.add_css_class (Granite.CssClass.ACCENT);
        box.append (heading);
        box.append (new Gtk.Frame (null) {
            child = new Gtk.ScrolledWindow () { child = view, min_content_height = height, vexpand = true }
        });
        return box;
    }

    private Gtk.Widget sign_in_page () {
        var content = new Gtk.Box (VERTICAL, 12) { valign = CENTER };
        content.append (wrapped (_("Sign in to GitHub to send feedback"), "title-3"));
        content.append (wrapped (_("Reports are filed from your GitHub account, so that we can ask you about them.")));
        var code = new Gtk.Label ("") { selectable = true, visible = false };
        code.add_css_class ("title-1");
        var hint = wrapped (_("Copy this code, then enter it on the GitHub page."));
        hint.visible = false;
        var error_label = wrapped ("", "error");
        content.append (hint);
        content.append (code);
        content.append (error_label);

        var back_button = button (_("Back"));
        back_button.clicked.connect (() => {
            cancel.cancel ();
            back ();
        });
        var open = button (_("Copy and Open GitHub"), true);
        open.visible = false;
        open.clicked.connect (() => {
            get_clipboard ().set_text (code.label);
            new Gtk.UriLauncher (GitHub.DEVICE_URL).launch.begin (get_root () as Gtk.Window, null);
        });
        var sign_in = button (_("Sign In"), true);
        sign_in.clicked.connect (() => {
            sign_in.visible = false;
            error_label.label = "";
            GitHub.sign_in.begin ((text) => {
                code.label = text;
                code.visible = hint.visible = open.visible = true;
            }, cancel, (obj, res) => {
                string problem = _("GitHub did not sign you in. Try again.");
                try {
                    if (GitHub.sign_in.end (res)) {
                        start.begin ();
                        if (draft != null) {
                            review_draft.begin ();
                        }
                        return;
                    }
                } catch (Error e) {
                    problem = e.message;
                }

                error_label.label = problem;
                code.visible = hint.visible = open.visible = false;
                sign_in.visible = true;
            });
        });

        return page (content, button_row ({ back_button, open, sign_in }));
    }

    private bool ai_on {
        get { return Marble.AiGate.get_default ().available; }
    }

    // An app that is not ours, with a tracker of its own
    private bool outside {
        get { return component.bugtracker != null && !Routing.goes_to_central (component.bugtracker, false); }
    }

    private Gtk.Widget describe_page () {
        var content = new Gtk.Box (VERTICAL, 12);
        content.append (wrapped (_("Report a problem with %s").printf (component.name), "title-3"));

        happened_view = text_view ();
        expected_view = text_view ();
        content.append (framed (happened_view, _("What happened?"), 90));
        content.append (framed (expected_view, _("What did you expect?"), 50));
        logs_check = new Gtk.CheckButton.with_label (_("Include recent log lines")) { active = true };
        content.append (logs_check);

        ai_box = new Gtk.Box (VERTICAL, 6) { visible = false };
        ai_box.append (wrapped (_("Let AI investigate"), "title-4"));
        ai_box.append (wrapped (_("It reads logs and crash reports, asks you what it needs, and writes the report for you to check.")));
        engine_drop = new Gtk.DropDown (engine_names, null);
        engine_detail = wrapped ("", "dim-label");
        engine_drop.notify["selected"].connect (update_engine);
        offer_box = new Gtk.Box (VERTICAL, 6) { visible = false };
        ai_box.append (engine_drop);
        ai_box.append (engine_detail);
        ai_box.append (offer_box);
        content.append (ai_box);

        describe_error = wrapped ("", "error");
        content.append (describe_error);

        var back_button = button (_("Back"));
        back_button.clicked.connect (() => {
            cancel.cancel ();
            back ();
        });

        write_button = button (_("Review…"), true);
        write_button.clicked.connect (() => write_by_hand.begin ());
        investigate_button = button (_("Investigate"), true);
        investigate_button.visible = false;
        investigate_button.clicked.connect (investigate);

        var buttons = new Gtk.Widget[] { back_button };
        if (outside) {
            var upstream = button (_("Report Upstream"));
            upstream.tooltip_text = component.bugtracker;
            upstream.clicked.connect (() => {
                var uri_launcher = new Gtk.UriLauncher (component.bugtracker);
                // Closing before the browser has been asked takes the parent window from under the launch
                uri_launcher.launch.begin (get_root () as Gtk.Window, null, (obj, res) => {
                    try {
                        uri_launcher.launch.end (res);
                    } catch (Error e) {
                        warning ("Failed to launch \"%s\": %s", component.bugtracker, e.message);
                    }

                    close_requested ();
                });
            });
            buttons += upstream;
        }
        buttons += write_button;
        buttons += investigate_button;

        return page (content, button_row (buttons));
    }

    private async void load_engines () {
        // The gate starts closed and answers a moment later
        if (!ai_on) {
            var gate = Marble.AiGate.get_default ();
            ulong id = 0;
            id = gate.notify["available"].connect (() => {
                gate.disconnect (id);
                load_engines.begin ();
            });
            return;
        }

        found = yield Engines.discover ();
        var names = new string[0];
        uint selected = 0;
        var last = Application.settings.get_string ("engine");
        for (uint i = 0; i < found.engines.length; i++) {
            var engine = found.engines[i];
            names += engine.model != null && !engine.model.is_local && engine.id.has_prefix ("paired:")
                ? _("%s on %s").printf (engine.title, engine.model.origin.substring (7))
                : engine.title;
            if (engine.id == last) {
                selected = i;
            }
        }

        engine_names.splice (0, engine_names.get_n_items (), names);
        engine_drop.selected = selected;
        engine_drop.visible = found.engines.length > 0;
        ai_box.visible = found.engines.length > 0 || found.offer != null;
        update_offer ();
        update_engine ();
    }

    private Engines.Engine? chosen {
        owned get {
            var index = engine_drop.selected;
            return index < found.engines.length ? found.engines[index] : null;
        }
    }

    private void update_engine () {
        var engine = chosen;
        engine_detail.label = engine != null ? engine.detail : "";
        investigate_button.visible = engine != null;
        if (engine != null) {
            write_button.remove_css_class (Granite.CssClass.SUGGESTED);
            write_button.label = _("Write It Myself");
        }

        // A coding agent needs no model of ours
        offer_box.visible = found.offer != null && (engine == null || engine.program == null);
    }

    private void update_offer () {
        Gtk.Widget? child;
        while ((child = offer_box.get_first_child ()) != null) {
            offer_box.remove (child);
        }

        var offer = found.offer;
        if (offer == null) {
            return;
        }

        var text = _("%s is the best model for finding faults that this PC can run. It is a %s download (%s).").printf (
            offer.name, format_size (offer.download_bytes), offer.licence
        );
        if (offer.placement == "gpu-offload" || offer.placement == "cpu") {
            text += " " + _("It uses system memory, so it is slower.");
        }
        offer_box.append (wrapped (text));

        var install = button (_("Install %s").printf (offer.name));
        install.halign = START;
        if (!Engines.fits_on_disk (offer.download_bytes)) {
            install.sensitive = false;
            offer_box.append (wrapped (_("There is not enough free disk space for it."), "error"));
        }
        install.clicked.connect (() => {
            var client = new Marble.ModelsClient (Engines.local_socket ());
            var watch = new Marble.InstallWatch (client, offer.id) { model_name = offer.name };
            watch.finished.connect ((installed, error) => {
                if (installed) {
                    Application.settings.set_string ("engine", "local:" + offer.id);
                    load_engines.begin ();
                }
            });
            install.visible = false;
            offer_box.append (new Marble.InstallView (watch));
            watch.start.begin ();
        });
        offer_box.append (install);
    }

    private static string text_of (Gtk.TextView view) {
        Gtk.TextIter start_iter, end_iter;
        view.buffer.get_bounds (out start_iter, out end_iter);
        return view.buffer.get_text (start_iter, end_iter, false).strip ();
    }

    private bool described () {
        if (text_of (happened_view) != "") {
            describe_error.label = "";
            return true;
        }

        describe_error.label = _("Say what happened first.");
        happened_view.grab_focus ();
        return false;
    }

    private async Report new_report () {
        var info = yield SystemInfo.collect ();
        return new Report () {
            component_id = component.id,
            component_name = component.name,
            component_version = yield SystemInfo.version_of (component),
            upstream_tracker = outside ? component.bugtracker : "",
            status = info.status,
            image_digest = info.image_digest,
            hardware = info.hardware,
            area = Report.area_for (component.id)
        };
    }

    private async void write_by_hand () {
        if (!described ()) {
            return;
        }

        stack.visible_child_name = "loading";
        var report = yield new_report ();
        report.what_happened = text_of (happened_view);
        report.expected = text_of (expected_view);
        if (logs_check.active) {
            report.logs = yield Diagnostics.logs (component.id, 8000);
            var crash = yield Diagnostics.crash_of (component.id, crash_pid, 8000);
            if (crash != "") {
                report.logs = (report.logs + "\n\n" + crash).strip ();
            }
        }

        review (report);
    }

    private void review (Report report) {
        scrubber = Scrubber.for_this_session ();
        title_entry.text = scrubber.scrub (report.full_title ());
        body_view.buffer.text = scrubber.scrub (report.body ());
        var summary = scrubber.summary ();
        redacted_label.label = summary == "" ? _("Nothing personal was found to remove.") : _("Removed — %s").printf (summary);
        post_error.label = "";
        post_button.sensitive = true;
        stack.visible_child_name = "review";
    }

    private Gtk.Widget investigate_page () {
        var content = new Gtk.Box (VERTICAL, 12);
        var header = new Gtk.Box (HORIZONTAL, 6);
        spinner = new Gtk.Spinner ();
        header.append (spinner);
        header.append (wrapped (_("Investigating"), "title-3"));
        content.append (header);

        steps_box = new Gtk.Box (VERTICAL, 4) { valign = START };
        steps_scroll = new Gtk.ScrolledWindow () { child = steps_box, vexpand = true, hscrollbar_policy = NEVER };
        content.append (steps_scroll);
        question_box = new Gtk.Box (VERTICAL, 6);
        content.append (question_box);

        var stop = button (_("Stop"));
        stop.clicked.connect (() => {
            cancel.cancel ();
        });

        var box = new Gtk.Box (VERTICAL, 12);
        content.vexpand = true;
        box.append (content);
        box.append (button_row ({ stop }));
        return box;
    }

    private void add_step (string line) {
        var last = steps_box.get_last_child () as Gtk.Label;
        var text = line.replace ("\n", " ").strip ();
        if (text == "" || (last != null && last.label == text)) {
            return;
        }

        steps_box.append (new Gtk.Label (text) { xalign = 0, ellipsize = END, max_width_chars = 40, tooltip_text = text });
        // After the new line has its size
        Idle.add (() => {
            steps_scroll.vadjustment.value = steps_scroll.vadjustment.upper;
            return Source.REMOVE;
        });
    }

    private void clear_question () {
        Gtk.Widget? child;
        while ((child = question_box.get_first_child ()) != null) {
            question_box.remove (child);
        }
    }

    private void show_question (Question question) {
        clear_question ();
        spinner.stop ();
        question_box.append (wrapped (question.text, "title-4"));

        var entry = new Gtk.Entry () { hexpand = true, placeholder_text = _("Your answer") };
        var send = button (_("Answer"), true);
        SourceFunc reply = () => {
            var answer = entry.text.strip ();
            if (answer != "") {
                clear_question ();
                spinner.start ();
                add_step (_("You answered: %s").printf (answer));
                question.answer (answer);
            }
            return Source.REMOVE;
        };
        entry.activate.connect (() => reply ());
        send.clicked.connect (() => reply ());

        foreach (unowned var option in question.options) {
            var choice = button (option);
            var text = option;
            choice.halign = START;
            choice.clicked.connect (() => {
                entry.text = text;
                reply ();
            });
            question_box.append (choice);
        }

        var row = new Gtk.Box (HORIZONTAL, 6);
        row.append (entry);
        row.append (send);
        question_box.append (row);
        entry.grab_focus ();
    }

    // Asks before anything leaves this computer
    private void investigate () {
        var engine = chosen;
        if (engine == null || !described ()) {
            return;
        }

        var window = get_root () as Gtk.Window;
        var items = new string[] {
            _("What you wrote"),
            _("Log lines, crash reports and details of this PC that it reads, with personal data removed")
        };

        if (engine.program != null) {
            var dialog = new Granite.MessageDialog.with_image_from_icon_name (
                _("Let %s investigate?").printf (engine.title),
                _("%s reads files on this PC, without changing them, and sends what it reads to its provider. Personal data is removed from the report it writes, not from what it reads.").printf (engine.title),
                "network-transmit-symbolic", Gtk.ButtonsType.CANCEL
            ) { transient_for = window, modal = true };
            var allow = dialog.add_button (_("Investigate"), Gtk.ResponseType.ACCEPT);
            allow.add_css_class (Granite.CssClass.SUGGESTED);
            dialog.response.connect ((response) => {
                dialog.destroy ();
                if (response == Gtk.ResponseType.ACCEPT) {
                    run_investigation.begin (engine);
                }
            });
            dialog.present ();
        } else if (!engine.model.is_local) {
            var sheet = new Marble.ConsentSheet (window, engine.model, _("Feedback"), items);
            sheet.answered.connect ((agreed, remember) => {
                if (agreed) {
                    run_investigation.begin (engine);
                }
            });
            sheet.present ();
        } else {
            run_investigation.begin (engine);
        }
    }

    private async void run_investigation (Engines.Engine engine) {
        Application.settings.set_string ("engine", engine.id);
        cancel = new Cancellable ();
        var run = cancel;

        Gtk.Widget? child;
        while ((child = steps_box.get_first_child ()) != null) {
            steps_box.remove (child);
        }
        clear_question ();
        spinner.start ();
        stack.visible_child_name = "investigate";

        var investigator = engine.create (scrubber);
        var progress = investigator.progress.connect (add_step);
        var asked = investigator.asked.connect (show_question);
        var version = yield SystemInfo.version_of (component);
        var brief = new Brief () {
            installed_as = "%s %s".printf (component.flatpak ? "a Flatpak" : "part of the OS image", version).strip (),
            area = Report.area_for (component.id),
            component_id = component.id,
            component_name = component.name,
            crash_pid = crash_pid,
            what_happened = text_of (happened_view),
            expected = text_of (expected_view)
        };

        try {
            if (SourceTree.repository_of (component.id) != "") {
                add_step (_("Getting the source of %s from GitHub").printf (component.name));
                brief.source = yield SourceTree.fetch (component.id, version);
            }
            add_step (_("Starting %s").printf (engine.title));
            var reply = yield investigator.investigate (brief, run);
            run.set_error_if_cancelled ();
            var report = yield new_report ();
            report.title = reply.title;
            report.what_happened = reply.what_happened;
            report.expected = brief.expected;
            report.steps = reply.steps;
            report.cause = reply.cause;
            report.evidence = reply.evidence;
            report.logs = reply.logs;
            if (brief.source != null) {
                report.suspected_code = brief.source.cite (reply.code);
                var crash = yield Diagnostics.crash_of (component.id, crash_pid, 8000);
                report.stack_code = brief.source.describe (yield brief.source.locate (crash));
            }
            report.investigator = investigator.label;
            // "Other" says less than what the component already tells
            if (reply.area in Report.AREAS && reply.area != "Other") {
                report.area = reply.area;
            }
            review (report);
        } catch (Error e) {
            stack.visible_child_name = "describe";
            describe_error.label = run.is_cancelled () ? "" : _("The investigation failed: %s").printf (e.message);
        } finally {
            spinner.stop ();
            clear_question ();
            investigator.disconnect (progress);
            investigator.disconnect (asked);
        }
    }

    private Gtk.Widget review_page () {
        var content = new Gtk.Box (VERTICAL, 8);
        content.append (wrapped (_("Check the report"), "title-3"));
        content.append (wrapped (_("It will be public on GitHub. Edit anything you would not share.")));
        title_entry = new Gtk.Entry ();
        content.append (title_entry);
        body_view = text_view ();
        body_view.monospace = true;
        var body_box = framed (body_view, _("Report"), 200);
        body_box.vexpand = true;
        content.append (body_box);
        redacted_label = wrapped ("", "dim-label");
        content.append (redacted_label);
        post_error = wrapped ("", "error");
        content.append (post_error);

        var edit = button (_("Back"));
        edit.clicked.connect (() => stack.visible_child_name = "describe");
        post_button = button (_("Post Report"), true);
        post_button.clicked.connect (() => post.begin ());

        var box = new Gtk.Box (VERTICAL, 12);
        content.vexpand = true;
        box.append (content);
        box.append (button_row ({ edit, post_button }));
        return box;
    }

    private async void post () {
        post_button.sensitive = false;
        post_error.label = "";
        try {
            var url = yield GitHub.create_issue (title_entry.text.strip (), text_of (body_view));
            show_done (url);
        } catch (Error e) {
            post_error.label = _("It was not posted: %s").printf (e.message);
            post_button.sensitive = true;
        }
    }

    private void show_done (string url) {
        var content = new Gtk.Box (VERTICAL, 12) { valign = CENTER };
        content.append (wrapped (_("Thank you. Your report is filed."), "title-3"));
        content.append (new Gtk.LinkButton.with_label (url, url));
        var close = button (_("Close"), true);
        close.clicked.connect (() => close_requested ());
        stack.add_named (page (content, button_row ({ close })), "done");
        stack.visible_child_name = "done";
    }
}
