/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

void main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/draft/reads a report", () => {
        var draft = Feedback.Draft.parse ("""{"component":"com.oculusdesktop.mail","title":"T","what_happened":"It closed","steps":"a\nb","written_by":"Claude Code","expected":"It stays"}""");
        assert_nonnull (draft);
        assert_cmpstr (draft.component_id, CompareOperator.EQ, "com.oculusdesktop.mail");
        assert_cmpstr (draft.written_by, CompareOperator.EQ, "Claude Code");
        assert_cmpstr (draft.expected, CompareOperator.EQ, "It stays");
        assert_cmpstr (draft.reply.what_happened, CompareOperator.EQ, "It closed");
        assert_cmpstr (draft.reply.title, CompareOperator.EQ, "T");
    });

    Test.add_func ("/draft/always names an author", () => {
        var draft = Feedback.Draft.parse ("""{"component":"gala","what_happened":"x"}""");
        assert_nonnull (draft);
        assert_cmpstr (draft.written_by, CompareOperator.NE, "");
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
            assert_null (Feedback.Draft.parse (text));
        }
    });

    Test.run ();
}
