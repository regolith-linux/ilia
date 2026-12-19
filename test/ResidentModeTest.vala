using GLib;

// Tests for how calls find the background copy of their session, and when it answers them

HashTable<string, string ?> args_of(string[] args) {
    return Ilia.CommandLine.parse_args(args);
}

// A session is the user and the display and window manager variables; nothing else
public void test_session_identity() {
    string[] x11 = { "DISPLAY=:1", "I3SOCK=/run/i3.sock", "XDG_RUNTIME_DIR=/run/user/1000", "HOME=/users/a" };
    string name = Ilia.resident_socket_name(x11, 1000);

    // Other variables, the session bus included, do not make another session
    string[] other_bus = { "DISPLAY=:1", "I3SOCK=/run/i3.sock", "XDG_RUNTIME_DIR=/run/user/1000", "HOME=/users/b",
                           "DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/bus" };
    assert (Ilia.resident_socket_name(other_bus, 1000) == name);

    // Another user, display or socket does
    assert (Ilia.resident_socket_name(x11, 1001) != name);
    assert (Ilia.resident_socket_name({ "DISPLAY=:1.0", "I3SOCK=/run/i3.sock", "XDG_RUNTIME_DIR=/run/user/1000" }, 1000) != name);
    assert (Ilia.resident_socket_name({ "DISPLAY=:1", "I3SOCK=/run/i3-alias.sock", "XDG_RUNTIME_DIR=/run/user/1000" }, 1000) != name);

    // An empty variable is not an unset one
    string[] empty = { "DISPLAY=:1", "I3SOCK=/run/i3.sock", "XDG_RUNTIME_DIR=/run/user/1000", "WAYLAND_DISPLAY=" };
    assert (Ilia.resident_socket_name(empty, 1000) != name);

    // The name fits an abstract socket address
    assert (name.length < 100);
}

public void test_same_surroundings() {
    string[] env = { "LANG=C.UTF-8", "HOME=/users/a", "XDG_DATA_DIRS=/usr/share", "PATH=/usr/bin", "CALLER=1" };

    // The caller's own variables, PATH among them, may differ
    assert (Ilia.same_surroundings(env, { "LANG=C.UTF-8", "HOME=/users/a", "XDG_DATA_DIRS=/usr/share", "PATH=/bin" }));

    assert (!Ilia.same_surroundings(env, { "LANG=C", "HOME=/users/a", "XDG_DATA_DIRS=/usr/share" }));
    assert (!Ilia.same_surroundings(env, { "LANG=C.UTF-8", "HOME=/users/a", "XDG_DATA_DIRS=/usr/share:/opt/share" }));
    // A variable set on one side only
    assert (!Ilia.same_surroundings(env, { "LANG=C.UTF-8", "HOME=/users/a", "XDG_DATA_DIRS=/usr/share", "LANGUAGE=fr" }));
    assert (!Ilia.same_surroundings(env, { "LANG=C.UTF-8", "XDG_DATA_DIRS=/usr/share" }));
}

// textlist and tracker always start on their own, as do unknown pages, which fail as before
public void test_resident_pages() {
    assert (Ilia.is_resident_page(args_of({ "ilia" })));
    assert (Ilia.is_resident_page(args_of({ "ilia", "-p", "apps" })));
    assert (Ilia.is_resident_page(args_of({ "ilia", "-p", "Terminal", "-q" })));
    assert (Ilia.is_resident_page(args_of({ "ilia", "-p", "notifications" })));
    assert (Ilia.is_resident_page(args_of({ "ilia", "-p", "keybindings" })));
    assert (Ilia.is_resident_page(args_of({ "ilia", "-p", "windows" })));
    assert (Ilia.is_resident_page(args_of({ "ilia", "-a", "-p", "windows" })));

    assert (!Ilia.is_resident_page(args_of({ "ilia", "-p", "textlist" })));
    assert (!Ilia.is_resident_page(args_of({ "ilia", "-p", "tracker" })));
    assert (!Ilia.is_resident_page(args_of({ "ilia", "-a", "-p", "tracker" })));
    assert (!Ilia.is_resident_page(args_of({ "ilia", "-p", "no-such-page" })));
    // The quick panels start on their own too
    assert (!Ilia.is_resident_page(args_of({ "ilia", "-p", "wifi" })));
    assert (!Ilia.is_resident_page(args_of({ "ilia", "-p", "bluetooth" })));
    assert (!Ilia.is_resident_page(args_of({ "ilia", "-p", "power" })));
}

// Programs started for a call take PATH and the environment from the caller
public void test_caller_environment() {
    string dir;
    try {
        dir = DirUtils.make_tmp("ilia-caller-test-XXXXXX");
    } catch (FileError e) {
        error("%s", e.message);
    }
    var tool = Path.build_filename(dir, "only-in-caller-path");
    try {
        FileUtils.set_contents(tool, "#!/bin/sh\nexit 0\n");
    } catch (FileError e) {
        error("%s", e.message);
    }
    FileUtils.chmod(tool, 0755);

    // Without a caller, the process's own environment
    Ilia.CallerEnvironment.set_environ(null);
    assert (Ilia.CallerEnvironment.get_environ() == null);
    assert (Ilia.CallerEnvironment.create_launch_context() == null);
    assert (Ilia.CallerEnvironment.find_program("only-in-caller-path") == null);

    Ilia.CallerEnvironment.set_environ({ "PATH=/nonexistent:" + dir, "CALLER_MARKER=one" });
    assert (Ilia.CallerEnvironment.find_program("only-in-caller-path") == tool);
    assert (Ilia.CallerEnvironment.find_program("sh") == null);
    assert (Ilia.CallerEnvironment.get_variable("CALLER_MARKER") == "one");
    assert ((Ilia.CallerEnvironment.search_path_flags() & SpawnFlags.SEARCH_PATH_FROM_ENVP) != 0);

    // A launch context holds exactly the caller's variables
    var context = Ilia.CallerEnvironment.create_launch_context();
    assert (context != null);
    string[] environment = context.get_environment();
    assert (Environ.get_variable(environment, "CALLER_MARKER") == "one");
    assert (Environ.get_variable(environment, "HOME") == null);
    assert (environment.length == 2);

    Ilia.CallerEnvironment.set_environ(null);
    FileUtils.unlink(tool);
    DirUtils.remove(dir);
}

// One background copy per session: a second one cannot take the socket
public void test_one_server_per_session() {
    string[] env = { "DISPLAY=:ilia-test-%d".printf((int) Posix.getpid()) };
    var first = Ilia.bind_resident_socket(env);
    assert (first != null);
    assert (Ilia.bind_resident_socket(env) == null);

    // Another session can
    string[] other = { "DISPLAY=:ilia-test-other-%d".printf((int) Posix.getpid()) };
    assert (Ilia.bind_resident_socket(other) != null);
}

// Calls of screen handlers connected with a window as their data, as the Wayland backend's is, and of others
class MonitorHandlers {
    public static int window_calls = 0;
    public static int other_calls = 0;

    public static void on_window_changed(Gdk.Screen screen, void * window) {
        window_calls++;
    }

    public static void on_other_changed(Gdk.Screen screen, void * data) {
        other_calls++;
    }
}

// A closed window's GdkWindow is not left behind: the reference GTK 3's Wayland backend keeps is
// given back, and no other. The window here is drawn inside another one, so no backend holds it.
public void test_release_kept_reference() {
    var attributes = Gdk.WindowAttr() {
        window_type = Gdk.WindowType.TOPLEVEL,
        wclass = Gdk.WindowWindowClass.INPUT_OUTPUT,
        width = 10,
        height = 10
    };
    var toplevel = new Gdk.Window(null, attributes, 0);
    attributes.window_type = Gdk.WindowType.CHILD;
    var window = new Gdk.Window(toplevel, attributes, 0);
    bool freed = false;
    window.weak_ref((object) => { freed = true; });

    // A window in use is left alone, however many hold it
    window.ref();
    assert (!Ilia.DialogWindow.release_kept_reference(window));
    assert (window.ref_count == 2);
    window.unref();

    // As in the background copy, look at the window once GDK is done with what it had pending
    window.destroy();
    while (MainContext.default().pending())
        MainContext.default().iteration(false);

    // Held by nothing else: nothing to give back
    assert (!Ilia.DialogWindow.release_kept_reference(window));
    assert (window.ref_count == 1);

    // Held as the Wayland backend holds it, with its handler for monitor changes on the screen
    var screen = window.get_display().get_default_screen();
    Signal.connect(screen, "monitors-changed", (Callback) MonitorHandlers.on_window_changed, window);
    Signal.connect(screen, "monitors-changed", (Callback) MonitorHandlers.on_other_changed, null);
    window.ref();
    assert (Ilia.DialogWindow.release_kept_reference(window));
    assert (window.ref_count == 1 && !freed);

    // The handler is gone with the reference, other handlers stay
    Signal.emit_by_name(screen, "monitors-changed");
    assert (MonitorHandlers.window_calls == 0 && MonitorHandlers.other_calls == 1);

    window = null;
    assert (freed);
}

// The settings schema of the source tree, compiled for these tests; settings are kept in memory
string ? test_schema_dir = null;
const string SCHEMA_FILE = "org.regolith-linux.ilia.gschema.xml";

// Before anything reads settings: the default schema source and backend are set up once
void use_source_schema() {
    string ? data = Environment.get_variable("ILIA_TEST_DATA");
    if (data == null)
        return;
    try {
        string contents;
        FileUtils.get_contents(Path.build_filename(data, "..", "..", "data", SCHEMA_FILE), out contents);
        string dir = DirUtils.make_tmp("ilia-schema-test-XXXXXX");
        FileUtils.set_contents(Path.build_filename(dir, SCHEMA_FILE), contents);
        int status;
        Process.spawn_sync(null, { "glib-compile-schemas", "--strict", dir }, null, SpawnFlags.SEARCH_PATH,
                           null, null, null, out status);
        if (!Process.if_exited(status) || Process.exit_status(status) != 0)
            return;
        Environment.set_variable("GSETTINGS_SCHEMA_DIR", dir, true);
        Environment.set_variable("GSETTINGS_BACKEND", "memory", true);
        test_schema_dir = dir;
    } catch (GLib.Error e) {
        Test.message("cannot compile the settings schema: %s", e.message);
    }
}

// Resident mode is off until the user switches it on: with the default settings a call leaves
// nothing running once its window closes, as before resident mode existed
public void test_resident_mode_off_by_default() {
    assert (test_schema_dir != null);
    try {
        var source = new SettingsSchemaSource.from_directory(test_schema_dir, null, true);
        var schema = source.lookup("org.regolith-linux.ilia", false);
        assert (schema != null && schema.has_key("resident-mode"));
        assert (!schema.get_key("resident-mode").get_default_value().get_boolean());
    } catch (GLib.Error e) {
        error("%s", e.message);
    }

    assert (!Ilia.resident_mode_enabled());
    assert (!Ilia.leaves_resident(args_of({ "ilia" })));
    assert (!Ilia.leaves_resident(args_of({ "ilia", "-p", "terminal" })));
    assert (!Ilia.leaves_resident(args_of({ "ilia", "-p", "windows" })));

    // Switched on, the pages the background copy answers leave one; the others still do not
    var settings = new GLib.Settings("org.regolith-linux.ilia");
    settings.set_boolean("resident-mode", true);
    assert (Ilia.resident_mode_enabled());
    assert (Ilia.leaves_resident(args_of({ "ilia" })));
    assert (Ilia.leaves_resident(args_of({ "ilia", "-p", "terminal" })));
    assert (!Ilia.leaves_resident(args_of({ "ilia", "-p", "textlist" })));

    // Back to the default: off again
    settings.reset("resident-mode");
    assert (!Ilia.resident_mode_enabled());
    assert (!Ilia.leaves_resident(args_of({ "ilia" })));
}

public static int main(string[] args) {
    use_source_schema();
    Test.init(ref args);

    Test.add_func("/test_resident_mode_off_by_default", test_resident_mode_off_by_default);
    Test.add_func("/test_session_identity", test_session_identity);
    Test.add_func("/test_same_surroundings", test_same_surroundings);
    Test.add_func("/test_resident_pages", test_resident_pages);
    Test.add_func("/test_caller_environment", test_caller_environment);
    Test.add_func("/test_one_server_per_session", test_one_server_per_session);
    // Needs a display
    if (Gdk.init_check(ref args))
        Test.add_func("/test_release_kept_reference", test_release_kept_reference);
    else
        Test.message("no display: /test_release_kept_reference skipped");

    int result = Test.run();

    if (test_schema_dir != null) {
        FileUtils.unlink(Path.build_filename(test_schema_dir, SCHEMA_FILE));
        FileUtils.unlink(Path.build_filename(test_schema_dir, "gschemas.compiled"));
        DirUtils.remove(test_schema_dir);
    }
    return result;
}
