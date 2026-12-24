/*
* Copyright 2019 elementary, Inc. (https://elementary.io)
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

public class Feedback.RepoRow : Gtk.ListBoxRow {
    public bool selected { get; set; }
    public Feedback.Component component { get; construct; }

    public RepoRow (Feedback.Component component) {
        Object (component: component);
    }

    construct {
        var label = new Gtk.Label (component.name) {
            hexpand = true,
            wrap = true,
            xalign = 0
        };

        var selection_icon = new Gtk.Image.from_icon_name ("object-select-symbolic") {
            visible = false
        };

        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);

        if (component.icon != null) {
            box.append (new Gtk.Image.from_gicon (component.icon) {
                icon_size = Gtk.IconSize.LARGE
            });
        }
        box.append (label);
        box.append (selection_icon);

        child = box;

        notify["selected"].connect (() => {
            selection_icon.visible = selected;
        });
    }
}
