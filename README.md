# Feedback
Report a problem with Oculus Desktop: pick an app or component, say what happened, check the report and post it.
Reports are filed with the GitHub CLI (`gh`), from your own account, on the
[Oculus Desktop issue tracker](https://github.com/oculus-desktop/os-image/issues). Nothing is posted until you press Post.

The Apps list holds every installed app that Oculus writes or forks, every default-installed one and every one from
the Oculus app source. An app needs a
`bugtracker` URL in its metainfo to be listed.

## AI investigation

With AI turned on, an AI can look into the fault first: it reads logs and crash reports, asks what only you know and
writes the report for you to edit. It can be Claude Code or Codex if you use them, a model on this PC or on a paired
computer, or a cloud model you set up. AI-assisted reports always go to the Oculus tracker, naming the app's own
tracker so they can be passed on.

What reaches a model is stripped of names, addresses, IDs and keys, and so is the finished report. Coding agents are
run read-only (`--check-command` vets each shell command), but they read unscrubbed files and send what they read to
their provider; Feedback says so before starting one.

Based on upstream work by elementary, Inc. ([elementary/feedback](https://github.com/elementary/feedback)).

## Drafts from coding agents

`com.oculusdesktop.feedback --draft FILE` opens the review page filled in from a JSON file that a coding agent wrote
(the `oculus-report` skill): `component` (an app id or a package name) and `what_happened`, and optionally `title`,
`expected`, `steps`, `cause`, `evidence`, `logs`, `area` and `written_by`. The text is scrubbed like any other report,
says that AI wrote it, and is posted only when the person presses Post.

## Crash notifications

`com.oculusdesktop.feedback --watch-crashes` starts with the session and follows the journal for your own core dumps.
When a listed app or an `oculus-` part of the desktop crashes, a notification offers to open Feedback on that crash.
It asks about a program at most once a day, ignores programs run from outside the system or a Flatpak (your own builds),
and reads or sends nothing further unless you take the offer. Turn it off in Feedback's window or from the notification.

## Building, Testing, and Installation

You'll need the following dependencies:
* libappstream-dev (>=1.0.0)
* libgranite-9-dev
* libgtk-4-dev (>=4.10)
* libadwaita-1-dev (>=1.4.0)
* libjson-glib-dev
* libsoup-3.0-dev
* marble-9 and marble-core-1 (oculus-marble >= 1.5)
* meson
* valac

Run `meson build` to configure the build environment. Change to the build directory and run `ninja` to build

    meson build --prefix=/usr
    cd build
    ninja

To install, use `ninja install`, then execute with `com.oculusdesktop.feedback`

    ninja install
    com.oculusdesktop.feedback
