report_url_test = executable(
    'ReportUrlTest',
    'ReportUrlTest.vala',
    meson.project_source_root() / 'src' / 'ReportUrl.vala',
    dependencies: [dependency('glib-2.0'), dependency('gobject-2.0')],
    install: false
)

test('Report URL routing', report_url_test)
