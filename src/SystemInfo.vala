/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/** What the bug report template asks about this PC, readable without administrator rights */
namespace Feedback.SystemInfo {
    public class Info : Object {
        public string status = "";
        public string image_digest = "";
        public string hardware = "";
    }

    /** The booted deployment out of `rpm-ostree status --json`: `bootc status` needs root */
    // Without how rpm-ostree fetches it ("ostree-unverified-registry:", "ostree-image-signed:docker://")
    private string image_name (string reference) {
        if (!reference.has_prefix ("ostree-")) {
            return reference;
        }

        var transport = reference.index_of ("docker://");
        if (transport >= 0) {
            return reference.substring (transport + "docker://".length);
        }

        return reference.substring (reference.index_of_char (':') + 1);
    }

    public void read_status (Info info, string json) {
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (json);
            foreach (var element in parser.get_root ().get_object ().get_array_member ("deployments").get_elements ()) {
                var deployment = element.get_object ();
                if (!deployment.get_boolean_member_with_default ("booted", false)) {
                    continue;
                }

                info.image_digest = deployment.get_string_member_with_default ("container-image-reference-digest", "");
                info.status = "Booted image: %s\nDigest: %s\nVersion: %s".printf (
                    image_name (deployment.get_string_member_with_default ("container-image-reference", "unknown")),
                    info.image_digest,
                    deployment.get_string_member_with_default ("version", "unknown")
                );
                var layered = new string[0];
                if (deployment.has_member ("requested-packages")) {
                    foreach (var package in deployment.get_array_member ("requested-packages").get_elements ()) {
                        layered += package.get_string ();
                    }
                }
                if (layered.length > 0) {
                    info.status += "\nLayered packages: " + string.joinv (" ", layered);
                }
            }
        } catch (Error e) {
            debug ("rpm-ostree status: %s", e.message);
        }
    }

    public async Info collect () {
        var info = new Info ();
        read_status (info, (yield Run.command ({ "rpm-ostree", "status", "--json" })).output);

        var lines = new string[0];
        lines += "OS: " + (Environment.get_os_info (OsInfoKey.PRETTY_NAME) ?? "unknown");
        lines += "Session: " + (Environment.get_variable ("XDG_SESSION_TYPE") ?? "unknown");

        var kernel = (yield Run.command ({ "uname", "-r" })).output.strip ();
        if (kernel != "") {
            lines += "Kernel: " + kernel;
        }

        var cpu = first_value ("/proc/cpuinfo", "model name");
        if (cpu != "") {
            lines += "CPU: " + cpu;
        }

        var memory = first_value ("/proc/meminfo", "MemTotal");
        if (memory != "") {
            lines += "RAM: %.0f GB".printf (double.parse (memory) / 1048576);
        }

        foreach (unowned var line in (yield Run.command ({ "lspci", "-nn" })).output.split ("\n")) {
            if (line.contains ("VGA ") || line.contains ("3D controller") || line.contains ("Display controller")
                || line.contains ("Processing accelerators")) {
                var space = line.index_of_char (' ');
                lines += line.substring (space + 1);
            }
        }

        lines += "Firmware: " + (FileUtils.test ("/sys/firmware/efi", FileTest.IS_DIR) ? "UEFI" : "BIOS");
        var secure_boot = (yield Run.command ({ "mokutil", "--sb-state" })).output.strip ();
        if (secure_boot != "") {
            lines += secure_boot.replace ("\n", ", ");
        }

        info.hardware = string.joinv ("\n", lines);
        return info;
    }

    private string first_value (string path, string key) {
        string text;
        try {
            FileUtils.get_contents (path, out text);
        } catch (FileError e) {
            return "";
        }

        foreach (unowned var line in text.split ("\n")) {
            var colon = line.index_of_char (':');
            if (colon > 0 && line.has_prefix (key)) {
                return line.substring (colon + 1).strip ();
            }
        }

        return "";
    }

    /** The installed version of an app, "" when it cannot be told */
    public async string version_of (Component component) {
        if (component.flatpak) {
            var info = yield Run.command ({ "flatpak", "info", component.id });
            foreach (unowned var line in info.output.split ("\n")) {
                var trimmed = line.strip ();
                if (trimmed.has_prefix ("Version:")) {
                    return trimmed.substring (8).strip ();
                }
                if (trimmed.has_prefix ("Commit:")) {
                    return "commit " + trimmed.substring (7).strip ();
                }
            }

            return "";
        }

        if (component.desktop_file == null) {
            return "";
        }

        var rpm = yield Run.command ({ "rpm", "-qf", "--qf", "%{NAME}-%{VERSION}-%{RELEASE}", component.desktop_file });
        return rpm.ok ? rpm.output.strip () : "";
    }
}
