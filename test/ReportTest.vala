/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

using Feedback;

void test_routing () {
    assert_true (Routing.goes_to_central ("https://github.com/oculus-desktop/oculus-quill/issues", false));
    assert_false (Routing.goes_to_central ("https://gitlab.gnome.org/GNOME/papers/-/issues", false));
    // Whatever the component, an AI-assisted report is filed with Oculus
    assert_true (Routing.goes_to_central ("https://gitlab.gnome.org/GNOME/papers/-/issues", true));
    assert_cmpstr (Routing.CENTRAL_REPO, CompareOperator.EQ, "oculus-desktop/os-image");
}

void test_template_sections () {
    var report = new Report () {
        component_id = "org.gnome.Papers", component_name = "Papers", upstream_tracker = "https://example.org/issues",
        status = "Image: x", image_digest = "sha256:abc", hardware = "CPU: y", area = "nonsense",
        what_happened = "It closed.\nTwice.", steps = "1. Open", cause = "A crash", logs = "a ``` b",
        investigator = "a model"
    };
    var body = report.body ();
    foreach (unowned var heading in new string[] {
        "Component", "`bootc status` output", "Image digest", "Hardware information", "Area", "What happened?",
        "Investigation", "Relevant logs"
    }) {
        assert_true (body.contains ("### " + heading + "\n"));
    }
    assert_true (body.contains ("Upstream tracker: https://example.org/issues"));
    assert_true (body.contains ("### Area\n\nOther"));
    assert_true (body.contains ("````shell"));
    assert_cmpstr (report.full_title (), CompareOperator.EQ, "[Papers] It closed.");
}

void test_long_logs_are_cut () {
    var logs = new StringBuilder ();
    for (int i = 0; i < 5000; i++) {
        logs.append_printf ("line %d é é é é é é é é\n", i);
    }
    var report = new Report () { component_name = "A", what_happened = "x", logs = logs.str };
    var body = report.body ();
    assert_true (body.length < 65536);
    assert_true (body.validate ());
    assert_true (body.contains ("line 4999"));
    assert_false (body.contains ("line 1 "));
}

Scrubber scrubber () {
    return new Scrubber ("alexa", "Alexa Example", "workshop", "/var/home/alexa");
}

void expect_scrubbed (string text, string secret) {
    var result = scrubber ().scrub (text);
    if (result.contains (secret)) {
        error ("%s survived in: %s", secret, result);
    }
}

void test_scrubber () {
    expect_scrubbed ("open /var/home/alexa/Documents/a", "alexa");
    assert_cmpstr (new Feedback.Scrubber ("al", "Al Example", "workshop", "/home/al").scrub ("/var/home/al/x /home/al/y"), CompareOperator.EQ, "~/x ~/y");
    assert_cmpstr (new Feedback.Scrubber ("al", "Al Example", "workshop", "/home/al").scrub ("user@1000.service"), CompareOperator.EQ, "user@1000.service");
    assert_cmpstr (new Feedback.Scrubber ("al", "Al Example", "oculus", "/home/al").scrub ("oculus-gala on Oculus Desktop"), CompareOperator.EQ, "oculus-gala on Oculus Desktop");
    expect_scrubbed ("open /home/bob/x", "bob");
    expect_scrubbed ("user alexa logged in on workshop", "alexa");
    expect_scrubbed ("user alexa logged in on workshop", "workshop");
    expect_scrubbed ("hello Alexa Example", "Example");
    expect_scrubbed ("mail to someone@example.com now", "someone@example.com");
    expect_scrubbed ("addr 192.168.1.20 up", "192.168.1.20");
    expect_scrubbed ("addr 2600:1700:5bd0:6160::c lease", "5bd0");
    expect_scrubbed ("addr fe80::1ff:fe23:4567:890a", "fe23");
    expect_scrubbed ("mac aa:bb:cc:dd:ee:ff seen", "aa:bb:cc");
    expect_scrubbed ("uuid 31b426a9-2fef-4720-a2f2-a8fd7547f9d3", "2fef-4720");
    expect_scrubbed ("Boot ID: 31b426a92fef4720a2f2a8fd7547f9d3", "31b426a9");
    expect_scrubbed ("Serial Number: PF3XK9Q2", "PF3XK9Q2");
    expect_scrubbed ("connected to SSID=\"Home Net\"", "Home Net");
    expect_scrubbed ("Activation of connection 'Smiths' failed", "Smiths");
    expect_scrubbed ("token ghp_abcdefghijklmnopqrstuvwx", "ghp_abc");
    expect_scrubbed ("Authorization: Bearer abcdefghijklmnop", "abcdefghijklmnop");
    expect_scrubbed ("password=hunter2 next", "hunter2");
    expect_scrubbed ("\"api_key\": \"abc123def\"", "abc123def");
    expect_scrubbed ("get https://u:pw@example.com/x", "u:pw");
    expect_scrubbed ("get https://example.com/x?session=abc123", "abc123");
    expect_scrubbed ("-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----", "AAAA");
}

void test_scrubber_keeps_what_matters () {
    var s = scrubber ();
    const string TRACE = "08:26:24 #0 0x00007f3a std::vector gtk4 4.24.2-1.fc45 bad::add at 127.0.0.1 line 12";
    assert_cmpstr (s.scrub (TRACE), CompareOperator.EQ, TRACE);
    assert_cmpstr (s.summary (), CompareOperator.EQ, "");
    s.scrub ("alexa and alexa");
    assert_cmpstr (s.summary (), CompareOperator.EQ, "user name: 2");
}

void test_command_check () {
    foreach (unowned var good in new string[] {
        "journalctl -b -p warning", "journalctl --user -u foo.service --since '1 hour ago'", "coredumpctl list",
        "coredumpctl info 123", "coredumpctl", "rpm -q gtk4", "rpm -qa", "flatpak info com.oculusdesktop.quill",
        "rpm-ostree status", "journalctl -g \"gst|pipewire\"", "journalctl -g 'a$(b);c'", "journalctl -g \"com\\.example|x\""
    }) {
        if (!CommandCheck.allowed (good)) {
            error ("refused: %s", good);
        }
    }
    foreach (unowned var bad in new string[] {
        "journalctl -g \"a\" | sh", "journalctl -g \"$(id)\"", "journalctl -g \"`id`\"", "journalctl -g 'a' ; id",
        "journalctl -g \"a\\\" ; id", "journalctl -g 'a", "journalctl \\; id", "journalctl -g \"x\"\nid",
        "rm -rf /", "journalctl --vacuum-size=1M", "journalctl --vac=1M", "journalctl --rotate", "journalctl; id",
        "journalctl | sh", "journalctl $(id)", "journalctl `id`", "journalctl > /tmp/x", "journalctl\nid",
        "coredumpctl gdb 1", "coredumpctl dump 1", "coredumpctl info -o /tmp/x", "coredumpctl debug",
        "rpm -i x.rpm", "rpm -q --eval '%{x}'", "flatpak run a", "rpm-ostree upgrade", "/usr/bin/journalctl",
        "env journalctl", ""
    }) {
        if (CommandCheck.allowed (bad)) {
            error ("allowed: %s", bad);
        }
    }
}

void test_reply () {
    var question = Reply.parse ("Sure:\n```json\n{\"type\":\"question\",\"question\":\"When?\",\"options\":[\"Now\"]}\n```");
    assert_true (question.is_question);
    assert_cmpint (question.options.length, CompareOperator.EQ, 1);
    var report = Reply.parse ("{\"type\":\"report\",\"what_happened\":\"x\",\"steps\":[\"a\",\"b\"]}");
    assert_false (report.is_question);
    assert_cmpstr (report.steps, CompareOperator.EQ, "a\nb");
    assert_true (Reply.parse ("no json") == null);
    assert_true (Reply.parse ("{\"type\":\"other\"}") == null);
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/report/routing", test_routing);
    Test.add_func ("/report/template", test_template_sections);
    Test.add_func ("/report/long-logs", test_long_logs_are_cut);
    Test.add_func ("/scrubber/removes", test_scrubber);
    Test.add_func ("/scrubber/keeps", test_scrubber_keeps_what_matters);
    Test.add_func ("/command-check", test_command_check);
    Test.add_func ("/reply", test_reply);
    return Test.run ();
}
