/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/** The JSON lines Claude Code (`--output-format stream-json`) and Codex (`exec --json`) print while they work */
namespace Feedback.AgentEvents {
    public class Event : Object {
        // What to show as progress
        public string progress = "";
        public string session_id = "";
        public string model = "";
        // The closing words, or the structured output as JSON text
        public string answer = "";
        public string error = "";
    }

    public Event claude (string line) {
        var event = new Event ();
        var object = parse (line);
        if (object == null) {
            return event;
        }

        event.session_id = text (object, "session_id");
        switch (text (object, "type")) {
            case "assistant":
                if (!object.has_member ("message")) {
                    break;
                }
                var message = object.get_object_member ("message");
                event.model = text (message, "model");
                if (!message.has_member ("content")) {
                    break;
                }
                foreach (var element in message.get_array_member ("content").get_elements ()) {
                    var part = element.get_object ();
                    if (text (part, "type") == "text") {
                        event.progress = text (part, "text").strip ();
                    } else if (text (part, "type") == "tool_use") {
                        event.progress = describe_tool (part);
                    }
                }
                break;
            case "result":
                if (object.get_boolean_member_with_default ("is_error", false)) {
                    var said = text (object, "result");
                    event.error = said != "" ? said : text (object, "subtype");
                } else if (object.has_member ("structured_output")
                           && object.get_member ("structured_output").get_node_type () == Json.NodeType.OBJECT) {
                    event.answer = Json.to_string (object.get_member ("structured_output"), false);
                } else {
                    event.answer = text (object, "result");
                }
                break;
        }

        return event;
    }

    public Event codex (string line) {
        var event = new Event ();
        var object = parse (line);
        if (object == null) {
            return event;
        }

        switch (text (object, "type")) {
            case "thread.started":
                event.session_id = text (object, "thread_id");
                break;
            case "item.started":
            case "item.completed":
                if (!object.has_member ("item")) {
                    break;
                }
                var item = object.get_object_member ("item");
                if (text (item, "type") == "command_execution") {
                    event.progress = shell_command (text (item, "command"));
                } else if (text (item, "type") == "agent_message") {
                    event.answer = text (item, "text");
                } else if (text (item, "type") == "reasoning") {
                    event.progress = text (item, "text").strip ();
                }
                break;
            case "turn.failed":
                event.error = object.has_member ("error") ? text (object.get_object_member ("error"), "message") : "";
                if (event.error == "") {
                    event.error = "The turn failed";
                }
                break;
            case "error":
                event.progress = text (object, "message");
                break;
        }

        return event;
    }

    // Codex reports each command inside the shell it ran it with
    private string shell_command (string command) {
        var start = command.index_of (" -lc ");
        if (start < 0) {
            return command;
        }

        try {
            return Shell.unquote (command.substring (start + 5));
        } catch (ShellError e) {
            return command;
        }
    }

    private string describe_tool (Json.Object part) {
        var name = text (part, "name");
        if (!part.has_member ("input")) {
            return name;
        }

        var input = part.get_object_member ("input");
        foreach (unowned var key in new string[] { "command", "file_path", "pattern" }) {
            if (text (input, key) != "") {
                return "%s: %s".printf (name, text (input, key));
            }
        }

        return name;
    }

    private Json.Object? parse (string line) {
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (line);
            var root = parser.get_root ();
            return root != null && root.get_node_type () == Json.NodeType.OBJECT ? root.get_object () : null;
        } catch (Error e) {
            return null;
        }
    }

    private string text (Json.Object object, string name) {
        if (!object.has_member (name)) {
            return "";
        }

        var node = object.get_member (name);
        return node.get_node_type () == Json.NodeType.VALUE && node.get_value_type () == typeof (string) ? node.get_string () : "";
    }
}
