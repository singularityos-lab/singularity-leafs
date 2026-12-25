project('singularity-leafs', 'c',
  version: '0.1.0',
  meson_version: '>= 0.59.0'
)

i18n = import('i18n')
add_project_arguments('-DGETTEXT_PACKAGE="singularity-leafs"', language: 'c')
subdir('po')

app_id = 'dev.sinty.leafs'
app_name = 'Leafs'
icon_src = 'data/icons/dev.sinty.leafs.svg'
develop_vala_args = []
if get_option('develop')
  app_id = 'dev.sinty.leafs-devel'
  app_name = 'Leafs (Devel)'
  icon_src = 'data/icons/dev.sinty.leafs-devel.svg'
  develop_vala_args = ['--define=DEVEL']
endif

foundation_binary = get_option('foundation_binary')

if get_option('legacy_vala')
  add_languages('vala', native: false)

  gnome = import('gnome')

  gtk_dep            = dependency('sit-1')
  gee_dep            = dependency('gee-0.8')
  vte_dep            = dependency('vte-2.91-gtk4')
  json_dep           = dependency('json-glib-1.0')

  libsingularity_dep = dependency('singularity-1.0',
    fallback: ['libsingularity', 'libsingularity_dep']
  )

  if not meson.is_subproject() and libsingularity_dep.type_name() == 'internal'
    libsingularity_vapi_dir = join_paths(meson.project_build_root(), 'subprojects', 'libsingularity')
    add_project_arguments(['--vapidir=' + libsingularity_vapi_dir], language: 'vala')
  endif

  subdir('ui')

  resources = gnome.compile_resources(
    'singularity-leafs-resources',
    'resources/dev.sinty.leafs.gresource.xml',
    source_dir: [meson.current_source_dir(), meson.current_build_dir()],
    dependencies: main_ui
  )

  executable('singularity-leafs',
    [
      'legacy/src/main.vala',
      'legacy/src/ssh_session.vala',
      'legacy/src/ssh_dialog.vala',
      'legacy/src/leaf_pane.vala',
      'legacy/src/leaf_terminal.vala',
      'legacy/src/leaf_screen.vala',
      'legacy/src/leaf_cell.vala',
      'legacy/src/leaf_layout.vala',
      'legacy/src/bloom.vala',
      'legacy/src/host_shell.vala',
      'legacy/src/bloom_dialog.vala',
      'legacy/src/window.vala',
      'legacy/src/app.vala',
      'legacy/src/agent_intents.vala',
      'legacy/src/search_provider.vala',
      'legacy/src/cheatsheet.vala',
      'legacy/src/cheatsheet_panel.vala',
      resources,
    ],
    dependencies: [gtk_dep, gee_dep, vte_dep, json_dep, libsingularity_dep,
                   meson.get_compiler('c').find_library('m', required: true)],
    vala_args: ['--pkg=posix'] + develop_vala_args,
    install: true,
    install_rpath: get_option('prefix') / get_option('libdir')
  )

  cheatsheet_test = executable('cheatsheet-test',
    ['legacy/tests/cheatsheet_test.vala', 'legacy/src/cheatsheet.vala'],
    dependencies: [dependency('glib-2.0'), dependency('gobject-2.0'), dependency('gio-2.0'), gee_dep],
  )
  test('cheatsheet', cheatsheet_test, args: [meson.current_source_dir() / 'data' / 'cheatsheet' / 'commands.md'])

  leaf_layout_test = executable('leaf-layout-test',
    ['legacy/tests/leaf_layout_test.vala', 'legacy/src/leaf_layout.vala'],
    dependencies: [gtk_dep, json_dep, libsingularity_dep],
  )
  test('leaf-layout', leaf_layout_test)
  host_shell_test = executable('host-shell-test',
    ['legacy/tests/host_shell_test.vala', 'legacy/src/host_shell.vala'],
    dependencies: [dependency('glib-2.0'), dependency('gobject-2.0'), gtk_dep, vte_dep],
  )
  test('host-shell', host_shell_test)
elif foundation_binary == ''
  build_env = environment()
  if get_option('develop')
    build_env.prepend('CPATH', meson.current_source_dir() / 'data' / 'develop')
  endif
  foundationc = find_program('foundationc')
  run_command('foundation', 'package', 'prepare', meson.current_source_dir() / 'singularity-leafs', check: true)
  custom_target('singularity-leafs',
    output: 'singularity-leafs',
    command: [foundationc, 'build', meson.current_source_dir() / 'singularity-leafs',
              '--backend', 'llvm', '-o', '@OUTPUT@'],
    env: build_env,
    build_always_stale: true,
    build_by_default: true,
    install: true,
    install_dir: get_option('bindir')
  )
else
  install_data(foundation_binary,
    rename: 'singularity-leafs',
    install_mode: 'rwxr-xr-x',
    install_dir: get_option('bindir')
  )
endif

install_data('data/cheatsheet/commands.md',
  install_dir: get_option('datadir') / 'singularity-leafs'
)

install_data('resources/icons/leaf-tile-drag-symbolic.svg',
  install_dir: get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'actions'
)

install_data('data/cheatsheet/NOTICE',
  install_dir: get_option('datadir') / 'doc' / 'singularity-leafs'
)

desktop_conf = configuration_data()
desktop_conf.set('APP_ID', app_id)
desktop_conf.set('NAME', app_name)
configure_file(
  input: 'data/leafs.desktop.in',
  output: app_id + '.desktop',
  configuration: desktop_conf,
  install: true,
  install_dir: get_option('datadir') / 'applications'
)

provider_conf = configuration_data()
provider_conf.set('APP_ID', app_id)
provider_conf.set('OBJECT_PATH', '/' + app_id.replace('.', '/').replace('-', '_'))
provider_conf.set('bindir', get_option('prefix') / get_option('bindir'))
configure_file(
  input: 'data/leafs.search-provider.ini.in',
  output: app_id + '.ini',
  configuration: provider_conf,
  install: true,
  install_dir: get_option('datadir') / 'singularity' / 'search-providers'
)
configure_file(
  input: 'data/leafs.service.in',
  output: app_id + '.service',
  configuration: provider_conf,
  install: true,
  install_dir: get_option('datadir') / 'dbus-1' / 'services'
)

install_data('data/dev.sinty.leafs.gschema.xml',
  install_dir: get_option('datadir') / 'glib-2.0' / 'schemas'
)

install_data('data/dev.sinty.leafs.json',
  install_dir: get_option('datadir') / 'singularity' / 'app-settings'
)

install_data(icon_src,
  rename: app_id + '.svg',
  install_dir: get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'apps'
)

iride = find_program('iride', required: get_option('iride'))
if iride.found() and not get_option('develop')
  custom_target('iride-icon',
    input: 'data/icons/iride/iride.json',
    output: 'dev.sinty.leafs.iride',
    depend_files: files(
      'data/icons/iride/layers/000.svg',
      'data/icons/iride/layers/001.svg',
      'data/icons/iride/layers/002.svg',
      'data/icons/iride/layers/003.svg',
      'data/icons/iride/layers/004.svg',
      'data/icons/iride/layers/005.svg',
      'data/icons/iride/layers/006.svg',
      'data/icons/iride/layers/007.svg',
      'data/icons/iride/layers/008.svg',
    ),
    command: [iride, 'build', meson.current_source_dir() / 'data' / 'icons' / 'iride', '@OUTPUT@'],
    install: true,
    install_dir: get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'apps'
  )
endif

if iride.found() and get_option('develop')
  custom_target('iride-icon-dev-sinty-leafs-devel',
    input: 'data/icons/iride/dev.sinty.leafs-devel/iride.json',
    output: 'dev.sinty.leafs-devel.iride',
    depend_files: files(
      'data/icons/iride/dev.sinty.leafs-devel/layers/000.svg',
      'data/icons/iride/dev.sinty.leafs-devel/layers/001.svg',
      'data/icons/iride/dev.sinty.leafs-devel/layers/002.svg',
      'data/icons/iride/dev.sinty.leafs-devel/layers/003.svg',
      'data/icons/iride/dev.sinty.leafs-devel/layers/004.svg',
      'data/icons/iride/dev.sinty.leafs-devel/layers/005.svg',
      'data/icons/iride/dev.sinty.leafs-devel/layers/006.svg',
      'data/icons/iride/dev.sinty.leafs-devel/layers/007.svg',
      'data/icons/iride/dev.sinty.leafs-devel/layers/008.svg',
    ),
    command: [iride, 'build', meson.current_source_dir() / 'data' / 'icons' / 'iride' / 'dev.sinty.leafs-devel', '@OUTPUT@'],
    install: true,
    install_dir: get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'apps'
  )
endif

install_subdir('guide/C',
  install_dir: get_option('datadir') / 'singularity' / 'help'
)
