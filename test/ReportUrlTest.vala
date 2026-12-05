/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

void test_oculus_component_goes_to_central_tracker () {
    var url = Feedback.ReportUrl.build (
        "com.oculusdesktop.files", "Files",
        "https://github.com/oculus-desktop/os-image/issues", "Oculus Desktop 27.0", "wayland"
    );
    assert_true (url.has_prefix ("https://github.com/oculus-desktop/os-image/issues/new?title=%5BFiles%5D%20&body="));
    assert_true (url.contains ("com.oculusdesktop.files"));
    assert_true (url.contains ("Oculus%20Desktop%2027.0"));
    assert_true (url.contains ("wayland"));
    assert_false (url.contains ("elementary"));
}

void test_fork_repository_tracker_is_rerouted () {
    // A fork's own /issues page is disabled, so it must not be used
    var url = Feedback.ReportUrl.build (
        "com.oculusdesktop.dock", "Dock", "https://github.com/oculus-desktop/oculus-dock/issues", "", ""
    );
    assert_true (url.has_prefix (Feedback.ReportUrl.CENTRAL_TRACKER + "/issues/new?"));
    assert_true (url.contains ("unknown"));
}

void test_third_party_tracker_is_kept () {
    const string UPSTREAM = "https://github.com/example/app/issues";
    assert_cmpstr (Feedback.ReportUrl.build ("org.example.App", "App", UPSTREAM, "Oculus Desktop 27.0", "x11"),
        CompareOperator.EQ, UPSTREAM);
}

void test_special_characters_are_escaped () {
    var url = Feedback.ReportUrl.build (
        "com.oculusdesktop.x", "A&B #1", "https://github.com/oculus-desktop/os-image/issues", "OS & \"co\"", "x11"
    );
    assert_false (url.contains (" "));
    assert_false (url.contains ("\""));
    assert_true (url.contains ("A%26B%20%231"));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/report-url/central", test_oculus_component_goes_to_central_tracker);
    Test.add_func ("/report-url/fork-rerouted", test_fork_repository_tracker_is_rerouted);
    Test.add_func ("/report-url/third-party", test_third_party_tracker_is_kept);
    Test.add_func ("/report-url/escaping", test_special_characters_are_escaped);
    return Test.run ();
}
