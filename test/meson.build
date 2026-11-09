# GIO loads ModuleLockBackend.c, a GSettings backend that creates a GFile while it is built (as
# dconf 51 does), from GIO_EXTRA_MODULES; see GioModuleLockTest.vala
module_lock_backend = shared_module('ilia-module-lock-test', 'ModuleLockBackend.c',
    dependencies: [gio_2_0_dep, gmodule_2_0_dep])
test('GioModuleLock',
    executable('GioModuleLock', 'GioModuleLockTest.vala', ilia_sources,
        dependencies: ilia_deps, vala_args: ilia_vala_args, c_args: ['-DG_SETTINGS_ENABLE_BACKEND']),
    depends: module_lock_backend,
    env: ['GIO_EXTRA_MODULES=' + meson.current_build_dir(),
          'GSETTINGS_BACKEND=ilia-module-lock-test',
          'GIO_USE_VFS=local'],
    timeout: 60)

unit_test_files = [
    'InputSource',
    'Util',
    'I3Ipc',
    'ConfigReply',
    'Launch',
    'Rofication',
    'TextFilter',
    'FileSearch',
    'WindowPage',
    'ConfigParser',
    'KeybindingsPage',
    'WmBindings',
    'HelpPage',
    'KeyListenerGuard',
    'PageFile',
    'InputGrab',
    'QuickPanels',
    'ResidentMode'
]

foreach name : unit_test_files
    test(name, executable(name, name + 'Test.vala', ilia_sources, dependencies: ilia_deps, vala_args: ilia_vala_args),
         env: ['ILIA_TEST_DATA=' + meson.current_source_dir() / 'data'])
endforeach

# Also evaluates expressions with the helper program
if with_calculator
    test('Calculator', executable('Calculator', 'CalculatorTest.vala', ilia_sources, dependencies: ilia_deps, vala_args: ilia_vala_args),
        args: [calculator_helper.full_path()])
endif
