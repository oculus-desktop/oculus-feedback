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
