/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * How an investigating AI ends a turn: with a question for the person, or with the report. The same shape is asked of
 * coding agents (as a JSON schema) and of models without tool support (in words).
 */
public class Feedback.Reply : Object {
    // Every property required and none extra: Codex accepts only strict schemas
    public const string SCHEMA = """{"type":"object","additionalProperties":false,"required":["type","question","options","title","what_happened","steps","cause","evidence","logs","code","area"],"properties":{"type":{"type":"string","enum":["question","report"]},"question":{"type":"string"},"options":{"type":"array","items":{"type":"string"}},"title":{"type":"string"},"what_happened":{"type":"string"},"steps":{"type":"string"},"cause":{"type":"string"},"evidence":{"type":"string"},"logs":{"type":"string"},"code":{"type":"string"},"area":{"type":"string"}}}""";

    public bool is_question { get; set; }
    public string question { get; set; default = ""; }
    public string[] options;
    public string title { get; set; default = ""; }
    public string what_happened { get; set; default = ""; }
    public string steps { get; set; default = ""; }
    public string cause { get; set; default = ""; }
    public string evidence { get; set; default = ""; }
    public string logs { get; set; default = ""; }
    public string code { get; set; default = ""; }
    public string area { get; set; default = ""; }

    /** The reply in `text`, which may have words or a code fence around the JSON; null when there is none */
    public static Reply? parse (string text) {
        var start = text.index_of_char ('{');
        var end = text.last_index_of_char ('}');
        if (start < 0 || end < start) {
            return null;
        }

        try {
            var parser = new Json.Parser ();
            parser.load_from_data (text.substring (start, end - start + 1));
            return from_json (parser.get_root ().get_object ());
        } catch (Error e) {
            return null;
        }
    }

    public static Reply? from_json (Json.Object object) {
        var type = member (object, "type");
        var reply = new Reply () {
            is_question = type == "question",
            question = member (object, "question"),
            title = member (object, "title"),
            what_happened = member (object, "what_happened"),
            steps = member (object, "steps"),
            cause = member (object, "cause"),
            evidence = member (object, "evidence"),
            logs = member (object, "logs"),
            code = member (object, "code"),
            area = member (object, "area")
        };
        var options = new string[0];
        if (object.has_member ("options") && object.get_member ("options").get_node_type () == Json.NodeType.ARRAY) {
            foreach (var element in object.get_array_member ("options").get_elements ()) {
                if (element.get_value_type () == typeof (string)) {
                    options += element.get_string ();
                }
            }
        }

        reply.options = options;

        if (reply.is_question) {
            return reply.question != "" ? reply : null;
        }

        return type == "report" && reply.what_happened != "" ? reply : null;
    }

    // A string member, whatever a model put there
    private static string member (Json.Object object, string name) {
        if (!object.has_member (name)) {
            return "";
        }

        var node = object.get_member (name);
        if (node.get_node_type () == Json.NodeType.ARRAY) {
            var lines = new string[0];
            foreach (var element in node.get_array ().get_elements ()) {
                if (element.get_value_type () == typeof (string)) {
                    lines += element.get_string ();
                }
            }

            return string.joinv ("\n", lines);
        }

        return node.get_node_type () == Json.NodeType.VALUE && node.get_value_type () == typeof (string)
            ? node.get_string () : "";
    }
}
