/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * Runs in the session (`--watch-crashes`, started from autostart) and follows the journal for core dumps of this person's
 * programs. When one is something Feedback lists, a notification offers to look into it. Nothing is read further or sent
 * anywhere unless the person takes the offer.
 */
public class Feedback.CrashWatcher : Object {
    private const string NOTIFICATIONS = "org.freedesktop.Notifications";
    private const string NOTIFICATIONS_PATH = "/org/freedesktop/Notifications";
    // One offer for a program a day: one that keeps crashing must not keep asking
    private const int64 QUIET_SECONDS = 24 * 60 * 60;

    private DBusConnection bus;
    private GLib.Settings settings = new GLib.Settings ("com.oculusdesktop.feedback");
    // Notification id to the process that crashed
    private HashTable<uint, string> offered = new HashTable<uint, string> (direct_hash, direct_equal);

    /** A crash that Feedback can report */
    public class Crashed : Object {
        public string pid = "";
        public Component component;
    }

    /** What crashed as process `pid`, if it is something to report; `apps` are the apps Feedback lists */
    public static async Crashed? identify (string pid, Json.Object entry, GenericArray<Component> apps) {
        var exe = CrashRecord.field (entry, "COREDUMP_EXE");
        var flatpak_id = "";
        foreach (unowned var line in CrashRecord.field (entry, "COREDUMP_ENVIRON").split ("\n")) {
            if (line.has_prefix ("FLATPAK_ID=")) {
                flatpak_id = line.substring (11);
            }
        }

        var owner = "";
        if (exe.has_prefix ("/usr/")) {
            var rpm = yield Run.command ({ "rpm", "-qf", "--qf", "%{NAME}\n", exe });
            owner = rpm.ok ? rpm.output.strip () : "";
        }

        var ids = new GenericSet<string> (str_hash, str_equal);
        var programs = new HashTable<string, string> (str_hash, str_equal);
        foreach (var app in apps.data) {
            ids.add (app.id);
            if (!app.flatpak && app.executable != null) {
                programs[Path.get_basename (app.executable)] = app.id;
            }
        }

        var found = AppList.crashed (exe, flatpak_id, owner, ids, programs);
        if (found == "") {
            return null;
        }

        var crashed = new Crashed () { pid = pid };
        foreach (var app in apps.data) {
            if (app.id == found) {
                crashed.component = app;
            }
        }
        // A part of the desktop with no launcher of its own
        if (crashed.component == null) {
            var short_name = found.has_prefix (AppList.OCULUS_ID_PREFIX) ? found.substring (AppList.OCULUS_ID_PREFIX.length) : found;
            crashed.component = new Component () {
                id = found,
                name = short_name.substring (0, 1).up () + short_name.substring (1),
                category = SYSTEM,
                desktop_file = exe
            };
        }
        if (crashed.component.bugtracker == null) {
            crashed.component.bugtracker = "https://github.com/%s/issues".printf (Routing.CENTRAL_REPO);
        }

        return crashed;
    }

    public async void start () throws Error {
        bus = yield Bus.get (BusType.SESSION);
        bus.signal_subscribe (NOTIFICATIONS, NOTIFICATIONS, "ActionInvoked", NOTIFICATIONS_PATH, null, DBusSignalFlags.NONE,
            (connection, sender, path, iface, signal_name, parameters) => {
                uint id;
                string action;
                parameters.get ("(us)", out id, out action);
                invoked (id, action);
            });

        var journal = new Subprocess.newv ({
            "journalctl", "--follow", "--lines=0", "--all", "-o", "json",
            "MESSAGE_ID=" + CrashRecord.COREDUMP_MESSAGE_ID, "COREDUMP_UID=%u".printf ((uint) Posix.getuid ())
        }, SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
        var lines = new DataInputStream (journal.get_stdout_pipe ());
        string? line;
        while ((line = yield lines.read_line_utf8_async ()) != null) {
            var entry = CrashRecord.parse (line);
            if (entry != null) {
                yield offer (entry);
            }
        }
    }

    private async void offer (Json.Object entry) {
        // Being told to stop is not a crash
        var signal_number = CrashRecord.field (entry, "COREDUMP_SIGNAL");
        if (!settings.get_boolean ("notify-crashes") || signal_number == "9" || signal_number == "15") {
            return;
        }

        var pid = CrashRecord.field (entry, "COREDUMP_PID");
        var crashed = yield identify (pid, entry, InstalledApps.load (new AppStream.Pool ()));
        if (crashed == null || !due (crashed.component.id)) {
            return;
        }

        var actions = new string[] { "default", _("Report"), "report", _("Look Into It"), "off", _("Don’t Show These") };
        var hints = new VariantBuilder (new VariantType ("a{sv}"));
        hints.add ("{sv}", "desktop-entry", new Variant.string ("com.oculusdesktop.feedback"));
        try {
            var reply = yield bus.call (NOTIFICATIONS, NOTIFICATIONS_PATH, NOTIFICATIONS, "Notify",
                new Variant ("(susss^asa{sv}i)", "Feedback", (uint32) 0, "com.oculusdesktop.feedback",
                    _("%s closed unexpectedly").printf (crashed.component.name),
                    _("Feedback can look into what happened and help you report it."), actions, hints, -1),
                new VariantType ("(u)"), DBusCallFlags.NONE, -1);
            uint id;
            reply.get ("(u)", out id);
            offered[id] = pid;
        } catch (Error e) {
            warning ("Could not show a notification: %s", e.message);
        }
    }

    // Whether this program has not been offered lately; says so for next time
    private bool due (string id) {
        var folder = Path.build_filename (Environment.get_user_state_dir (), "oculus-feedback");
        DirUtils.create_with_parents (folder, 0700);
        var file = Path.build_filename (folder, "offered");
        var seen = new KeyFile ();
        var now = get_real_time () / 1000000;
        try {
            seen.load_from_file (file, KeyFileFlags.NONE);
            if (now - seen.get_int64 ("offered", id) < QUIET_SECONDS) {
                return false;
            }
        } catch (Error e) {
            debug ("%s", e.message);
        }

        seen.set_int64 ("offered", id, now);
        try {
            seen.save_to_file (file);
        } catch (Error e) {
            warning ("%s", e.message);
        }

        return true;
    }

    private void invoked (uint id, string action) {
        var pid = offered[id];
        if (pid == null) {
            return;
        }
        offered.remove (id);

        if (action == "off") {
            settings.set_boolean ("notify-crashes", false);
            return;
        }

        try {
            new Subprocess.newv ({ FileUtils.read_link ("/proc/self/exe"), "--crash", pid }, SubprocessFlags.NONE);
        } catch (Error e) {
            warning ("Could not open Feedback: %s", e.message);
        }
    }
}
