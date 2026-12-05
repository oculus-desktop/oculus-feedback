# Feedback
Report a problem with Oculus Desktop: pick a component and Feedback opens a pre-filled issue on the
[Oculus Desktop issue tracker](https://github.com/oculus-desktop/os-image/issues).

Based on upstream work by elementary, Inc. ([elementary/feedback](https://github.com/elementary/feedback)).

## Building, Testing, and Installation

You'll need the following dependencies:
* libappstream-dev (>=1.0.0)
* libgranite-9-dev
* libgtk-4-dev (>=4.10)
* libadwaita-1-dev (>=1.4.0)
* meson
* valac

Run `meson build` to configure the build environment. Change to the build directory and run `ninja` to build

    meson build --prefix=/usr
    cd build
    ninja

To install, use `ninja install`, then execute with `com.oculusdesktop.feedback`

    ninja install
    com.oculusdesktop.feedback
