i18n.merge_file(
    input: 'screentime-limits.policy.in',
    output: gettext_name + '.policy',
    po_dir: meson.source_root() / 'po' / 'extra',
    install: true,
    install_dir: polkit_actiondir
)

i18n.merge_file(
    input: 'screentime-limits.metainfo.xml.in',
    output: gettext_name + '.metainfo.xml',
    po_dir: meson.source_root() / 'po' / 'extra',
    type: 'xml',
    install: true,
    install_dir: datadir / 'metainfo',
)

icon_sizes = ['16', '24', '32', '48', '64']

foreach i : icon_sizes
    install_data(
        'icons' / i + '.svg',
        install_dir: datadir/ 'icons' / 'hicolor' / i + 'x' + i / 'apps',
        rename: gettext_name + '.svg'
    )
    install_data(
        'icons' / i + '.svg',
        install_dir: datadir/ 'icons' / 'hicolor' / i + 'x' + i + '@2' / 'apps',
        rename: gettext_name + '.svg'
    )
endforeach
