/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/** Something a report can be about */
public class Feedback.Component : Object {
    public string id { get; set; }
    public string name { get; set; }
    public Icon? icon { get; set; }
    public Category category { get; set; }
    public bool flatpak { get; set; }
    public string? bugtracker { get; set; }
    // Of an app of the image, to find its package
    public string? desktop_file { get; set; }
    // The program its launcher runs
    public string? executable { get; set; }
}

public enum Feedback.Category {
    APPS,
    PANEL,
    SETTINGS,
    SYSTEM;

    public string to_string () {
        switch (this) {
            case PANEL:
                return _("Panel Indicators");
            case SETTINGS:
                return _("System Settings");
            case SYSTEM:
                return _("Desktop Components");
            default:
                return _("Apps");
        }
    }
}
