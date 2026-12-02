using GLib;

// Tests for how desktop entries are turned into the command that is launched.
// The fixtures live in a private XDG_DATA_HOME and PATH is pointed at fake
// executables, so no app is actually started.

string fixture_dir;
string bin_with_terminal;
string bin_without_terminal;
string bin_apps_only;
string bin_xdg_configured;
string bin_xdg_unconfigured;
string bin_xdg_old;
string snap_bin;

void write_executable(string dir, string name) {
    var path = Path.build_filename(dir, name);
    try {
        FileUtils.set_contents(path, "#!/bin/sh\nexit 0\n");
    } catch (FileError e) {
        error("%s", e.message);
    }
    FileUtils.chmod(path, 0755);
}

void write_script(string dir, string name, string script) {
    var path = Path.build_filename(dir, name);
    try {
        FileUtils.set_contents(path, script);
    } catch (FileError e) {
        error("%s", e.message);
    }
    FileUtils.chmod(path, 0755);
}

void write_desktop_file(string name, string contents) {
    try {
        FileUtils.set_contents(Path.build_filename(fixture_dir, "applications", name), contents);
    } catch (FileError e) {
        error("%s", e.message);
    }
}

void setup_fixtures() {
    try {
        fixture_dir = DirUtils.make_tmp("ilia-launch-test-XXXXXX");
    } catch (FileError e) {
        error("%s", e.message);
    }
    DirUtils.create_with_parents(Path.build_filename(fixture_dir, "applications"), 0755);
    write_desktop_file("zzterm.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zzterm\nTerminal=true\nExec=ranger\n");
    write_desktop_file("zzgui.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zzgui\nExec=zzgui --new-window %U\n");
    write_desktop_file("zzargs.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zzargs\nTerminal=true\nExec=htop --sort-key PERCENT_MEM\n");
    write_desktop_file("zzcodes.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zz Codes\nName[de]=Zz Kodes\nIcon=zz icon\n"
                       + "Exec=zzgui %c --class=%c %i %k %% 100%%c %f %d %D %n %N %v %m end\n");
    write_desktop_file("zzliteral.desktop",
                       "[Desktop Entry]\nType=Application\nName=It's \"$HOME\" `x` \\\\ %k\n"
                       + "Exec=zzgui %c %i\n");
    write_desktop_file("zzquotes.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zzquotes\n"
                       + "Exec=zzgui \"two words\" \"a\\\\\"b\" \\\\$HOME a\\sb\n");
    write_desktop_file("zzpath.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zzpath\nPath=/some dir\nExec=zzgui\n");
    write_desktop_file("org.example.Zz-App.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zz App\nDBusActivatable=true\nExec=zzgui\n");
    write_desktop_file("zzdbus.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zzdbus\nDBusActivatable=true\nExec=zzgui\n");
    write_desktop_file("zzgpu.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zzgpu\nPrefersNonDefaultGPU=true\nExec=zzgui\n");
    write_desktop_file("zzkde.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zzkde\nPrefersNonDefaultGPU=false\n"
                       + "X-KDE-RunOnDiscreteGpu=true\nExec=zzgui\n");
    write_desktop_file("zznogpu.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zznogpu\nPrefersNonDefaultGPU=false\nExec=zzgui\n");
    write_desktop_file("org.example.ZzNoExec.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zz No Exec\nDBusActivatable=true\n");

    // Actions: valid ones, listed twice, unknown, unnamed, without a command, and a group the Actions key omits
    write_desktop_file("zzactions.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zzactions\nName[fr]=Zzactions FR\nIcon=zz-icon\n"
                       + "Exec=zzgui %U\nActions=new-window;missing;;unnamed;no-exec;blank-exec;new-window;private;\n\n"
                       + "[Desktop Action new-window]\nName=New Window\nName[fr]=Nouvelle fenêtre\nExec=zzgui --new-window %U\n\n"
                       + "[Desktop Action unnamed]\nExec=zzgui --unnamed\n\n"
                       + "[Desktop Action no-exec]\nName=No Exec\n\n"
                       + "[Desktop Action blank-exec]\nName=Blank Exec\nExec= \n\n"
                       + "[Desktop Action private]\nName=New Private Window\nIcon=zz-private\n"
                       + "Exec=zzgui --private --class=%c %i %k 100%% \"two words\" \"a\\\\\"b\" %F %u %d %Z\n\n"
                       + "[Desktop Action unlisted]\nName=Unlisted\nExec=zzgui --unlisted\n");
    write_desktop_file("zzquoted.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zz \"quoted\" app's\nExec=zzgui\n");
    write_desktop_file("zztermactions.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zztermactions\nTerminal=true\nExec=ranger\n"
                       + "Actions=home;\n\n[Desktop Action home]\nName=Home\nExec=ranger ~\n");
    // Started over the bus: actions need no command. The second ID is no valid bus name, so
    // that entry is started from its commands, as GLib does
    write_desktop_file("org.example.ZzBus.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zzbus\nDBusActivatable=true\nExec=zzgui\n"
                       + "Actions=new-window;\n\n[Desktop Action new-window]\nName=New Window\n");
    write_desktop_file("zznobus.desktop",
                       "[Desktop Entry]\nType=Application\nName=Zznobus\nDBusActivatable=true\nExec=zzgui\n"
                       + "Actions=bus-only;with-exec;\n\n[Desktop Action bus-only]\nName=Bus Only\n\n"
                       + "[Desktop Action with-exec]\nName=With Exec\nExec=zzgui --with-exec\n");

    // The real desktop file of the Firefox snap, as snapd installs it. GIO ignores an entry whose
    // Exec program is missing, so /snap/bin/firefox is pointed at a stand-in; nothing else changes
    snap_bin = Path.build_filename(fixture_dir, "snap-bin");
    DirUtils.create(snap_bin, 0755);
    write_executable(snap_bin, "firefox");
    try {
        string snap_firefox;
        FileUtils.get_contents(Path.build_filename(Environment.get_variable("ILIA_TEST_DATA"), "firefox_firefox.desktop"),
                               out snap_firefox);
        write_desktop_file("firefox_firefox.desktop", snap_firefox.replace("/snap/bin/firefox", snap_bin + "/firefox"));
    } catch (FileError e) {
        error("%s", e.message);
    }

    // PATH variants: with systemd-run and x-terminal-emulator, with systemd-run only,
    // and with neither; with x-terminal-emulator and an xdg-terminal-exec that has a
    // terminal to offer, none, or one too old for --print-id. GIO ignores entries whose
    // Exec program is not in PATH.
    bin_with_terminal = Path.build_filename(fixture_dir, "bin1");
    bin_without_terminal = Path.build_filename(fixture_dir, "bin2");
    bin_apps_only = Path.build_filename(fixture_dir, "bin3");
    bin_xdg_configured = Path.build_filename(fixture_dir, "bin4");
    bin_xdg_unconfigured = Path.build_filename(fixture_dir, "bin5");
    bin_xdg_old = Path.build_filename(fixture_dir, "bin6");
    foreach (var dir in new string[] { bin_with_terminal, bin_without_terminal, bin_apps_only,
                                       bin_xdg_configured, bin_xdg_unconfigured, bin_xdg_old }) {
        DirUtils.create(dir, 0755);
        foreach (var app in new string[] { "ranger", "htop", "zzgui" })
            write_executable(dir, app);
    }
    write_executable(bin_with_terminal, "systemd-run");
    write_executable(bin_with_terminal, "x-terminal-emulator");
    write_executable(bin_without_terminal, "systemd-run");
    foreach (var dir in new string[] { bin_xdg_configured, bin_xdg_unconfigured, bin_xdg_old })
        write_executable(dir, "x-terminal-emulator");
    // xdg-terminal-exec --print-id fails when it has no terminal to offer
    write_script(bin_xdg_configured, "xdg-terminal-exec",
                 "#!/bin/sh\n[ \"$1\" = --print-id ] && echo zzterm.desktop\nexit 0\n");
    write_script(bin_xdg_unconfigured, "xdg-terminal-exec", "#!/bin/sh\nexit 1\n");
    // An old xdg-terminal-exec without --print-id runs it in a terminal, which needs a display
    write_script(bin_xdg_old, "xdg-terminal-exec", "#!/bin/sh\n[ -n \"$DISPLAY$WAYLAND_DISPLAY\" ]\n");
    write_script(bin_apps_only, "zznoexec", "#!/bin/sh\nexit 0\n");
    FileUtils.chmod(Path.build_filename(bin_apps_only, "zznoexec"), 0644);

    // Must be set before GIO first scans the application directories
    Environment.set_variable("XDG_DATA_HOME", fixture_dir, true);
    Environment.set_variable("XDG_DATA_DIRS", fixture_dir, true);
}

DesktopAppInfo app_info_for(string desktop_id, string path) {
    Environment.set_variable("PATH", path, true);
    var app_info = new DesktopAppInfo(desktop_id);
    assert (app_info != null);
    return app_info;
}

string[] launch_argv_for(string desktop_id, string path) {
    try {
        var app_info = app_info_for(desktop_id, path);
        return Ilia.get_desktop_launch_argv(app_info, app_info.get_commandline(), Ilia.get_terminal_argv());
    } catch (Error e) {
        error("%s", e.message);
    }
}

string[] exec_argv_for(string desktop_id) {
    try {
        var app_info = app_info_for(desktop_id, bin_apps_only);
        return Ilia.expand_exec_field_codes(app_info, app_info.get_commandline());
    } catch (Error e) {
        error("%s", e.message);
    }
}

// The command after "systemd-run --user --scope --unit <unit>"
string[] scoped_command(string[] argv, string desktop_id) {
    assert (argv.length > 5);
    assert (argv[0] == "systemd-run");
    assert (argv[1] == "--user");
    assert (argv[2] == "--scope");
    assert (argv[3] == "--unit");
    assert (argv[4].has_prefix("run_ilia_" + Ilia.systemd_escape(desktop_id) + "_"));
    assert (argv[4].has_suffix(".scope"));
    return argv[5 : argv.length];
}

void assert_argv(string[] argv, string[] expected) {
    if (string.joinv("\n", argv) != string.joinv("\n", expected) || argv.length != expected.length)
        error("argv [%s], expected [%s]", string.joinv("|", argv), string.joinv("|", expected));
}

// ilia#92: a Terminal=true entry runs in a terminal, and the terminal is inside the scope
void test_terminal_app_in_scope() {
    assert_argv(scoped_command(launch_argv_for("zzterm.desktop", bin_with_terminal), "zzterm.desktop"),
                { "x-terminal-emulator", "-e", "ranger" });
    assert_argv(scoped_command(launch_argv_for("zzargs.desktop", bin_with_terminal), "zzargs.desktop"),
                { "x-terminal-emulator", "-e", "htop", "--sort-key", "PERCENT_MEM" });
}

// GUI apps run in the scope directly, with no files for %U
void test_gui_app_in_scope() {
    assert_argv(scoped_command(launch_argv_for("zzgui.desktop", bin_with_terminal), "zzgui.desktop"),
                { "zzgui", "--new-window" });
}

// Without systemd-run the command is started directly, in the terminal for Terminal=true
void test_app_without_systemd_run() {
    Environment.set_variable("TERMINAL", "htop", true);
    assert_argv(launch_argv_for("zzterm.desktop", bin_apps_only),
                { Path.build_filename(bin_apps_only, "htop"), "-e", "ranger" });
    Environment.unset_variable("TERMINAL");
    assert_argv(launch_argv_for("zzterm.desktop", bin_xdg_configured), { "xdg-terminal-exec", "ranger" });
    assert_argv(launch_argv_for("zzgui.desktop", bin_apps_only), { "zzgui", "--new-window" });
}

// The terminal is the one TERMINAL names, else the one xdg-terminal-exec offers, else
// x-terminal-emulator; else there is none, and GLib is left to pick one. (Without a
// display there is no terminal from the session.)
void test_terminal_order() {
    Environment.set_variable("PATH", bin_xdg_configured, true);
    Environment.set_variable("TERMINAL", "htop", true);
    assert_argv(Ilia.get_terminal_argv(), { Path.build_filename(bin_xdg_configured, "htop"), "-e" });
    Environment.set_variable("TERMINAL", Path.build_filename(bin_apps_only, "ranger"), true);
    assert_argv(Ilia.get_terminal_argv(), { Path.build_filename(bin_apps_only, "ranger"), "-e" });
    Environment.unset_variable("TERMINAL");
    assert_argv(Ilia.get_terminal_argv(), { "xdg-terminal-exec" });

    // xdg-terminal-exec with no terminal to offer is passed over
    Environment.set_variable("PATH", bin_xdg_unconfigured, true);
    assert_argv(Ilia.get_terminal_argv(), { "x-terminal-emulator", "-e" });
    Environment.set_variable("PATH", bin_with_terminal, true);
    assert_argv(Ilia.get_terminal_argv(), { "x-terminal-emulator", "-e" });

    // So is one too old to know --print-id: it is asked without a display, so the
    // terminal it would open to run "--print-id" cannot show up
    Environment.set_variable("PATH", bin_xdg_old, true);
    Environment.set_variable("DISPLAY", ":99", true);
    Environment.set_variable("WAYLAND_DISPLAY", "wayland-99", true);
    assert_argv(Ilia.get_terminal_argv_for(null), { "x-terminal-emulator", "-e" });
    Environment.unset_variable("DISPLAY");
    Environment.unset_variable("WAYLAND_DISPLAY");

    Environment.set_variable("PATH", bin_without_terminal, true);
    assert (Ilia.get_terminal_argv() == null);
}

// The terminal the session opens (wm.program.terminal) comes after TERMINAL, and before
// xdg-terminal-exec and x-terminal-emulator; one that names no executable file is ignored
void test_session_terminal_order() {
    Environment.set_variable("PATH", bin_xdg_configured, true);
    Environment.set_variable("TERMINAL", "htop", true);
    assert_argv(Ilia.get_terminal_argv_for("ranger"), { Path.build_filename(bin_xdg_configured, "htop"), "-e" });
    Environment.unset_variable("TERMINAL");
    assert_argv(Ilia.get_terminal_argv_for("ranger"), { Path.build_filename(bin_xdg_configured, "ranger"), "-e" });
    assert_argv(Ilia.get_terminal_argv_for(Path.build_filename(bin_apps_only, "zzgui")),
                { Path.build_filename(bin_apps_only, "zzgui"), "-e" });
    Environment.set_variable("TERMINAL", "zzabsent", true);
    assert_argv(Ilia.get_terminal_argv_for("ranger"), { Path.build_filename(bin_xdg_configured, "ranger"), "-e" });
    Environment.unset_variable("TERMINAL");

    foreach (var value in new string[] { "", "zzabsent", "ranger -e", bin_apps_only, "bin3/htop",
                                         Path.build_filename(bin_apps_only, "zznoexec") }) {
        assert_argv(Ilia.get_terminal_argv_for(value), { "xdg-terminal-exec" });
    }
    assert_argv(Ilia.get_terminal_argv_for(null), { "xdg-terminal-exec" });

    Environment.set_variable("PATH", bin_with_terminal, true);
    assert_argv(Ilia.get_terminal_argv_for("ranger"), { Path.build_filename(bin_with_terminal, "ranger"), "-e" });
    assert_argv(Ilia.get_terminal_argv_for("zzabsent"), { "x-terminal-emulator", "-e" });
}

// A TERMINAL that names no executable file is ignored as a whole
void test_terminal_variable_ignored() {
    Environment.set_variable("PATH", bin_apps_only, true);
    foreach (var value in new string[] { "", "zzabsent", "htop -e", Path.build_filename(bin_apps_only, "htop") + " -e",
                                         "zznoexec", Path.build_filename(bin_apps_only, "zznoexec"),
                                         bin_apps_only, "bin3/htop" }) {
        Environment.set_variable("TERMINAL", value, true);
        if (Ilia.get_terminal_from_environment() != null)
            error("TERMINAL=%s was taken", value);
        assert (Ilia.get_terminal_argv() == null);
    }
    Environment.unset_variable("TERMINAL");
}

// Field codes, with the name in the user's language
void test_field_codes() {
    var filename = Path.build_filename(fixture_dir, "applications", "zzcodes.desktop");
    string[] expected = { "zzgui", "Zz Codes", "--class=Zz Codes", "--icon", "zz icon", filename, "%", "100%c", "end" };
    assert_argv(exec_argv_for("zzcodes.desktop"), expected);

    Environment.set_variable("LANGUAGE", "de", true);
    expected[1] = "Zz Kodes";
    expected[2] = "--class=Zz Kodes";
    assert_argv(exec_argv_for("zzcodes.desktop"), expected);
    Environment.unset_variable("LANGUAGE");

    // %i expands to nothing without an icon
    assert_argv(exec_argv_for("zzgui.desktop"), { "zzgui", "--new-window" });
}

// Expanded values are taken literally, whatever characters they hold
void test_literal_values() {
    assert_argv(exec_argv_for("zzliteral.desktop"), { "zzgui", "It's \"$HOME\" `x` \\ %k" });
}

// Quoting and escapes in the Exec key; the key file turns \s into a space before the command is split
void test_quoting() {
    assert_argv(exec_argv_for("zzquotes.desktop"), { "zzgui", "two words", "a\"b", "$HOME", "a", "b" });
}

// The Path key gives the working directory
void test_working_directory() {
    assert (Ilia.get_desktop_working_directory(app_info_for("zzpath.desktop", bin_apps_only)) == "/some dir");
    assert (Ilia.get_desktop_working_directory(app_info_for("zzgui.desktop", bin_apps_only)) == null);
}

// DBusActivatable entries are activated at the name and path their ID gives
void test_dbus_activation() {
    var bus_name = Ilia.get_dbus_activation_name(app_info_for("org.example.Zz-App.desktop", bin_apps_only));
    assert (bus_name == "org.example.Zz-App");
    assert (Ilia.get_dbus_activation_path(bus_name) == "/org/example/Zz_App");

    // Not activatable, or no valid bus name
    assert (Ilia.get_dbus_activation_name(app_info_for("zzgui.desktop", bin_apps_only)) == null);
    assert (Ilia.get_dbus_activation_name(app_info_for("zzdbus.desktop", bin_apps_only)) == null);
}

// PrefersNonDefaultGPU and X-KDE-RunOnDiscreteGpu both ask for the other GPU
void test_prefers_non_default_gpu() {
    assert (Ilia.prefers_non_default_gpu(app_info_for("zzgpu.desktop", bin_apps_only)));
    assert (Ilia.prefers_non_default_gpu(app_info_for("zzkde.desktop", bin_apps_only)));
    assert (!Ilia.prefers_non_default_gpu(app_info_for("zznogpu.desktop", bin_apps_only)));
    assert (!Ilia.prefers_non_default_gpu(app_info_for("zzgui.desktop", bin_apps_only)));

    assert (Ilia.has_desktop_exec(app_info_for("org.example.Zz-App.desktop", bin_apps_only)));
    assert (!Ilia.has_desktop_exec(app_info_for("org.example.ZzNoExec.desktop", bin_apps_only)));
}

// A GPU as switcheroo-control describes it; null leaves a key out
Variant gpu(bool ? is_default, bool ? discrete, string[] ? environment) {
    var builder = new VariantBuilder(new VariantType("a{sv}"));
    if (is_default != null)
        builder.add("{sv}", "Default", new Variant.boolean(is_default));
    if (discrete != null)
        builder.add("{sv}", "Discrete", new Variant.boolean(discrete));
    if (environment != null)
        builder.add("{sv}", "Environment", new Variant.strv(environment));
    return builder.end();
}

string gpu_environment_of(Variant[] gpus) {
    var list = new Variant.array(new VariantType("a{sv}"), gpus);
    return string.joinv("|", Ilia.other_gpu_environment(list));
}

// The other GPU: discrete and not the default, else discrete, else not the default;
// GPUs without an Environment are passed over, an empty one gives no variables
void test_other_gpu_environment() {
    assert (Ilia.other_gpu_environment(null).length == 0);
    assert (gpu_environment_of({}) == "");
    assert (gpu_environment_of({ gpu(true, false, { "DRI_PRIME", "0" }), gpu(false, true, { "DRI_PRIME", "1" }) })
            == "DRI_PRIME|1");
    assert (gpu_environment_of({ gpu(true, true, { "A", "x" }), gpu(false, false, { "A", "y" }),
                                 gpu(false, true, { "A", "z" }) }) == "A|z");
    assert (gpu_environment_of({ gpu(true, true, { "A", "x" }), gpu(false, false, { "A", "y" }) }) == "A|x");
    assert (gpu_environment_of({ gpu(true, null, { "A", "d" }), gpu(null, null, { "A", "n" }) }) == "A|n");
    assert (gpu_environment_of({ gpu(false, true, null), gpu(true, true, { "A", "next" }) }) == "A|next");
    assert (gpu_environment_of({ gpu(true, true, null), gpu(false, false, { "A", "third" }) }) == "A|third");
    assert (gpu_environment_of({ gpu(true, false, { "A", "default" }) }) == "");
    assert (gpu_environment_of({ gpu(false, true, {}), gpu(true, true, { "A", "later" }) }) == "");
    assert (gpu_environment_of({ gpu(false, true, { "A", "1", "B" }) }) == "A|1");
    assert (gpu_environment_of({ gpu(false, true, { "A", "a b=c $HOME 'q'" }) }) == "A|a b=c $HOME 'q'");
}

// The variables are added to the environment, replacing those of the same name
void test_environ_with_variables() {
    string[] envp = { "KEEP=1", "DRI_PRIME=0" };
    envp = Ilia.environ_with_variables(envp, { "DRI_PRIME", "1", "NEW", "a=b", "BAD=NAME", "x" });
    assert (Environ.get_variable(envp, "KEEP") == "1");
    assert (Environ.get_variable(envp, "DRI_PRIME") == "1");
    assert (Environ.get_variable(envp, "NEW") == "a=b");
    assert (envp.length == 3);
}

// A PropertiesChanged signal's parameters
Variant properties_changed(string interface_name, Variant changed, string[] invalidated) {
    return new Variant.tuple({ new Variant.string(interface_name), changed, new Variant.strv(invalidated) });
}

Variant properties_dict(bool ? has_dual_gpu, Variant[] ? gpus) {
    var builder = new VariantBuilder(new VariantType("a{sv}"));
    if (has_dual_gpu != null)
        builder.add("{sv}", "HasDualGpu", new Variant.boolean(has_dual_gpu));
    if (gpus != null)
        builder.add("{sv}", "GPUs", new Variant.array(new VariantType("a{sv}"), gpus));
    return builder.end();
}

const string SWITCHEROO = "net.hadess.SwitcherooControl";

// The GPU information starts unknown, is filled in by a read, and follows PropertiesChanged:
// values sent with the signal are taken, invalidated-only properties become unknown and are
// returned to be read again, and a read started before a newer change does not undo it
void test_gpu_state() {
    string[] both = { "HasDualGpu", "GPUs" };
    var state = new Ilia.GpuState();
    assert (state.has_dual_gpu == null);
    assert (state.other_gpu_env.length == 0);

    state.apply_read(properties_dict(true, { gpu(true, false, { "A", "0" }), gpu(false, true, { "A", "1" }) }),
                     both, state.serials_of(both));
    assert (state.has_dual_gpu == true);
    assert (string.joinv("|", state.other_gpu_env) == "A|1");

    // New values in the signal
    string[] to_read = state.properties_changed(
        properties_changed(SWITCHEROO, properties_dict(null, { gpu(false, true, { "B", "2" }) }), {}), SWITCHEROO);
    assert (to_read.length == 0);
    assert (string.joinv("|", state.other_gpu_env) == "B|2");
    assert (state.has_dual_gpu == true);
    to_read = state.properties_changed(properties_changed(SWITCHEROO, properties_dict(false, null), {}), SWITCHEROO);
    assert (to_read.length == 0);
    assert (state.has_dual_gpu == false);

    // Another interface changes nothing
    to_read = state.properties_changed(properties_changed("org.example.Other", properties_dict(true, {}), { "GPUs" }),
                                       SWITCHEROO);
    assert (to_read.length == 0);
    assert (state.has_dual_gpu == false);
    assert (string.joinv("|", state.other_gpu_env) == "B|2");

    // Invalidated only: unknown until read again; other names are ignored
    to_read = state.properties_changed(properties_changed(SWITCHEROO, properties_dict(null, null),
                                                          { "NumGPUs", "GPUs", "HasDualGpu", "GPUs" }), SWITCHEROO);
    assert (string.joinv("|", to_read) == "GPUs|HasDualGpu");
    assert (state.has_dual_gpu == null);
    assert (state.other_gpu_env.length == 0);
    state.apply_read(properties_dict(true, { gpu(false, true, { "C", "3" }) }), to_read, state.serials_of(to_read));
    assert (state.has_dual_gpu == true);
    assert (string.joinv("|", state.other_gpu_env) == "C|3");

    // A property sent with its value as well as invalidated takes the value and is not read again
    to_read = state.properties_changed(properties_changed(SWITCHEROO, properties_dict(false, null), { "HasDualGpu" }),
                                       SWITCHEROO);
    assert (to_read.length == 0);
    assert (state.has_dual_gpu == false);

    // A read started before a newer change leaves the newer value
    string[] gpus_only = { "GPUs" };
    state.properties_changed(properties_changed(SWITCHEROO, properties_dict(null, null), gpus_only), SWITCHEROO);
    var serials = state.serials_of(gpus_only);
    state.properties_changed(properties_changed(SWITCHEROO, properties_dict(null, { gpu(false, true, { "D", "4" }) }), {}),
                             SWITCHEROO);
    state.apply_read(properties_dict(null, { gpu(false, true, { "OLD", "x" }) }), gpus_only, serials);
    assert (string.joinv("|", state.other_gpu_env) == "D|4");

    // A read that does not return a property leaves it unknown
    string[] dual_only = { "HasDualGpu" };
    state.apply_read(properties_dict(null, null), dual_only, state.serials_of(dual_only));
    assert (state.has_dual_gpu == null);
    assert (string.joinv("|", state.other_gpu_env) == "D|4");
}

// Without systemd-run the commands page launches its command line as it is
void test_command_line_without_systemd_run() {
    Environment.set_variable("PATH", bin_apps_only, true);
    try {
        var app_info = AppInfo.create_from_commandline("zzgui --new-window", null, AppInfoCreateFlags.NONE);
        assert (Ilia.get_runner_app_info(app_info) == app_info);
    } catch (Error e) {
        error("%s", e.message);
    }
}

// A command line run in a terminal is scoped after its program, not the terminal
void test_terminal_command_line_in_scope() {
    Environment.set_variable("PATH", bin_with_terminal, true);
    try {
        string command = Shell.quote(Path.build_filename(bin_with_terminal, "zzgui")) + " a\\ b 100%";
        var commandline = Ilia.build_command_line(command, Ilia.get_terminal_argv());
        var app_info = AppInfo.create_from_commandline(commandline, null, AppInfoCreateFlags.NONE);
        string[] argv;
        Shell.parse_argv(Ilia.get_runner_app_info(app_info, Ilia.get_command_program(command)).get_commandline(), out argv);
        string[] scoped = {};
        foreach (var arg in scoped_command(argv, "zzgui"))
            if (arg != "%f")
                scoped += arg;
        assert_argv(scoped, { "x-terminal-emulator", "-e", Path.build_filename(bin_with_terminal, "zzgui"), "a b", "100%%" });
    } catch (Error e) {
        error("%s", e.message);
    }
}

// The terminal and commands pages launch command lines, which have no desktop
// id: the scope is named after the program, with no critical logged
void test_command_line_in_scope() {
    Environment.set_variable("PATH", bin_with_terminal, true);
    try {
        var app_info = AppInfo.create_from_commandline("zzgui --new-window", null, AppInfoCreateFlags.NONE);
        string[] argv;
        Shell.parse_argv(Ilia.get_runner_app_info(app_info).get_commandline(), out argv);
        // GLib adds a %f to each command line it wraps; it expands to nothing at launch
        string[] command = {};
        foreach (var arg in scoped_command(argv, "zzgui"))
            if (arg != "%f")
                command += arg;
        assert_argv(command, { "zzgui", "--new-window" });
    } catch (Error e) {
        error("%s", e.message);
    }
}

string action_ids(Ilia.DesktopAction[] actions) {
    string[] ids = {};
    foreach (var action in actions)
        ids += action.id;
    return string.joinv(",", ids);
}

// ilia#5: the actions of an entry, in the order of its Actions key, each once, and only usable ones
void test_desktop_actions_listed() {
    Environment.set_variable("PATH", bin_with_terminal, true);
    var actions = Ilia.get_desktop_actions(new DesktopAppInfo("zzactions.desktop"));
    assert (action_ids(actions) == "new-window,private");
    assert (actions[0].name == "New Window");
    assert (actions[0].exec == "zzgui --new-window %U");
    assert (actions[1].name == "New Private Window");

    // Entries without actions
    assert (Ilia.get_desktop_actions(new DesktopAppInfo("zzgui.desktop")).length == 0);
}

// The action name in the user's language, the untranslated one otherwise
void test_desktop_action_localized_name() {
    Environment.set_variable("PATH", bin_with_terminal, true);
    var app_info = new DesktopAppInfo("zzactions.desktop");

    Environment.set_variable("LANGUAGE", "fr_CA:de", true);
    assert (Ilia.get_desktop_actions(app_info)[0].name == "Nouvelle fenêtre");
    Environment.set_variable("LANGUAGE", "de", true);
    assert (Ilia.get_desktop_actions(app_info)[0].name == "New Window");
    Environment.unset_variable("LANGUAGE");
}

// Over the bus, an action needs no command; an entry whose ID is no bus name is started from its commands
void test_desktop_actions_bus_activated() {
    Environment.set_variable("PATH", bin_with_terminal, true);
    var bus_app = new DesktopAppInfo("org.example.ZzBus.desktop");
    assert (Ilia.get_dbus_activation_name(bus_app) == "org.example.ZzBus");
    assert (action_ids(Ilia.get_desktop_actions(bus_app)) == "new-window");
    assert (Ilia.get_desktop_actions(bus_app)[0].exec == null);

    var not_bus_app = new DesktopAppInfo("zznobus.desktop");
    assert (Ilia.get_dbus_activation_name(not_bus_app) == null);
    assert (action_ids(Ilia.get_desktop_actions(not_bus_app)) == "with-exec");

    assert (Ilia.get_dbus_activation_name(new DesktopAppInfo("zzgui.desktop")) == null);
    assert (Ilia.get_dbus_activation_path("org.example.Bus-App") == "/org/example/Bus_App");
}

// Field codes, quoting and escapes of an action's command
void test_action_exec_expanded() {
    Environment.set_variable("PATH", bin_with_terminal, true);
    var app_info = new DesktopAppInfo("zzactions.desktop");
    var private_window = Ilia.get_desktop_actions(app_info)[1];
    string[] argv;
    try {
        argv = Ilia.expand_exec_field_codes(app_info, private_window.exec);
    } catch (ShellError e) {
        error("%s", e.message);
    }
    assert (string.joinv("|", argv) == "zzgui|--private|--class=Zzactions|--icon|zz-icon|" + app_info.get_filename()
            + "|100%|two words|a\"b");

    // A value with spaces and quotes stays one literal argument
    try {
        argv = Ilia.expand_exec_field_codes(new DesktopAppInfo("zzquoted.desktop"), "show --name=%c %c %i 50%");
    } catch (ShellError e) {
        error("%s", e.message);
    }
    assert (string.joinv("|", argv) == "show|--name=Zz \"quoted\" app's|Zz \"quoted\" app's|50%");
}

// The action runs in its own scope like the app, in the terminal for Terminal=true, without a scope when there is no systemd-run
void test_action_launch_argv() {
    try {
        Environment.set_variable("PATH", bin_with_terminal, true);
        var argv = Ilia.get_desktop_launch_argv(new DesktopAppInfo("zzactions.desktop"), "zzgui --new-window %U", Ilia.get_terminal_argv());
        assert (argv.length == 7);
        assert (string.joinv("|", argv[0 : 4]) == "systemd-run|--user|--scope|--unit");
        assert (argv[4].has_prefix("run_ilia_zzactions.desktop_") && argv[4].has_suffix(".scope"));
        assert (argv[4].length == "run_ilia_zzactions.desktop_".length + 8 + ".scope".length);
        assert (string.joinv("|", argv[5 : 7]) == "zzgui|--new-window");

        // A new scope name for every launch
        var again = Ilia.get_desktop_launch_argv(new DesktopAppInfo("zzactions.desktop"), "zzgui", Ilia.get_terminal_argv());
        assert (again[4] != argv[4]);

        argv = Ilia.get_desktop_launch_argv(new DesktopAppInfo("zztermactions.desktop"), "ranger ~", Ilia.get_terminal_argv());
        assert (string.joinv("|", argv[5 : argv.length]) == "x-terminal-emulator|-e|ranger|~");

        Environment.set_variable("PATH", bin_apps_only, true);
        Environment.set_variable("TERMINAL", "htop", true);
        argv = Ilia.get_desktop_launch_argv(new DesktopAppInfo("zztermactions.desktop"), "ranger ~", Ilia.get_terminal_argv());
        assert (string.joinv("|", argv) == Path.build_filename(bin_apps_only, "htop") + "|-e|ranger|~");
        Environment.unset_variable("TERMINAL");
        argv = Ilia.get_desktop_launch_argv(new DesktopAppInfo("zzactions.desktop"), "zzgui --new-window %U", Ilia.get_terminal_argv());
        assert (string.joinv("|", argv) == "zzgui|--new-window");
    } catch (ShellError e) {
        error("%s", e.message);
    }
}

// The rows of the apps page that a filter shows for app_info, matched and ranked as the
// page does (see DesktopAppPage.filter_func() and best_listed_action()): the app's row, then
// "> " and the text of each action row listed under it, in the order of the entry; "*" marks
// the row highlighted when the app comes first. Empty when the app is not listed.
string shown_rows(DesktopAppInfo app_info, string filter) {
    var app = Ilia.desktop_app_match(app_info, Ilia.AppField.ALL);
    Ilia.AppMatch[] actions = {};
    string[] names = {};
    foreach (var action in Ilia.get_desktop_actions(app_info)) {
        actions += Ilia.desktop_action_match(app, action);
        names += Ilia.desktop_action_row_name(action);
    }

    // With a colon: the actions whose names hold the words after it, when the words before
    // it list the app. Without one: the actions the words name, see AppMatch.for_action().
    string[] program_words, action_words;
    bool colon = Ilia.split_action_query(filter, out program_words, out action_words);
    var words = colon ? program_words : Ilia.query_words(filter);
    app.rank(words, false);
    bool[] listed = new bool[actions.length];
    bool any_listed = false;
    for (int i = 0; i < actions.length; ++i) {
        actions[i].rank(words, false);
        if (colon)
            listed[i] = (words.length == 0 || app.tier != Ilia.AppTier.NONE) && actions[i].names_action_with(action_words);
        else
            listed[i] = words.length > 0 && actions[i].tier != Ilia.AppTier.NONE;
        any_listed |= listed[i];
    }
    if (!any_listed && (colon || (words.length > 0 && app.tier == Ilia.AppTier.NONE)))
        return "";

    // The best of the app, when the words match it, and the listed actions; with a colon, the first action
    var counts = new HashTable<string, int>(str_hash, str_equal);
    Ilia.AppMatch ? best = !colon && app.tier != Ilia.AppTier.NONE ? app : null;
    int best_index = -1;
    for (int i = 0; i < actions.length; ++i) {
        if (listed[i] && (best == null || (!colon && Ilia.compare_app_matches(actions[i], best, counts) < 0))) {
            best = actions[i];
            best_index = i;
        }
    }

    string[] result = { app_info.get_name() + (best_index < 0 ? "*" : "") };
    for (int i = 0; i < actions.length; ++i) {
        if (listed[i])
            result += "> " + names[i] + (i == best_index ? "*" : "");
    }
    return string.joinv(" | ", result);
}

// ilia#173: the Firefox snap's own desktop file. Its three actions are read in the user's
// language, a filter that names one shows it, and the row that best fits the filter comes first
void test_snap_firefox_actions() {
    Environment.set_variable("PATH", bin_with_terminal, true);
    var firefox = new DesktopAppInfo("firefox_firefox.desktop");
    assert (firefox != null);

    var actions = Ilia.get_desktop_actions(firefox);
    assert (action_ids(actions) == "new-window,new-private-window,open-profile-manager");
    assert (actions[1].name == "New Private Window");
    assert (actions[1].exec == "/snap/bin/firefox --private-window %u".replace("/snap/bin", snap_bin));
    Environment.set_variable("LANGUAGE", "de", true);
    assert (Ilia.get_desktop_actions(firefox)[1].name == "Neues privates Fenster");
    Environment.set_variable("LANGUAGE", "es_ES", true);
    assert (Ilia.get_desktop_actions(firefox)[1].name == "Nueva ventana privada");
    Environment.unset_variable("LANGUAGE");

    // ilia#179: an action row shows the action's own name only; it is listed under its app
    assert (Ilia.desktop_action_row_name(actions[1]) == "New Private Window");

    // The app's name is matched, though its action rows do not show it. "private" is also in
    // the app's comment, "Fast and private browser", but the action ranks above the app.
    assert (shown_rows(firefox, "firefox private") == "Firefox | > New Private Window*");
    assert (shown_rows(firefox, "private") == "Firefox | > New Private Window*");
    assert (shown_rows(firefox, "firefox") == "Firefox*");
    assert (shown_rows(firefox, "") == "Firefox*");
    // Typed without the colon, or as the action name alone, New Window is highlighted before New Private Window
    assert (shown_rows(firefox, "firefox new window") == "Firefox | > New Window* | > New Private Window");
    assert (shown_rows(firefox, "new window") == "Firefox | > New Window* | > New Private Window");
    // With the colon, the actions whose names hold the words after it, in the order of the
    // entry, of the apps the words before it list
    assert (shown_rows(firefox, "Firefox: New Window") == "Firefox | > New Window* | > New Private Window");
    assert (shown_rows(firefox, "fire:") == "Firefox | > New Window* | > New Private Window | > Open Profile Manager");
    assert (shown_rows(firefox, ":priv") == "Firefox | > New Private Window*");
    assert (shown_rows(firefox, "fire:firefox") == "");
    assert (shown_rows(firefox, "chromium:") == "");
    assert (shown_rows(firefox, "firefox new win") == "Firefox | > New Window* | > New Private Window");
    assert (shown_rows(firefox, "firefox new") == "Firefox | > New Window | > New Private Window*");
    assert (shown_rows(firefox, "profile") == "Firefox | > Open Profile Manager*");

    // The private window starts in a scope, without the %u
    try {
        var argv = Ilia.get_desktop_launch_argv(firefox, actions[1].exec, Ilia.get_terminal_argv());
        assert (string.joinv("|", argv[5 : argv.length]) == snap_bin + "/firefox|--private-window");
    } catch (ShellError e) {
        error("%s", e.message);
    }
}

public int main(string[] args) {
    setup_fixtures(); // before Test.init(), which caches the XDG directories
    Environment.unset_variable("LANGUAGE");
    Environment.unset_variable("TERMINAL");
    Environment.set_variable("LC_ALL", "C.UTF-8", true);
    Test.init(ref args);

    Test.add_func("/launch/terminal_app_in_scope", test_terminal_app_in_scope);
    Test.add_func("/launch/gui_app_in_scope", test_gui_app_in_scope);
    Test.add_func("/launch/app_without_systemd_run", test_app_without_systemd_run);
    Test.add_func("/launch/terminal_order", test_terminal_order);
    Test.add_func("/launch/terminal_variable_ignored", test_terminal_variable_ignored);
    Test.add_func("/launch/session_terminal_order", test_session_terminal_order);
    Test.add_func("/launch/field_codes", test_field_codes);
    Test.add_func("/launch/literal_values", test_literal_values);
    Test.add_func("/launch/quoting", test_quoting);
    Test.add_func("/launch/working_directory", test_working_directory);
    Test.add_func("/launch/dbus_activation", test_dbus_activation);
    Test.add_func("/launch/prefers_non_default_gpu", test_prefers_non_default_gpu);
    Test.add_func("/launch/other_gpu_environment", test_other_gpu_environment);
    Test.add_func("/launch/environ_with_variables", test_environ_with_variables);
    Test.add_func("/launch/gpu_state", test_gpu_state);
    Test.add_func("/launch/command_line_without_systemd_run", test_command_line_without_systemd_run);
    Test.add_func("/launch/command_line_in_scope", test_command_line_in_scope);
    Test.add_func("/launch/terminal_command_line_in_scope", test_terminal_command_line_in_scope);

    Test.add_func("/launch/desktop_actions_listed", test_desktop_actions_listed);
    Test.add_func("/launch/desktop_action_localized_name", test_desktop_action_localized_name);
    Test.add_func("/launch/desktop_actions_bus_activated", test_desktop_actions_bus_activated);
    Test.add_func("/launch/action_exec_expanded", test_action_exec_expanded);
    Test.add_func("/launch/action_launch_argv", test_action_launch_argv);
    Test.add_func("/launch/snap_firefox_actions", test_snap_firefox_actions);

    return Test.run();
}
