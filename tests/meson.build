# Built only for `meson test`
test_deps = [
    accountsservice_dep,
    appstream_dep,
    glib_dep,
    gio_dep,
    gobject_dep,
    gee_dep,
    granite_dep,
    dependency('marble-7'),
    dependency('marble-core-1'),  # for the types in Marble's vapi
    gtk_dep,
    hdy_dep,
    flatpak_dep,
    malcontent_dep,
    json_dep,
    polkit_dep,
    switchboard_dep,
    posix_dep,
]

# Each test runs on a bus of its own
dbus_run_session = find_program('dbus-run-session', required: false)

foreach name : ['backend', 'views', 'family']
    exe = executable(
        'test-' + name,
        name + '.vala', 'common.vala',
        plug_files,
        common_files,
        dependencies: test_deps,
        build_by_default: false,
    )
    if dbus_run_session.found()
        test(name, dbus_run_session, args: ['--', exe], timeout: 60)
    endif
endforeach
