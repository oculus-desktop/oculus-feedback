report_test = executable(
    'ReportTest',
    'ReportTest.vala',
    meson.project_source_root() / 'src' / 'CommandCheck.vala',
    meson.project_source_root() / 'src' / 'Reply.vala',
    meson.project_source_root() / 'src' / 'Report.vala',
    meson.project_source_root() / 'src' / 'Routing.vala',
    meson.project_source_root() / 'src' / 'Scrubber.vala',
    dependencies: [dependency('glib-2.0'), dependency('gobject-2.0'), dependency('json-glib-1.0')],
    install: false
)

test('Routing, template, scrubber and command check', report_test)

app_list_test = executable(
    'AppListTest',
    'AppListTest.vala',
    meson.project_source_root() / 'src' / 'AppList.vala',
    dependencies: [dependency('glib-2.0'), dependency('gobject-2.0')],
    install: false
)

test('Which apps are listed', app_list_test)

investigation_test = executable(
    'InvestigationTest',
    'InvestigationTest.vala',
    meson.project_source_root() / 'src' / 'AgentEvents.vala',
    meson.project_source_root() / 'src' / 'CrashRecord.vala',
    meson.project_source_root() / 'src' / 'Diagnostics.vala',
    meson.project_source_root() / 'src' / 'Investigator.vala',
    meson.project_source_root() / 'src' / 'SourceTree.vala',
    meson.project_source_root() / 'src' / 'Run.vala',
    meson.project_source_root() / 'src' / 'ModelChoice.vala',
    meson.project_source_root() / 'src' / 'Reply.vala',
    dependencies: [dependency('glib-2.0'), dependency('gio-2.0'), dependency('json-glib-1.0'), meson.get_compiler('vala').find_library('posix')],
    install: false
)

test('Model choice and agent events', investigation_test)

draft_test = executable(
    'DraftTest',
    'DraftTest.vala',
    meson.project_source_root() / 'src' / 'Draft.vala',
    meson.project_source_root() / 'src' / 'Reply.vala',
    dependencies: [dependency('glib-2.0'), dependency('gobject-2.0'), dependency('json-glib-1.0')],
    install: false
)

test('Drafts from coding agents', draft_test)

github_test = executable(
    'GitHubTest',
    'GitHubTest.vala',
    meson.project_source_root() / 'src' / 'GitHub.vala',
    meson.project_source_root() / 'src' / 'Routing.vala',
    meson.project_source_root() / 'src' / 'Run.vala',
    dependencies: [dependency('glib-2.0'), dependency('gio-2.0')],
    build_by_default: false
)

test('Filing through the GitHub CLI', github_test)

# The window, the report flow and the investigators, with stand-ins for every program and service they use.
# Skips without a display.
configure_file(
    input: meson.project_source_root() / 'data' / 'gschema.xml',
    output: 'com.oculusdesktop.feedback.gschema.xml',
    copy: true
)
test_schemas = custom_target('test-schemas',
    output: 'gschemas.compiled',
    command: [find_program('glib-compile-schemas'), '--targetdir=@OUTDIR@', meson.current_build_dir()]
)

ui_test = executable(
    'UiTest',
    'UiTest.vala',
    app_sources,
    config_file,
    dependencies: app_deps,
    vala_args: ['--define', 'TESTS'],
    build_by_default: false
)

test('Window, report flow and investigators', ui_test,
    depends: [test_schemas, feedback],
    env: {
        'GSETTINGS_SCHEMA_DIR': meson.current_build_dir(),
        'FEEDBACK_PROGRAM': feedback.full_path()
    },
    is_parallel: false,
    timeout: 120
)
