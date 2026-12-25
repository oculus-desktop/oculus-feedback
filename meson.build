project(
    'com.oculusdesktop.feedback',
    'vala', 'c',
    version: '27.0',
    meson_version: '>=0.58.0'
)

gnome = import('gnome')
i18n = import('i18n')

appstream_dep = dependency ('appstream', version: '>=1.0')

add_project_arguments('-DGETTEXT_PACKAGE="@0@"'.format (meson.project_name()), language:'c')

config_data = configuration_data()
config_data.set_quoted('LOCALEDIR', join_paths(get_option('prefix'), get_option('localedir')))
config_data.set_quoted('GETTEXT_PACKAGE', meson.project_name())
config_file = configure_file(
    input: 'src/Config.vala.in',
    output: '@BASENAME@',
    configuration: config_data
)

# Also built into the widget tests
app_sources = files(
    'src/Application.vala',
    'src/MainWindow.vala',
    'src/Widgets/CategoryRow.vala',
    'src/Widgets/RepoRow.vala',
    'src/AgentEvents.vala',
    'src/AgentInvestigator.vala',
    'src/AppList.vala',
    'src/CommandCheck.vala',
    'src/Component.vala',
    'src/CrashRecord.vala',
    'src/CrashWatcher.vala',
    'src/Diagnostics.vala',
    'src/Draft.vala',
    'src/Engines.vala',
    'src/GitHub.vala',
    'src/InstalledApps.vala',
    'src/Investigator.vala',
    'src/ModelChoice.vala',
    'src/ModelInvestigator.vala',
    'src/Reply.vala',
    'src/Report.vala',
    'src/ReportFlow.vala',
    'src/Routing.vala',
    'src/Run.vala',
    'src/Scrubber.vala',
    'src/SourceTree.vala',
    'src/SystemInfo.vala'
)
app_deps = [
        appstream_dep,
        dependency('glib-2.0'),
        dependency('gobject-2.0'),
        dependency('granite-9'),
        dependency('gtk4', version: '>= 4.10'),
        dependency('gio-unix-2.0'),
        dependency('json-glib-1.0'),
        dependency('libsoup-3.0'),
        dependency('marble-9'),
        dependency('marble-core-1'),
        meson.get_compiler('vala').find_library('posix'),
        dependency('libadwaita-1', version: '>=1.4.0')
    ]

feedback = executable(
    meson.project_name(),
    app_sources,
    config_file,
    dependencies: app_deps,
    install : true
)

subdir('data')
subdir('po')
subdir('test')

gnome.post_install(glib_compile_schemas: true)
