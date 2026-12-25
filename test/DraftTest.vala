/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

void main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/draft/reads a report", () => {
        var draft = Feedback.Draft.parse ("""{"component":"com.oculusdesktop.mail","title":"T","what_happened":"It closed","steps":"a\nb","written_by":"Claude Code","expected":"It stays"}""");
        assert (draft != null);
        assert (draft.component_id == "com.oculusdesktop.mail");
        assert (draft.written_by == "Claude Code");
        assert (draft.expected == "It stays");
        assert (draft.reply.what_happened == "It closed");
        assert (draft.reply.title == "T");
    });

    Test.add_func ("/draft/always names an author", () => {
        var draft = Feedback.Draft.parse ("""{"component":"gala","what_happened":"x"}""");
        assert (draft != null && draft.written_by != "");
    });

    Test.add_func ("/draft/refuses what is not a report", () => {
        foreach (unowned var text in new string[] {
            "", "not json", "[]", "{}",
            """{"component":"gala"}""",
            """{"what_happened":"x"}""",
            """{"component":"--root=/x","what_happened":"x"}""",
            """{"component":"a b","what_happened":"x"}""",
            """{"component":5,"what_happened":"x"}"""
        }) {
            assert (Feedback.Draft.parse (text) == null);
        }
    });

    Test.run ();
}
