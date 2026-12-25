/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

using Feedback.AppList;

GenericSet<string> preinstalled () {
    return parse_preinstall ("# defaults\n\norg.gnome.Papers\ncom.oculusdesktop.web\n");
}

GenericSet<string> from_oculus () {
    return parse_origins ("com.valvesoftware.Steam\toculus\norg.xodusgaming.nexus\tflathub\n");
}

void test_preinstall_list () {
    var apps = preinstalled ();
    assert_true (apps.contains ("org.gnome.Papers"));
    assert_true (apps.contains ("com.oculusdesktop.web"));
    assert_cmpuint (apps.length, CompareOperator.EQ, 2);
}

void test_sources () {
    assert_true (origin_of ("/var/lib/flatpak/exports/share/applications/a.desktop") == Origin.FLATPAK);
    assert_true (origin_of ("/home/x/.local/share/flatpak/exports/share/applications/a.desktop") == Origin.FLATPAK);
    assert_true (origin_of ("/usr/share/applications/htop.desktop") == Origin.IMAGE);
    assert_true (origin_of ("/home/x/.local/share/applications/webapp.desktop") == Origin.OTHER);
}

void test_flatpak_apps () {
    assert_true (should_list ("com.oculusdesktop.quill", Origin.FLATPAK, true, preinstalled (), from_oculus ()));
    // Captive Network Assistant is hidden from the launcher
    assert_true (should_list ("com.oculusdesktop.capnet-assist", Origin.FLATPAK, false, preinstalled (), from_oculus ()));
    assert_true (should_list ("org.gnome.Papers", Origin.FLATPAK, true, preinstalled (), from_oculus ()));
    // From the Oculus source, so ours to fix
    assert_true (should_list ("com.valvesoftware.Steam", Origin.FLATPAK, true, preinstalled (), from_oculus ()));
    assert_false (should_list ("org.xodusgaming.nexus", Origin.FLATPAK, true, preinstalled (), from_oculus ()));
}

void test_image_and_user_apps () {
    assert_true (should_list ("htop", Origin.IMAGE, true, preinstalled (), from_oculus ()));
    assert_false (should_list ("some-helper", Origin.IMAGE, false, preinstalled (), from_oculus ()));
    assert_false (should_list ("com.oculusdesktop.web.WebApp_1", Origin.OTHER, true, preinstalled (), from_oculus ()));
}

private void test_crashed () {
    var ids = new GenericSet<string> (str_hash, str_equal);
    ids.add ("com.oculusdesktop.web");
    var programs = new HashTable<string, string> (str_hash, str_equal);
    programs["com.oculusdesktop.files"] = "com.oculusdesktop.files";

    assert_cmpstr (Feedback.AppList.crashed ("/app/bin/web", "com.oculusdesktop.web", "", ids, programs), CompareOperator.EQ, "com.oculusdesktop.web");
    assert_cmpstr (Feedback.AppList.crashed ("/app/bin/steam", "com.valvesoftware.Steam", "", ids, programs), CompareOperator.EQ, "");
    assert_cmpstr (Feedback.AppList.crashed ("/usr/bin/com.oculusdesktop.files", "", "oculus-files", ids, programs), CompareOperator.EQ, "com.oculusdesktop.files");
    programs["bash"] = "scripted";
    assert_cmpstr (Feedback.AppList.crashed ("/usr/bin/bash", "", "bash", ids, programs), CompareOperator.EQ, "");
    assert_cmpstr (Feedback.AppList.crashed ("/usr/bin/gala", "", "oculus-gala", ids, programs), CompareOperator.EQ, "gala");
    assert_cmpstr (Feedback.AppList.crashed ("/usr/bin/mutter", "", "mutter", ids, programs), CompareOperator.EQ, "");
    assert_cmpstr (Feedback.AppList.crashed ("/home/sam/build/com.oculusdesktop.files", "", "", ids, programs), CompareOperator.EQ, "");
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/crashes/which", test_crashed);
    Test.add_func ("/app-list/preinstall", test_preinstall_list);
    Test.add_func ("/app-list/sources", test_sources);
    Test.add_func ("/app-list/flatpak", test_flatpak_apps);
    Test.add_func ("/app-list/image", test_image_and_user_apps);
    return Test.run ();
}
