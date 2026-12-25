/*
* Copyright 2019-2022 elementary, Inc. (https://elementary.io)
*
* This program is free software; you can redistribute it and/or
* modify it under the terms of the GNU General Public
* License as published by the Free Software Foundation; either
* version 3 of the License, or (at your option) any later version.
*
* This program is distributed in the hope that it will be useful,
* but WITHOUT ANY WARRANTY; without even the implied warranty of
* MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
* General Public License for more details.
*
* You should have received a copy of the GNU General Public
* License along with this program; if not, write to the
* Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
* Boston, MA 02110-1301 USA
*
*/

public class Feedback.Application : Gtk.Application {
    public static GLib.Settings settings;

    public Application () {
        Object (
            application_id: "com.oculusdesktop.feedback",
            flags: ApplicationFlags.HANDLES_COMMAND_LINE
        );
    }

    static construct {
        settings = new Settings ("com.oculusdesktop.feedback");
        localize ();
    }

    private static void localize () {
        GLib.Intl.setlocale (LocaleCategory.ALL, "");
        GLib.Intl.bindtextdomain (GETTEXT_PACKAGE, LOCALEDIR);
        GLib.Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
        GLib.Intl.textdomain (GETTEXT_PACKAGE);
    }

    protected override void startup () {
        base.startup ();

        Granite.init ();

        var quit_action = new SimpleAction ("quit", null);

        add_action (quit_action);
        set_accels_for_action ("app.quit", {"<Control>q"});

        quit_action.activate.connect (quit);
    }

    protected override void activate () {
        if (active_window == null) {
            var main_window = new MainWindow (this);

            /*
            * This is very finicky.
            * Set maximize after height/width else window is min size on unmaximize
            * Bind maximize as SET else get get bad sizes
            */
            settings.bind ("window-height", main_window, "default-height", SettingsBindFlags.DEFAULT);
            settings.bind ("window-width", main_window, "default-width", SettingsBindFlags.DEFAULT);

            if (settings.get_boolean ("window-maximized")) {
                main_window.maximize ();
            }

            settings.bind ("window-maximized", main_window, "maximized", SettingsBindFlags.SET);
        }

        active_window.present ();
    }

    protected override int command_line (ApplicationCommandLine line) {
        var args = line.get_arguments ();
        Draft? draft = null;
        if (args.length > 2 && args[1] == "--draft") {
            draft = read_draft (line.create_file_for_arg (args[2]));
            if (draft == null) {
                line.printerr ("%s is not a report draft: it needs \"component\" and \"what_happened\".\n", args[2]);
                return 1;
            }
        }

        activate ();
        if (draft != null) {
            ((MainWindow) active_window).report_draft (draft);
        }

        if (args.length > 2 && args[1] == "--crash" && Regex.match_simple ("^[0-9]+$", args[2])) {
            ((MainWindow) active_window).report_crash (args[2]);
        }

        return 0;
    }

    private static Draft? read_draft (File file) {
        try {
            var info = file.query_info (FileAttribute.STANDARD_SIZE + "," + FileAttribute.STANDARD_TYPE, FileQueryInfoFlags.NONE);
            if (info.get_file_type () != FileType.REGULAR || info.get_size () > Draft.MAX_SIZE) {
                return null;
            }

            uint8[] data;
            file.load_contents (null, out data, null);
            return Draft.parse ((string) data);
        } catch (Error e) {
            return null;
        }
    }

#if !TESTS
    public static int main (string[] args) {
        // The hook a coding agent runs before each shell command (see AgentInvestigator)
        if (args.length > 1 && args[1] == "--check-command") {
            return check_command ();
        }

        if (args.length > 1 && args[1] == "--watch-crashes") {
            return watch_crashes ();
        }

        var app = new Application ();
        return app.run (args);
    }
#endif

    private static int watch_crashes () {
        localize ();
        var loop = new MainLoop ();
        var status = 0;
        var watcher = new CrashWatcher ();
        watcher.start.begin ((obj, res) => {
            try {
                watcher.start.end (res);
            } catch (Error e) {
                warning ("Stopped watching for crashes: %s", e.message);
                status = 1;
            }
            loop.quit ();
        });
        loop.run ();
        return status;
    }

    // Exit status 2 stops the command; anything unexpected is refused too
    private static int check_command () {
        var input = new StringBuilder ();
        var buffer = new char[4096];
        while (stdin.gets (buffer) != null) {
            input.append ((string) buffer);
        }

        try {
            var parser = new Json.Parser ();
            parser.load_from_data (input.str);
            var command = parser.get_root ().get_object ().get_object_member ("tool_input").get_string_member ("command");
            if (CommandCheck.allowed (command)) {
                return 0;
            }
        } catch (Error e) {
            stderr.printf ("%s\n", e.message);
        }

        stderr.printf ("Only single read-only journalctl, coredumpctl info|list, rpm -q, flatpak info|list and rpm-ostree status commands are allowed.\n");
        return 2;
    }
}
