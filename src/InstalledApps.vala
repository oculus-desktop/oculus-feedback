/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/** The apps to list, read from the installed desktop entries */
namespace Feedback.InstalledApps {
    private const string PREINSTALL_LIST = "/usr/share/oculus/preinstall.list";

    public GenericArray<Component> load (AppStream.Pool pool) {
        string text = "";
        try {
            FileUtils.get_contents (PREINSTALL_LIST, out text);
        } catch (FileError e) {
            debug ("%s", e.message);
            // A failed read leaves the out argument null, which would list nothing at all
            text = "";
        }

        var preinstalled = AppList.parse_preinstall (text);
        var from_oculus = AppList.parse_origins (flatpak_origins ());
        var found = new HashTable<string, Component> (str_hash, str_equal);

        foreach (var info in AppInfo.get_all ()) {
            var desktop = info as DesktopAppInfo;
            var desktop_id = info.get_id ();
            if (desktop == null || desktop_id == null || desktop.filename == null) {
                continue;
            }

            var origin = AppList.origin_of (desktop.filename);
            var base_name = desktop_id.has_suffix (".desktop") ? desktop_id.substring (0, desktop_id.length - 8) : desktop_id;
            var app_id = base_name;
            if (origin == FLATPAK) {
                app_id = desktop.get_string ("X-Flatpak") ?? base_name;
            }

            if (!AppList.should_list (app_id, origin, info.should_show (), preinstalled, from_oculus)) {
                continue;
            }

            // One row per app: its main entry wins over any other it exports
            if (found.contains (app_id) && base_name != app_id) {
                continue;
            }

            found[app_id] = new Component () {
                id = app_id,
                name = info.get_display_name (),
                icon = info.get_icon (),
                category = APPS,
                desktop_file = desktop.filename,
                executable = info.get_executable (),
                flatpak = origin == FLATPAK,
                bugtracker = origin == FLATPAK
                    ? exported_bugtracker (desktop.filename, app_id)
                    : pool_bugtracker (pool, desktop_id, base_name)
            };
            // An app we ship that names no tracker is still ours to hear about
            if (found[app_id].bugtracker == null && from_oculus.contains (app_id)) {
                found[app_id].bugtracker = Routing.CENTRAL_URL;
            }
        }

        var result = new GenericArray<Component> ();
        found.foreach ((id, component) => result.add (component));
        return result;
    }

    private string flatpak_origins () {
        try {
            string output;
            Process.spawn_sync (null, { "flatpak", "list", "--app", "--columns=application,origin" }, null,
                SpawnFlags.SEARCH_PATH | SpawnFlags.STDERR_TO_DEV_NULL, null, out output);
            return output;
        } catch (SpawnError e) {
            warning ("%s", e.message);
            return "";
        }
    }

    // The pool does not see the Flatpak apps of an OCI remote, so their exported metadata is read instead
    private string? exported_bugtracker (string desktop_file, string app_id) {
        var share = Path.get_dirname (Path.get_dirname (desktop_file));
        foreach (unowned var suffix in new string[] { ".metainfo.xml", ".appdata.xml" }) {
            var file = File.new_for_path (Path.build_filename (share, "metainfo", app_id + suffix));
            if (!file.query_exists ()) {
                continue;
            }

            try {
                var metadata = new AppStream.Metadata ();
                metadata.parse_file (file, AppStream.FormatKind.XML);
                return metadata.get_component ()?.get_url (AppStream.UrlKind.BUGTRACKER);
            } catch (Error e) {
                warning ("%s: %s", file.get_path (), e.message);
            }
        }

        return null;
    }

    private string? pool_bugtracker (AppStream.Pool pool, string desktop_id, string base_name) {
        var components = pool.get_components_by_launchable (AppStream.LaunchableKind.DESKTOP_ID, desktop_id).as_array ();
        if (components.length == 0) {
            components = pool.get_components_by_id (base_name).as_array ();
        }

        for (uint i = 0; i < components.length; i++) {
            var url = components[i].get_url (AppStream.UrlKind.BUGTRACKER);
            if (url != null) {
                return url;
            }
        }

        return null;
    }
}
