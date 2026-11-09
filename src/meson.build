cfg_ilia = configuration_data()
cfg_ilia.set('DATADIR', join_paths(get_option('prefix'),get_option('datadir')))
cfg_ilia.set('PKGDATADIR', join_paths(get_option('prefix'),get_option('datadir'),'ilia'))
cfg_ilia.set('GETTEXT_PACKAGE', 'ilia')
cfg_ilia.set('RELEASE_NAME', 'ilia')
cfg_ilia.set('PREFIX', get_option('prefix'))
cfg_ilia.set('VERSION', '0.19')
cfg_ilia.set('TESTSRCDIR', meson.project_source_root())
cfg_ilia.set('SPARQL_LIBDIR', sparql_libdir)
cfg_ilia.set('PKGLIBEXECDIR', join_paths(get_option('prefix'),get_option('libexecdir'),'ilia'))

cfgfile_1 = configure_file(
	input: 'Config.vala.base',
	output: 'Config.vala',
	configuration: cfg_ilia)

ilia_deps = [gio_unix_2_0_dep]
ilia_deps += [json_glib_1_0_dep]
ilia_deps += [gmodule_2_0_dep]
ilia_deps += [atk_dep]
ilia_deps += [cairo_gobject_dep]
ilia_deps += [gdk_3_0_dep]
ilia_deps += [gdk_pixbuf_2_0_dep]
ilia_deps += [gee_0_8_dep]
ilia_deps += [gio_2_0_dep]
ilia_deps += [glib_2_0_dep]
ilia_deps += [gobject_2_0_dep]
ilia_deps += [gtk_3_0_dep]
ilia_deps += [pango_dep]
ilia_deps += [x11_dep]
ilia_deps += [gdk_x11_dep]
ilia_deps += [xtst_dep]
ilia_deps += [gtk_layer_shell_dep]
ilia_sources = [cfgfile_1]
ilia_sources += files([
    'ModuleApi.vala',
    'DialogWindow.vala',
    'Application.vala',
    'KeyListenerGuard.vala',
    'atk-util-class.vapi',
    'xresource.vapi',
    'IconLoader.vala',
    'InputSourceSwitcher.vala',
    'Util.vala',
    'WmKeys.vala',
    'apps/AppLauncher.vala',
    'apps/DesktopAppPage.vala',
    'apps/SwitcherooGpus.vala',
    'help/HelpPage.vala',
    'commands/CommandPage.vala',
    'keybindings/ConfigParser.vala',
    'keybindings/I3Ipc.vala',
    'keybindings/KeybindingsPage.vala',
    'keybindings/WmBindings.vala',
    'notifications/RoficationClient.vala',
    'notifications/RoficationPage.vala',
    'pagefiles/PageFile.vala',
    'pagefiles/PageFileAppsPage.vala',
    'pagefiles/PageFilePage.vala',
    'pagefiles/PageFileTextPage.vala',
    'textlist/TextFilter.vala',
    'textlist/TextListPage.vala',
    'tracker/FileSearch.vala',
    'tracker/SparqlLibrary.vala',
    'tracker/TrackerPage.vala',
    'windows/WindowPage.vala',
    ])
if with_calculator
    ilia_sources += files([
        'calculator/Calculator.vala',
        'calculator/CalculatorPage.vala',
        'calculator/ClipboardHolder.vala',
        ])
    calculator_helper = executable('ilia-calculator', 'calculator/ilia-calculator.cc',
        dependencies: [qalculate_dep],
        install: true,
        install_dir: join_paths(get_option('libexecdir'),'ilia'))
endif
    
ilia_link_args = ['-rdynamic']

executable('ilia',ilia_sources + files(['Main.vala']),
    dependencies: ilia_deps,
    link_args: ilia_link_args,
    install: true)

