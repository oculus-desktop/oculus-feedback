/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * A report a coding agent prepared, handed over with --draft. It only fills in the review page: the person reads it,
 * changes what they like, and posts it themselves.
 */
public class Feedback.Draft : Object {
    // Far more than a report can hold, and still small
    public const int MAX_SIZE = 256 * 1024;

    /** An app id, or the name of a package of the system */
    public string component_id { get; set; }
    /** The agent that wrote it, named in the report */
    public string written_by { get; set; }
    public string expected { get; set; default = ""; }
    public Reply reply { get; set; }

    /** The draft in `text`; null when it is not one */
    public static Draft? parse (string text) {
        if (text.length > MAX_SIZE || !text.validate ()) {
            return null;
        }

        try {
            var parser = new Json.Parser ();
            parser.load_from_data (text);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                return null;
            }

            var object = root.get_object ();
            object.set_string_member ("type", "report");
            var reply = Reply.from_json (object);
            var component = member (object, "component");
            // It becomes an argument to rpm and flatpak
            if (reply == null || !Regex.match_simple ("^[A-Za-z0-9_][A-Za-z0-9_.+-]*$", component)) {
                return null;
            }

            var written_by = member (object, "written_by");
            return new Draft () {
                component_id = component,
                written_by = written_by != "" ? written_by : "A coding agent",
                expected = member (object, "expected"),
                reply = reply
            };
        } catch (Error e) {
            return null;
        }
    }

    private static string member (Json.Object object, string name) {
        if (!object.has_member (name)) {
            return "";
        }

        var node = object.get_member (name);
        return node.get_value_type () == typeof (string) ? node.get_string ().strip () : "";
    }
}
