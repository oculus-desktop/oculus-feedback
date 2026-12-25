/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * Where a report goes.
 *
 * Components built by Oculus Desktop advertise a bugtracker inside the oculus-desktop GitHub organisation, but the fork
 * repositories have Issues disabled: their reports are filed on the central tracker. So is every report an AI helped
 * write, whatever the component. Only a report written by hand about somebody else's app goes to that app's own tracker.
 */
namespace Feedback.Routing {
    public const string CENTRAL_REPO = "oculus-desktop/os-image";
    private const string OCULUS_ORG_PREFIX = "https://github.com/oculus-desktop/";
    public const string CENTRAL_URL = "https://github.com/oculus-desktop/os-image/issues";

    public bool goes_to_central (string bugtracker_url, bool ai_assisted) {
        return ai_assisted || bugtracker_url.has_prefix (OCULUS_ORG_PREFIX);
    }
}
