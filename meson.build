project(
    'screentime-limits',
    'vala', 'c',
    meson_version: '>= 0.58.0',
    version: '27.0'
)

gettext_name = 'com.oculusdesktop.settings.' + meson.project_name()
gnome = import('gnome')
i18n = import('i18n')

add_project_arguments(
    '-DGETTEXT_PACKAGE="@0@"'.format(gettext_name),
    '-DG_LOG_DOMAIN="@0@"'.format(gettext_name),
    language:'c'
)

add_project_arguments(
    ['--vapidir', join_paths(meson.current_source_dir(), 'vapi')],
    language: 'vala'
)

prefix = get_option('prefix')
datadir = join_paths(prefix, get_option('datadir'))
libdir = join_paths(prefix, get_option('libdir'))

polkit_dep = dependency('polkit-gobject-1')
polkit_actiondir = polkit_dep.get_pkgconfig_variable('actiondir', define_variable: ['prefix', prefix])

glib_dep = dependency('glib-2.0')
gio_dep = dependency('gio-2.0')
gobject_dep = dependency('gobject-2.0')
granite_dep = dependency('granite-7', version: '>= 7.4.0')
gtk_dep = dependency('gtk4')
gee_dep = dependency('gee-0.8')
flatpak_dep = dependency('flatpak')
malcontent_dep = dependency('malcontent-0')
appstream_dep = dependency('appstream', version: '>=1.0')
hdy_dep = dependency('libadwaita-1')
accountsservice_dep = dependency('accountsservice')
json_dep = dependency('json-glib-1.0')
posix_dep = meson.get_compiler('vala').find_library('posix')

subdir('data')
subdir('src')
subdir('tests')
subdir('po')

gnome.post_install(
  gtk_update_icon_cache: true
)
