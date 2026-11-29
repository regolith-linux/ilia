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
    'NewDesktopEntry',
    'AddAppHelpers',
    'IconSearch'
]

foreach name : unit_test_files
    test(name, executable(name, name + 'Test.vala', ilia_sources, dependencies: ilia_deps))
endforeach