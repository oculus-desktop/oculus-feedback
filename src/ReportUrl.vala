/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * Decides where a problem report for a component is sent.
 *
 * Components built by Oculus Desktop advertise a bugtracker URL inside the oculus-desktop GitHub
 * organisation, but the individual fork repositories have Issues disabled. Their reports are routed
 * to the central tracker with the component and OS version prefilled. Everything else (for example
 * an unmodified third-party app) keeps the bugtracker URL from its AppStream metadata.
 */
namespace Feedback.ReportUrl {
    public const string CENTRAL_TRACKER = "https://github.com/oculus-desktop/os-image";
    private const string OCULUS_ORG_PREFIX = "https://github.com/oculus-desktop/";

    public bool is_oculus_tracker (string bugtracker_url) {
        return bugtracker_url.has_prefix (OCULUS_ORG_PREFIX);
    }

    /**
     * @param component_id AppStream component id
     * @param component_name display name
     * @param bugtracker_url the component's AppStream bugtracker URL
     * @param os_pretty_name PRETTY_NAME from os-release (may be empty)
     * @param session_type XDG_SESSION_TYPE (may be empty)
     */
    public string build (
        string component_id,
        string component_name,
        string bugtracker_url,
        string os_pretty_name,
        string session_type
    ) {
        if (!is_oculus_tracker (bugtracker_url)) {
            return bugtracker_url;
        }

        string title = "[%s] ".printf (component_name);
        string body = "**Component:** %s (`%s`)\n**OS:** %s\n**Session:** %s\n\n**What happened?**\n\n\n**What did you expect?**\n".printf (
            component_name,
            component_id,
            os_pretty_name != "" ? os_pretty_name : "unknown",
            session_type != "" ? session_type : "unknown"
        );

        return "%s/issues/new?title=%s&body=%s".printf (CENTRAL_TRACKER, escape (title), escape (body));
    }

    private string escape (string text) {
        return GLib.Uri.escape_string (text, null, true);
    }
}
