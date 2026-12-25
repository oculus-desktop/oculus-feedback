/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2019-2026 elementary, Inc. (https://elementary.io)
 */

public class Feedback.MainWindow : Gtk.ApplicationWindow {
    private Gtk.ListBox listbox;
    private Gtk.SearchEntry search_entry;
    private Category? category_filter;
    private Gtk.Stack window_stack;
    private Gtk.Widget components_box;
    // For the rows of Apps: a component listed there is not listed again under Desktop Components
    private GenericSet<string> listed_apps = new GenericSet<string> (str_hash, str_equal);
    // Every app found, and a crash to open once they are
    private GenericArray<Component>? installed = null;
    private string crash_waiting = "";
    private Draft? draft_waiting = null;

    public MainWindow (Gtk.Application application) {
        Object (
            application: application,
            icon_name: "com.oculusdesktop.feedback",
            title: _("Feedback")
        );
    }

    construct {
        var image_icon = new Gtk.Image.from_icon_name ("com.oculusdesktop.feedback") {
            pixel_size = 48,
            valign = Gtk.Align.START
        };

        var header_label = new Granite.HeaderLabel (_("Send feedback for which component?")) {
            hexpand = true,
            secondary_text = _("Select an item from the list to send feedback or report a problem."),
            size = H3
        };

        search_entry = new Gtk.SearchEntry () {
            margin_top = 24,
            placeholder_text = _("Search")
        };

        var apps_category = new CategoryRow (Category.APPS);
        var panel_category = new CategoryRow (Category.PANEL);
        var settings_category = new CategoryRow (Category.SETTINGS);
        var system_category = new CategoryRow (Category.SYSTEM);

        var category_list = new Gtk.ListBox () {
            selection_mode = SINGLE
        };
        category_list.append (apps_category);
        category_list.append (panel_category);
        category_list.append (settings_category);
        category_list.append (system_category);

        var category_page = new Adw.NavigationPage (category_list, _("Categories"));

        var back_button = new Granite.BackButton (_("Categories")) {
            halign = START
        };

        var category_title = new Gtk.Label ("") {
            hexpand = true,
            justify = CENTER,
            wrap = true
        };

        var category_header = new Gtk.HeaderBar () {
            hexpand = true,
            show_title_buttons = false,
            title_widget = category_title
        };
        category_header.pack_start (back_button);

        var spinner = new Gtk.Spinner () {
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER
        };
        spinner.start ();

        var placeholder = new Granite.Placeholder ("") {
            description = _("Change search terms to the name of an installed app, panel indicator, system settings page, or desktop component."),
            icon = new ThemedIcon ("edit-find-symbolic")
        };

        var placeholder_stack = new Gtk.Stack ();
        placeholder_stack.add_child (placeholder);
        placeholder_stack.add_child (spinner);
        placeholder_stack.visible_child = spinner;

        listbox = new Gtk.ListBox () {
            activate_on_single_click = false,
            hexpand = true,
            vexpand = true
        };
        listbox.add_css_class ("rich-list");
        listbox.set_filter_func (filter_function);
        listbox.set_sort_func (sort_function);
        listbox.set_placeholder (placeholder_stack);

        var appstream_pool = new AppStream.Pool ();
        appstream_pool.reset_extra_data_locations ();
        appstream_pool.set_flags (
            appstream_pool.get_flags () |
            AppStream.PoolFlags.LOAD_FLATPAK |
            AppStream.PoolFlags.RESOLVE_ADDONS
        );

        appstream_pool.load_async.begin (null, (obj, res) => {
            try {
                var loaded = appstream_pool.load_async.end (res);

                var apps = InstalledApps.load (appstream_pool);
                installed = apps;
                if (crash_waiting != "") {
                    open_crash.begin (crash_waiting);
                    crash_waiting = "";
                }
                if (draft_waiting != null) {
                    open_draft.begin (draft_waiting);
                    draft_waiting = null;
                }
                foreach (var app in apps.data) {
                    // Without a tracker there is nowhere to send a report
                    if (app.bugtracker == null) {
                        warning ("No bugtracker URL for '%s'", app.id);
                        continue;
                    }

                    listed_apps.add (app.id);
                    append_row (app);
                }

                get_compulsory_for_desktop.begin (appstream_pool, (obj, res) => {
                    var components = get_compulsory_for_desktop.end (res);
                    components.foreach ((component) => {
                        // FIXME: This should use kind != DESKTOP_APP but some metainfo is currently inaccurate
                        if (component.kind != ADDON && !listed_apps.contains (component.id)) {
                            append_row_from_component (component, Category.SYSTEM);
                        }
                    });

                    placeholder_stack.visible_child = placeholder;
                });

                foreach (unowned string host in SETTINGS_HOSTS) {
                    appstream_pool.get_components_by_extends (host).as_array ().foreach ((component) => {
                        append_row_from_component (component, Category.SETTINGS);
                    });
                }

                foreach (unowned string host in PANEL_HOSTS) {
                    appstream_pool.get_components_by_extends (host).as_array ().foreach ((component) => {
                        append_row_from_component (component, Category.PANEL);
                    });
                }
            } catch (Error e) {
                critical (e.message);
            }
        });

        var scrolled = new Gtk.ScrolledWindow () {
            child = listbox,
            hscrollbar_policy = Gtk.PolicyType.NEVER
        };

        var toolbarview = new Granite.ToolBox () {
            content = scrolled
        };
        toolbarview.add_top_bar (category_header);

        var components_page = new Adw.NavigationPage (toolbarview, _("Components"));

        var navigation_view = new Adw.NavigationView () {
            vexpand = true
        };
        navigation_view.add (category_page);

        var frame = new Gtk.Frame (null) {
            child = navigation_view,
            margin_top = 12
        };

        var cancel_button = new Gtk.Button.with_label (_("Cancel")) {
            action_name = "app.quit"
        };

        var report_button = new Gtk.Button.with_label (_("Send Feedback…")) {
            sensitive = false
        };
        report_button.add_css_class (Granite.CssClass.SUGGESTED);

        var notify_check = new Gtk.CheckButton.with_label (_("Tell me when an app closes unexpectedly")) {
            margin_top = 12
        };
        Application.settings.bind ("notify-crashes", notify_check, "active", SettingsBindFlags.DEFAULT);

        var button_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            halign = Gtk.Align.END,
            homogeneous = true
        };
        button_box.add_css_class ("dialog-action-area");
        button_box.append (cancel_button);
        button_box.append (report_button);

        var grid = new Gtk.Grid () {
            column_spacing = 12
        };
        grid.add_css_class ("dialog-content-area");
        grid.attach (image_icon, 0, 0);
        grid.attach (header_label, 1, 0);
        grid.attach (search_entry, 0, 2, 2);
        grid.attach (frame, 0, 3, 2);
        grid.attach (notify_check, 0, 4, 2);

        var dialog_vbox = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        dialog_vbox.add_css_class ("dialog-vbox");
        dialog_vbox.append (grid);
        dialog_vbox.append (button_box);

        components_box = dialog_vbox;
        window_stack = new Gtk.Stack () {
            transition_type = CROSSFADE
        };
        window_stack.add_child (components_box);

        var window_handle = new Gtk.WindowHandle () {
            child = window_stack
        };

        titlebar = new Gtk.Label ("") {
            visible = false
        };

        child = window_handle;
        set_default_widget (report_button);
        add_css_class ("dialog");

        search_entry.grab_focus ();

        components_page.bind_property ("title", category_title, "label", SYNC_CREATE);

        category_list.row_activated.connect ((row) => {
            navigation_view.push (components_page);

            category_filter = ((CategoryRow) row).category;
            components_page.title = category_filter.to_string ();

            listbox.invalidate_filter ();
            var adjustment = scrolled.get_vadjustment ();
            adjustment.set_value (adjustment.lower);
        });

        back_button.clicked.connect (() => {
            category_list.select_row (null);
        });

        listbox.selected_rows_changed.connect (() => {
            var row = listbox.get_first_child ();
            while (row != null) {
                if (row is RepoRow) {
                    row.selected = ((RepoRow) row).is_selected ();
                }

                row = row.get_next_sibling ();
            }

            report_button.sensitive = listbox.get_selected_row () != null;
        });

        listbox.row_activated.connect ((row) => {
            report_on (((RepoRow) row).component);
        });

        report_button.clicked.connect (() => {
            report_on (((RepoRow) listbox.get_selected_row ()).component);
        });

        search_entry.search_changed.connect (() => {
            if (search_entry.text != "") {
                placeholder.title = _("No results found for “%s”").printf (search_entry.text);
                components_page.title = _("Search Results");

                if (navigation_view.visible_page != components_page) {
                    navigation_view.push (components_page);
                }
            } else if (category_list.get_selected_row () == null) {
                navigation_view.pop ();
            } else if (category_filter != null) {
                components_page.title = category_filter.to_string ();
            }

            listbox.invalidate_filter ();
        });

        navigation_view.popped.connect (() => {
            listbox.select_row (null);
            search_entry.text = "";
        });
    }

    /** Starts a report of the crash of process `pid` */
    public void report_crash (string pid) {
        if (installed == null) {
            crash_waiting = pid;
        } else {
            open_crash.begin (pid);
        }
    }

    private async void open_crash (string pid) {
        var entry = yield CrashRecord.entry_of (pid);
        var crashed = entry != null ? yield CrashWatcher.identify (pid, entry, installed) : null;
        // A report already being written is not thrown away
        if (crashed != null && window_stack.visible_child == components_box) {
            report_on (crashed.component, pid);
        }
    }

    /** Opens the review page on a report a coding agent prepared */
    public void report_draft (Draft draft) {
        if (installed == null) {
            draft_waiting = draft;
        } else {
            open_draft.begin (draft);
        }
    }

    private async void open_draft (Draft draft) {
        var component = yield component_of (draft.component_id);
        // A report already being written is not thrown away
        if (window_stack.visible_child != components_box) {
            return;
        }

        if (component == null) {
            var dialog = new Granite.MessageDialog.with_image_from_icon_name (
                _("This report cannot be filed here"),
                _("Feedback found nothing called %s among what came with Oculus Desktop. If you added it yourself, report it to the people who make it.").printf (draft.component_id),
                "dialog-information", Gtk.ButtonsType.CLOSE
            ) { transient_for = this, modal = true };
            dialog.response.connect (() => dialog.destroy ());
            dialog.present ();
            return;
        }

        show_flow (new ReportFlow (component, "", draft));
    }

    // A listed app, or else anything the OS image or the Oculus app source holds
    private async Component? component_of (string id) {
        foreach (var app in installed.data) {
            if (app.id == id && app.bugtracker != null) {
                return app;
            }
        }

        var package = yield Run.command ({ "rpm", "-q", id });
        var flatpak = false;
        if (!package.ok) {
            var origin = yield Run.command ({ "flatpak", "info", "--show-origin", id });
            if (!origin.ok || origin.output.strip () != AppList.OCULUS_REMOTE) {
                return null;
            }

            flatpak = true;
        }

        return new Component () {
            id = id,
            name = id,
            category = SYSTEM,
            flatpak = flatpak,
            bugtracker = Routing.CENTRAL_URL
        };
    }

    private void append_row (Component component) {
        listbox.append (new RepoRow (component));
    }

    private void append_row_from_component (AppStream.Component component, Category category) {
        var url = component.get_url (AppStream.UrlKind.BUGTRACKER);
        if (url == null) {
            // Ignore components without a bugtracker URL because rows that just show
            // a component name and can't take users to report issues are useless
            warning ("BUGTRACKER URL is not set in the component '%s'", component.name);
            return;
        }

        append_row (new Component () {
            id = component.id,
            name = component.name,
            icon = icon_from_appstream_component (component),
            category = category,
            bugtracker = url
        });
    }

    private void report_on (Component component, string crash_pid = "") {
        // Somebody else's app with AI off: its own tracker, in the browser, as ever
        if (!Routing.goes_to_central (component.bugtracker, false) && !Marble.AiGate.get_default ().available) {
            var uri_launcher = new Gtk.UriLauncher (component.bugtracker);
            uri_launcher.launch.begin (this, null, (obj, res) => {
                try {
                    uri_launcher.launch.end (res);
                } catch (Error err) {
                    warning ("Failed to launch \"%s\": %s", component.bugtracker, err.message);
                }

                close ();
            });
            return;
        }

        show_flow (new ReportFlow (component, crash_pid));
    }

    private void show_flow (ReportFlow flow) {
        flow.add_css_class ("dialog-content-area");
        flow.back.connect (() => {
            window_stack.visible_child = components_box;
            window_stack.remove (flow);
            set_default_widget (null);
        });
        flow.close_requested.connect (() => close ());
        window_stack.add_child (flow);
        window_stack.visible_child = flow;
        set_default_widget (null);
    }

    private async GenericArray<AppStream.Component> get_compulsory_for_desktop (AppStream.Pool appstream_pool) {
        SourceFunc callback = get_compulsory_for_desktop.callback;

        var components = new GenericArray<AppStream.Component> ();
        new Thread<void> ("get_compulsory_for_desktop", () => {
            appstream_pool.get_components ().as_array ().foreach ((component) => {
                component.get_compulsory_for_desktops ().foreach ((desktop) => {
                    if (desktop == Environment.get_variable ("XDG_CURRENT_DESKTOP")) {
                        components.add (component);
                    }
                });
            });

            Idle.add ((owned) callback);
        });

        yield;
        return components;
    }

    private Icon icon_from_appstream_component (AppStream.Component component) {
        var as_icons = component.get_icons ();
        Icon icon;

        if (as_icons.length == 0) {
            // the appdata has no icons, fallback to id
            icon = new ThemedIcon (component.id);
        } else {
            var name = as_icons[0].get_name ();

            if (as_icons[0].get_kind () == AppStream.IconKind.STOCK) {
                icon = new ThemedIcon (name);
            } else {
                var underscore_index = name.index_of ("_");
                underscore_index.clamp (0, name.length);

                icon = new ThemedIcon (name.substring (
                    // some icon names are prepended with the package name
                    underscore_index + 1,
                    // non-stock type icons has the extension in the name.
                    name.last_index_of (".") - underscore_index - 1
                ));
            }
        }

        if (!Gtk.IconTheme.get_for_display (Gdk.Display.get_default ()).has_gicon (icon)) {
            icon = new ThemedIcon ("application-default-icon");
        }

        return icon;
    }

    [CCode (instance_pos = -1)]
    private bool filter_function (Gtk.ListBoxRow row) {
        if (search_entry.text != "") {
            return search_entry.text.down () in ((RepoRow) row).component.name.down ();
        } else if (((RepoRow) row).component.category == category_filter) {
            return true;
        }
        return false;
    }

    [CCode (instance_pos = -1)]
    private int sort_function (Gtk.ListBoxRow row1, Gtk.ListBoxRow row2) {
        return ((RepoRow) row1).component.name.collate (((RepoRow) row2).component.name);
    }

    // Components that host Settings pages and Wingpanel indicators (AppStream <extends>).
    // The io.elementary.* names are the pre-rename IDs; both are queried until every package ships the
    // com.oculusdesktop.* IDs.
    static string[] SETTINGS_HOSTS = { "com.oculusdesktop.settings", "io.elementary.settings" };
    static string[] PANEL_HOSTS = { "com.oculusdesktop.wingpanel", "io.elementary.wingpanel" };
}
