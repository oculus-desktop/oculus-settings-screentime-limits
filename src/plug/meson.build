plug_files = files(
    'MainView.vala',
    'Plug.vala',
    'Family.vala',
    'RemoteScreen.vala',
    'Backend.vala',
    'Views/AppsView.vala',
    'Views/TimeLimitView.vala',
    'Views/UsageView.vala',
    'Views/InternetView.vala',
    'Views/AiView.vala',
    'Widgets/ControlPage.vala',
    'Widgets/FamilyPage.vala',
    'Widgets/Requests.vala',
    'Widgets/AppChooser.vala',
    'Widgets/AppRow.vala'
)

switchboard_dep = dependency('switchboard-3')
switchboard_plugsdir = switchboard_dep.get_pkgconfig_variable('plugsdir', define_variable: ['libdir', libdir])

shared_module(
    meson.project_name(),
    plug_files,
    common_files,
    dependencies: [
        accountsservice_dep,
        appstream_dep,
        glib_dep,
        gio_dep,
        gobject_dep,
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
        posix_dep
    ],
    install: true,
    install_dir : join_paths(switchboard_plugsdir, 'system')
)
