/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * Which installed apps are listed under "Apps": everything Oculus writes or forks, everything installed by default, and
 * everything from the Oculus app source. All that Oculus ships is Oculus's to fix, whoever wrote it.
 */
namespace Feedback.AppList {
    public const string OCULUS_ID_PREFIX = "com.oculusdesktop.";
    public const string OCULUS_REMOTE = "oculus";

    private const string[] INTERPRETERS = { "sh", "bash", "env", "gjs", "flatpak" };

    public enum Origin {
        // Part of the OS image
        IMAGE,
        FLATPAK,
        // Per-user launchers: web apps, Android apps, anything the person added themselves
        OTHER
    }

    public Origin origin_of (string desktop_file) {
        if (desktop_file.contains ("/flatpak/exports/share/applications/")) {
            return Origin.FLATPAK;
        }

        return desktop_file.has_prefix ("/usr/share/applications/") ? Origin.IMAGE : Origin.OTHER;
    }

    /**
     * @param app_id Flatpak app id, or the desktop file name without ".desktop" for apps of the image
     * @param source where its desktop file is
     * @param shown whether the launcher shows it
     * @param preinstalled the Flatpak apps installed on first boot
     * @param from_oculus the installed Flatpak apps that came from the Oculus app source
     */
    public bool should_list (string app_id, Origin origin, bool shown, GenericSet<string> preinstalled, GenericSet<string> from_oculus) {
        switch (origin) {
            case Origin.FLATPAK:
                return app_id.has_prefix (OCULUS_ID_PREFIX) || preinstalled.contains (app_id) || from_oculus.contains (app_id);
            case Origin.IMAGE:
                return shown || preinstalled.contains (app_id);
            default:
                return false;
        }
    }

    /**
     * What to report a crash of, "" for nothing Feedback handles: the app id of a listed app, or the program's name for
     * a part of the desktop that Oculus packages. Programs run from anywhere else, a build among them, are nobody's.
     *
     * @param owner the package that owns `exe`
     * @param programs program name to app id, for the apps of the image
     */
    public string crashed (string exe, string flatpak_id, string owner, GenericSet<string> ids, HashTable<string, string> programs) {
        if (flatpak_id != "") {
            return flatpak_id in ids ? flatpak_id : "";
        }

        if (!exe.has_prefix ("/usr/")) {
            return "";
        }

        // A launcher that runs a script says nothing about what else its interpreter was doing
        var name = Path.get_basename (exe);
        if (name in INTERPRETERS || name.has_prefix ("python")) {
            return "";
        }

        if (programs.contains (name)) {
            return programs[name];
        }

        return owner.has_prefix ("oculus-") ? name : "";
    }

    /** The apps of the Oculus source in the output of `flatpak list --app --columns=application,origin` */
    public GenericSet<string> parse_origins (string text) {
        var apps = new GenericSet<string> (str_hash, str_equal);
        foreach (unowned var line in text.split ("\n")) {
            var fields = line.split ("\t");
            if (fields.length == 2 && fields[1].strip () == OCULUS_REMOTE) {
                apps.add (fields[0].strip ());
            }
        }

        return apps;
    }

    /** The app ids in /usr/share/oculus/preinstall.list: one per line, "#" starts a comment */
    public GenericSet<string> parse_preinstall (string text) {
        var apps = new GenericSet<string> (str_hash, str_equal);
        foreach (unowned var line in text.split ("\n")) {
            var id = line.strip ();
            if (id != "" && !id.has_prefix ("#")) {
                var space = id.index_of_char (' ');
                apps.add (space < 0 ? id : id.substring (0, space));
            }
        }

        return apps;
    }
}
