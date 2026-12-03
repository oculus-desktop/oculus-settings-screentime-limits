common_files_minimal = files(
    'Utils.vala',
)

configuration_data = configuration_data()
configuration_data.set('LOCALEDIR', join_paths(get_option('prefix'), get_option('localedir')))
configuration_data.set('GETTEXT_PACKAGE', gettext_name)

common_files_minimal += configure_file(
    input: 'Constants.vala.in',
    output: '@BASENAME@',
    configuration: configuration_data
)

common_files = common_files_minimal
common_files += files(
)
