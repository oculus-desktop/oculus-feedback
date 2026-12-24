/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * Which installed apps are listed under "Apps": everything Oculus writes or forks, and everything installed by default.
 */
namespace Feedback.AppList {
    public const string OCULUS_ID_PREFIX = "com.oculusdesktop.";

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
     */
    public bool should_list (string app_id, Origin origin, bool shown, GenericSet<string> preinstalled) {
        switch (origin) {
            case Origin.FLATPAK:
                return app_id.has_prefix (OCULUS_ID_PREFIX) || preinstalled.contains (app_id);
            case Origin.IMAGE:
                return shown || preinstalled.contains (app_id);
            default:
                return false;
        }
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
