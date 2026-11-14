namespace Ilia {
    // The most groups (layouts) an XKB keymap can have
    private const int MAX_KEYBOARD_GROUPS = 4;

    /**
     * The letter or digit a key press stands for in ilia's Control and Alt shortcuts
     *
     * The letter is the one the key types in the layout in force, whatever Shift and Caps Lock
     * do. Where that layout types a letter of another script, it is the Latin letter of the
     * first configured layout that has one on the key. The digit is one the key carries on any
     * Shift level of the layout in force, else of the first configured layout that carries one.
     * The keymap is read on every press, so a layout switch counts at once.
     *
     * @return The lower case letter or the digit, or 0 when the key stands for neither
     */
    public static uint shortcut_key(Gdk.EventKey key) {
        var display = Gdk.Display.get_default();
        if (display == null)
            return 0;
        var keymap = Gdk.Keymap.get_for_display(display);
        uint keycode = key.hardware_keycode;
        int group;

        uint typed = symbol_of_key(keymap, keycode, 0, key.group, out group);
        uint letter = latin_letter(typed);
        uint digit = digit_of_key(keymap, keycode, key.group);
        if (letter != 0 || digit != 0)
            return shortcut_with_digit(letter, digit);

        unichar character = Gdk.keyval_to_unicode(typed);
        bool other_script = character.isalpha();
        uint first_letter = 0, first_digit = 0;
        for (int i = 0; i < MAX_KEYBOARD_GROUPS; i++) {
            uint symbol = symbol_of_key(keymap, keycode, 0, i, out group);
            if (group != i)
                break; // The key has no more groups: XKB wrapped the group around
            if (first_letter == 0 && other_script)
                first_letter = latin_letter(symbol);
            if (first_digit == 0)
                first_digit = digit_of_key(keymap, keycode, i);
        }
        return shortcut_with_digit(first_letter, first_digit);
    }

    // The existing letter bindings are ASCII. If an accented letter also
    // carries a digit, keep the digit shortcut available (as on AZERTY).
    private static uint shortcut_with_digit(uint letter, uint digit) {
        return digit == 0 || (letter >= 'a' && letter <= 'z') ? letter : digit;
    }

    // The symbol of a key in a group with the given modifiers, or 0 when it has none
    private static uint symbol_of_key(Gdk.Keymap keymap, uint keycode, Gdk.ModifierType state, int group, out int effective_group) {
        uint keyval;
        int level;
        Gdk.ModifierType consumed;
        if (!keymap.translate_keyboard_state(keycode, state, group, out keyval, out effective_group, out level, out consumed))
            return 0;
        return keyval;
    }

    // The digit a key carries in a group without or with Shift, or 0
    private static uint digit_of_key(Gdk.Keymap keymap, uint keycode, int group) {
        int effective_group;
        uint symbol = symbol_of_key(keymap, keycode, 0, group, out effective_group);
        if (symbol < '0' || symbol > '9')
            symbol = symbol_of_key(keymap, keycode, Gdk.ModifierType.SHIFT_MASK, group, out effective_group);
        return symbol >= '0' && symbol <= '9' ? symbol : 0;
    }

    // The lower case of a Latin letter, or 0 for any other symbol
    private static uint latin_letter(uint keyval) {
        unichar character = Gdk.keyval_to_unicode(keyval);
        if (!character.isalpha() || character.get_script() != GLib.UnicodeScript.LATIN)
            return 0;
        return Gdk.keyval_to_lower(keyval);
    }

    /**
     * Implement prev/next item for emacs and vim bindings
     *
     * returns true if key entry was handled
     */
    public static bool handle_emacs_vim_nav(Gtk.TreeView item_view, Gtk.TreePath path, Gdk.EventKey key) {
        if ((key.state & Gdk.ModifierType.CONTROL_MASK) == Gdk.ModifierType.CONTROL_MASK) { // CTRL
            // The arrow keys and the mouse move the selection without updating path: start from the selected row
            Gtk.TreeModel model;
            Gtk.TreeIter iter;
            if (item_view.get_selection().get_selected(out model, out iter))
                move_path_to(path, model.get_path(iter));

            // The rows as they are listed: into the children of an expanded row and out of them again
            uint shortcut = shortcut_key(key);
            if (shortcut == 'p' || shortcut == 'k') {
                var previous = adjacent_row(item_view.get_model(), path, -1, item_view.is_row_expanded);
                if (previous != null)
                    move_path_to(path, previous);
                item_view.get_selection().select_path(path);
                item_view.set_cursor(path, null, false);
                return true;
            } else if (shortcut == 'n' || shortcut == 'j') {
                var next = adjacent_row(item_view.get_model(), path, 1, item_view.is_row_expanded);
                if (next == null)
                    return false;
                move_path_to(path, next);
                item_view.get_selection().select_path(path);
                item_view.set_cursor(path, null, false);
                return true;
            }
        }

        return false;
    }

    /**
     * Move path, in place, to target
     *
     * The pages keep their path between key events, so it is updated rather than replaced.
     */
    public static void move_path_to(Gtk.TreePath path, Gtk.TreePath target) {
        while (path.up()) {}
        foreach (int index in target.get_indices())
            path.append_index(index);
    }

    /**
     * Whether a tree view shows the children of the row at path
     */
    public delegate bool RowExpanded(Gtk.TreePath path);

    /**
     * The row listed right after (direction > 0) or right before (direction < 0) the row at
     * path, when the children of the rows for which expanded() is true are listed under them
     *
     * @return The path of that row, or null when the row at path is the last or the first one
     */
    public static Gtk.TreePath ? adjacent_row(Gtk.TreeModel model, Gtk.TreePath path, int direction, RowExpanded expanded) {
        Gtk.TreeIter iter;
        if (!model.get_iter(out iter, path))
            return null;

        Gtk.TreeIter parent;
        if (direction < 0) {
            // The last row listed under the previous sibling, or the parent of the first child
            Gtk.TreeIter row = iter;
            if (!model.iter_previous(ref row))
                return model.iter_parent(out parent, iter) ? model.get_path(parent) : null;
            var row_path = model.get_path(row);
            Gtk.TreeIter last_child;
            while (expanded(row_path) && model.iter_has_child(row)) {
                model.iter_nth_child(out last_child, row, model.iter_n_children(row) - 1);
                row = last_child;
                row_path = model.get_path(row);
            }
            return row_path;
        }

        // The first child of an expanded row, else the next sibling of the row or of the nearest parent that has one
        if (expanded(path)) {
            Gtk.TreeIter child;
            if (model.iter_children(out child, iter))
                return model.get_path(child);
        }
        while (true) {
            Gtk.TreeIter next = iter;
            if (model.iter_next(ref next))
                return model.get_path(next);
            if (!model.iter_parent(out parent, iter))
                return null;
            iter = parent;
        }
    }

    /**
     * Move path, in place, to the last row of model if it points past the end, as after
     * the last row was removed. A path in an empty model is left alone.
     */
    public static void clamp_path_to_rows(Gtk.TreePath path, Gtk.TreeModel model) {
        int rows = model.iter_n_children(null);
        if (rows > 0 && path.get_indices()[0] >= rows)
            move_path_to(path, new Gtk.TreePath.from_indices(rows - 1));
    }

    /**
     * Highlight the first row of the view and move path, in place, to it
     *
     * For a new filter text, whose best match comes first. The arrow keys and Ctrl+n/p move
     * the view's cursor, and when the filter hides that row GTK highlights a neighbouring row,
     * not the first match.
     */
    public static void select_first_row(Gtk.TreeView item_view, Gtk.TreePath path) {
        move_path_to(path, new Gtk.TreePath.first());

        Gtk.TreeIter iter;
        var model = item_view.get_model();
        if (model != null && model.get_iter_first(out iter))
            item_view.set_cursor(path, null, false); // also selects the row and scrolls to it
    }

    /**
     * True for the keys that act on the selection: Return and the keypad Enter
     */
    public static bool is_enter_key(uint keyval) {
        return keyval == KEY_CODE_ENTER || keyval == KEY_CODE_KP_ENTER;
    }

    /**
     * True when Shift is the only modifier held, of those that make a different shortcut
     * (Super is MOD4 in X11 key events)
     */
    public static bool only_shift(Gdk.ModifierType state) {
        var modifiers = state & (Gdk.ModifierType.SHIFT_MASK | Gdk.ModifierType.CONTROL_MASK
                                 | Gdk.ModifierType.MOD1_MASK | Gdk.ModifierType.MOD4_MASK
                                 | Gdk.ModifierType.SUPER_MASK);
        return modifiers == Gdk.ModifierType.SHIFT_MASK;
    }

    /**
     * True for the Super keys, left and right
     */
    public static bool is_super_key(uint keyval) {
        return keyval == KEY_CODE_SUPER || keyval == KEY_CODE_SUPER_R;
    }

    /**
     * True for the D-Bus signals that announce a suspend or a screen lock: logind's
     * PrepareForSleep(true) and the screensaver's ActiveChanged(true)
     */
    public static bool is_sleep_or_lock_signal(string interface_name, string signal_name, Variant parameters) {
        bool is_sleep = interface_name == "org.freedesktop.login1.Manager" && signal_name == "PrepareForSleep";
        bool is_lock = interface_name == "org.gnome.ScreenSaver" && signal_name == "ActiveChanged";
        if (!(is_sleep || is_lock) || !parameters.is_of_type(new VariantType("(b)")))
            return false;

        bool starting;
        parameters.get("(b)", out starting);
        return starting;
    }

    /*
     * Get the location for swaymsg or i3-msg as per the current session type
     */
    public static string ? get_wm_cli(string wm_name) {
        if (wm_name == "i3")
            return "/usr/bin/i3-msg ";
        else if (wm_name == "sway")
            return "/usr/bin/swaymsg ";
        return null;
    }

    /*
     * Get AppInfo object used to run a command line, as the commands page builds it
     *
     * The command is started in its own systemd scope. Desktop entries are launched
     * with get_desktop_launch_argv() instead, which keeps what the entry asks for.
     *
     * @param program The program the command line runs, which names the scope; the
     * executable of the command line when null. A command run in a terminal passes the
     * program, so that the scope is not named after the terminal.
     */
    public static AppInfo get_runner_app_info(AppInfo app_info, string ? program = null) throws GLib.Error {
        string systemd_run_path = CallerEnvironment.find_program("systemd-run");
        if (systemd_run_path == null)
            return app_info;
        string? app_id = app_info.get_id();
        string exec = app_info.get_commandline();
        // Command lines (the terminal and commands pages) have no desktop id:
        // name the scope after the program instead.
        string unit_id = (app_id != null && app_id != "") ? app_id : (program ?? Path.get_basename(app_info.get_executable()));

        string systemd_launch = "systemd-run --user --scope --unit \"" + systemd_scope_unit_name(unit_id) + "\" " + exec;
        return AppInfo.create_from_commandline(systemd_launch, app_id, AppInfoCreateFlags.NONE);
    }

    /*
     * The terminal for a launch that needs one, as the start of a command: the program
     * and its arguments follow, each a separate argument. In this order:
     *
     * 1. The TERMINAL environment variable, when it names an executable file: a bare name
     *    found on PATH, or an absolute path. It runs as <terminal> -e <program>.
     * 2. The terminal the session opens, the wm.program.terminal resource its terminal
     *    keybinding launches (see get_session_terminal()), when it names an executable file
     *    in the same way. It runs as <terminal> -e <program> too.
     * 3. xdg-terminal-exec, when it is on PATH and has a terminal to offer here (from its
     *    configuration, including the lists for XDG_CURRENT_DESKTOP). The program follows it.
     * 4. x-terminal-emulator -e <program>, the alternative of Debian and Ubuntu.
     *
     * Null when none of them gives a terminal: the launch is then left to GLib, which picks
     * a terminal it knows.
     */
    public static string[] ? get_terminal_argv() {
        return get_terminal_argv_for(get_session_terminal());
    }

    /*
     * get_terminal_argv(), with session_terminal as the value of the wm.program.terminal
     * resource (null when it is not set)
     */
    public static string[] ? get_terminal_argv_for(string ? session_terminal) {
        string ? terminal = get_terminal_from_environment();
        if (terminal != null)
            return { terminal, "-e" };

        terminal = find_terminal_program(session_terminal);
        if (terminal != null)
            return { terminal, "-e" };

        if (CallerEnvironment.find_program("xdg-terminal-exec") != null && xdg_terminal_exec_has_terminal())
            return { "xdg-terminal-exec" };

        if (CallerEnvironment.find_program("x-terminal-emulator") != null)
            return { "x-terminal-emulator", "-e" };

        return null;
    }

    /*
     * The terminal the TERMINAL environment variable names, or null when it does not name
     * an executable file (see find_terminal_program())
     */
    public static string ? get_terminal_from_environment() {
        return find_terminal_program(CallerEnvironment.get_variable("TERMINAL"));
    }

    /*
     * The executable file a terminal setting names, or null when it names none: unset or
     * empty, a name that is not on PATH, a directory, a file that cannot be executed. A
     * value with spaces is taken as a whole, never split into words, and so is no terminal
     * either.
     */
    public static string ? find_terminal_program(string ? terminal) {
        if (terminal == null || terminal == "")
            return null;

        for (int i = 0; i < terminal.length; ++i)
            if (terminal[i].isspace())
                return null;

        string ? path = null;
        if (Path.is_absolute(terminal))
            path = terminal;
        else if (!terminal.contains("/")) // A bare name, looked up on PATH
            path = CallerEnvironment.find_program(terminal);

        if (path == null || !FileUtils.test(path, FileTest.IS_REGULAR) || !FileUtils.test(path, FileTest.IS_EXECUTABLE))
            return null;
        return path;
    }

    // What a terminal needs to open a window, or to reach a terminal server on the session bus
    private const string[] DISPLAY_VARIABLES = {
        "DISPLAY", "WAYLAND_DISPLAY", "WAYLAND_SOCKET", "XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS"
    };

    /*
     * True if xdg-terminal-exec has a terminal to offer in this environment: it prints the
     * desktop entry of the terminal it would use, and fails when it has none.
     *
     * Older versions, such as the 2023 snapshot in Ubuntu 24.04, do not know --print-id and
     * open a terminal to run it. The check runs without a display or session bus, where such
     * a terminal cannot open a window and fails, so those versions are passed over.
     */
    public static bool xdg_terminal_exec_has_terminal() {
        string[] envp = CallerEnvironment.get_environ() ?? Environ.get();
        foreach (unowned string name in DISPLAY_VARIABLES)
            envp = Environ.unset_variable(envp, name);
        try {
            int wait_status;
            Process.spawn_sync(null, { "xdg-terminal-exec", "--print-id" }, envp,
                               SpawnFlags.SEARCH_PATH | SpawnFlags.SEARCH_PATH_FROM_ENVP | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                               null, null, null, out wait_status);
            return Process.if_exited(wait_status) && Process.exit_status(wait_status) == 0;
        } catch (SpawnError e) {
            return false;
        }
    }

    // The session resource that names the terminal the session opens (Regolith's wm-config
    // binds its terminal key to it with set_from_resource)
    public const string TERMINAL_RESOURCE = "wm.program.terminal";

    /*
     * The value of the wm.program.terminal resource, as the window manager reads it for its
     * set_from_resource lines, or null when it is not set. Under X11 (i3) that is the X
     * resource database of the display, read now; under Wayland (sway-regolith), the
     * resources the trawl service holds.
     */
    public static string ? get_session_terminal() {
        var display = Gdk.Display.get_default();
        if (display == null)
            return null;

        var x11_display = display as Gdk.X11.Display;
        if (x11_display != null)
            return get_x_resource(read_resource_manager(x11_display.get_xdisplay()), TERMINAL_RESOURCE);
        return get_trawl_resource(TERMINAL_RESOURCE);
    }

    // The RESOURCE_MANAGER property of the default root window (what xrdb loads), or null without one
    private static string ? read_resource_manager(X.Display xdisplay) {
        X.Atom actual_type;
        int actual_format;
        ulong nitems, bytes_after;
        void* data = null;
        xdisplay.get_window_property(xdisplay.default_root_window(), xdisplay.intern_atom("RESOURCE_MANAGER", false),
                                     0, long.MAX / 4, false, X.XA_STRING,
                                     out actual_type, out actual_format, out nitems, out bytes_after, out data);
        string ? resources = null;
        if (data != null) {
            if (actual_type == X.XA_STRING && actual_format == 8)
                resources = ((string) data).substring(0, (long) nitems);
            X.free(data);
        }
        return resources;
    }

    /*
     * The value of an X resource, looked up as i3 looks up set_from_resource values (with
     * xcb-xrm, by name only), or null when it is not set. The database is resource_manager,
     * the RESOURCE_MANAGER property; without that property, ~/.Xresources, else ~/.Xdefaults.
     * The file XENVIRONMENT names, else ~/.Xdefaults-<host name>, is merged in on top.
     */
    public static string ? get_x_resource(string ? resource_manager, string name) {
        Xrm.initialize();
        Xrm.Database ? database = null;
        string home = Environment.get_variable("HOME") ?? Environment.get_home_dir(); // as xcb-xrm finds it
        if (resource_manager != null)
            database = Xrm.Database.from_string(resource_manager);
        else
            database = Xrm.Database.from_file(Path.build_filename(home, ".Xresources"))
                       ?? Xrm.Database.from_file(Path.build_filename(home, ".Xdefaults"));

        string ? environment_file = Environment.get_variable("XENVIRONMENT");
        if (environment_file == null)
            environment_file = Path.build_filename(home, ".Xdefaults-" + Environment.get_host_name());
        Xrm.Database.combine_file(environment_file, ref database, true);

        if (database == null)
            return null;
        unowned string ? type;
        Xrm.Value value;
        if (!database.get_resource(name, name, out type, out value) || value.addr == null)
            return null;
        return ((string) value.addr).dup();
    }

    // The trawl service, which holds the resources sway-regolith reads set_from_resource values from
    public const string TRAWL_BUS_NAME = "org.regolith.Trawl";
    public const string TRAWL_OBJECT_PATH = "/org/regolith/Trawl";
    public const string TRAWL_INTERFACE = "org.regolith.trawl1";

    /*
     * The resources in a reply to Get(TRAWL_INTERFACE, "Resources"), by name; empty when the
     * reply holds no a{ss}
     */
    public static HashTable<string, string> trawl_resources_from_reply(Variant reply) {
        var resources = new HashTable<string, string> (str_hash, str_equal);
        Variant all;
        reply.get("(v)", out all);
        if (all.is_of_type(new VariantType("a{ss}"))) {
            var iter = all.iterator();
            string key;
            string value;
            while (iter.next("{ss}", out key, out value))
                resources.insert(key.strip(), value);
        }
        return resources;
    }

    /*
     * The value of a resource the trawl service holds, or null when it is not set or trawl
     * is not running
     */
    public static string ? get_trawl_resource(string name) {
        try {
            var bus = Bus.get_sync(BusType.SESSION);
            var reply = bus.call_sync(TRAWL_BUS_NAME, TRAWL_OBJECT_PATH,
                                      "org.freedesktop.DBus.Properties", "Get",
                                      new Variant("(ss)", TRAWL_INTERFACE, "Resources"),
                                      new VariantType("(v)"), DBusCallFlags.NO_AUTO_START, 1000, null);
            return trawl_resources_from_reply(reply).lookup(name);
        } catch (GLib.Error e) {
            debug("No trawl resources: %s", e.message);
        }
        return null;
    }

    /*
     * The words that make a command keep its terminal open once it ends: the command
     * follows them, its program and each argument a separate word. A shell runs it as
     * given ("$@" expands to exactly those words and nothing in them), then waits until
     * the terminal is closed.
     */
    public const string[] HOLD_TERMINAL_ARGV = {
        "/bin/sh", "-c", "\"$@\"; exec sleep infinity", "sh"
    };

    /*
     * The program a command line in shell syntax runs: the base name of its first word
     */
    public static string get_command_program(string command) throws ShellError {
        string[] argv;
        Shell.parse_argv(command, out argv);
        return Path.get_basename(argv[0]);
    }

    /* A new name for the systemd scope an app is started in: run_ilia_<escaped id>_<random>.scope */
    public static string systemd_scope_unit_name(string app_id) {
        string random_suffix = Uuid.string_random().slice(0, 8);
        return "run_ilia_" + systemd_escape(app_id) + "_" + random_suffix + ".scope";
    }

    /* True if the desktop file asks to be run in a terminal (Terminal=true) */
    public static bool needs_terminal(AppInfo app_info) {
        var desktop_app_info = app_info as DesktopAppInfo;
        return desktop_app_info != null && desktop_app_info.get_filename() != null && desktop_app_info.get_boolean("Terminal");
    }

    /*
     * The command that launches a desktop entry or one of its actions, as a program and
     * its arguments, from the Exec key of the entry or of the action
     *
     * The entry is started in its own systemd scope when systemd-run is available. For
     * Terminal=true the terminal is started inside the scope, followed by the program,
     * so the terminal and the program running in it share the scope; without a terminal
     * from get_terminal_argv() such an entry is left to GLib. The command is meant to run
     * in the directory get_desktop_working_directory() gives.
     *
     * @param exec The Exec key of the entry or of the action
     * @param terminal The terminal a Terminal=true entry runs in, as get_terminal_argv()
     * gives it; not used for other entries
     */
    public static string[] get_desktop_launch_argv(DesktopAppInfo app_info, string exec, string[] ? terminal) throws ShellError {
        string[] argv = {};

        if (CallerEnvironment.find_program("systemd-run") != null)
            argv = { "systemd-run", "--user", "--scope", "--unit", systemd_scope_unit_name(app_info.get_id()) };

        if (terminal != null && needs_terminal(app_info)) {
            foreach (unowned string arg in terminal)
                argv += arg;
        }

        foreach (unowned string arg in expand_exec_field_codes(app_info, exec))
            argv += arg;

        return argv;
    }

    /* The directory a desktop entry asks its program to run in (the Path key), or null */
    public static string ? get_desktop_working_directory(DesktopAppInfo app_info) {
        string ? path = app_info.get_string("Path");
        return path != null && path != "" ? path : null;
    }

    /* True if the desktop entry has an Exec key that is not empty */
    public static bool has_desktop_exec(DesktopAppInfo app_info) {
        unowned string ? exec = app_info.get_commandline();
        return exec != null && exec != "";
    }

    /*
     * True if the desktop entry would rather run on the GPU that is not the default one:
     * PrefersNonDefaultGPU=true, or KDE's X-KDE-RunOnDiscreteGpu=true
     */
    public static bool prefers_non_default_gpu(DesktopAppInfo app_info) {
        return app_info.get_boolean("PrefersNonDefaultGPU") || app_info.get_boolean("X-KDE-RunOnDiscreteGpu");
    }

    /* True if name can be the name of an environment variable */
    public static bool is_environment_name(string name) {
        return name != "" && !name.contains("=");
    }

    /*
     * envp with the variables of environment (names and values in turn) set, replacing any
     * of the same name. Names that cannot be variable names are left out.
     */
    public static string[] environ_with_variables(string[] envp, string[] environment) {
        string[] result = envp;
        for (int i = 0; i + 1 < environment.length; i += 2) {
            if (!is_environment_name(environment[i]))
                continue;
            result = Environ.set_variable(result, environment[i], environment[i + 1], true);
        }
        return result;
    }

    /*
     * The well-known D-Bus name of a desktop entry that is started over the session bus
     * (DBusActivatable=true): its desktop file ID without .desktop. Null for other
     * entries, and, as in GLib, when the ID does not form a valid name.
     */
    public static string ? get_dbus_activation_name(DesktopAppInfo app_info) {
        unowned string ? app_id = app_info.get_id();
        if (app_id == null || !app_id.has_suffix(".desktop") || !app_info.get_boolean("DBusActivatable"))
            return null;

        string name = app_id.substring(0, app_id.length - ".desktop".length);
        return GLib.DBus.is_name(name) && !GLib.DBus.is_unique_name(name) ? name : null;
    }

    /*
     * The object path of an application from its D-Bus name: a leading /, then the
     * name with each . turned into / and each - into _
     */
    public static string get_dbus_activation_path(string bus_name) {
        return "/" + bus_name.replace(".", "/").replace("-", "_");
    }

    /**
     * An additional action of a desktop entry, such as New Window: an identifier from its
     * Actions key and the [Desktop Action <identifier>] group that describes it
     */
    public class DesktopAction : GLib.Object {
        public string id;
        // The Name key, in the user's language
        public string name;
        // The Exec key; null when the group has none, which only an app started over the bus may leave out
        public string ? exec;
        // The place of the action among those get_desktop_actions() lists for the entry, from 0
        public int position;

        public DesktopAction (string id, string name, string ? exec, int position) {
            this.id = id;
            this.name = name;
            this.exec = exec;
            this.position = position;
        }
    }

    /**
     * The actions a desktop entry declares, in the order of its Actions key
     *
     * An identifier is listed once, at its first appearance. Identifiers that are empty,
     * have no group, or whose group has no name are left out, and so are those with no
     * command unless the app is started over the session bus. Groups the Actions key does
     * not name are ignored.
     */
    public static DesktopAction[] get_desktop_actions(DesktopAppInfo app_info) {
        DesktopAction[] actions = {};
        unowned string ? filename = app_info.get_filename();
        if (filename == null || app_info.list_actions().length == 0)
            return actions;

        // DesktopAppInfo gives the name of an action but not its command: read the groups from the file
        var key_file = new KeyFile();
        try {
            key_file.load_from_file(filename, KeyFileFlags.NONE);
        } catch (GLib.Error e) {
            debug("Cannot read the actions of %s: %s", filename, e.message);
            return actions;
        }

        bool bus_activated = get_dbus_activation_name(app_info) != null;
        var seen = new GenericSet<string>(str_hash, str_equal);
        foreach (unowned string id in app_info.list_actions()) {
            if (id == "" || seen.contains(id))
                continue;
            seen.add(id);

            string group = "Desktop Action " + id;
            if (!key_file.has_group(group))
                continue;

            string ? name = key_file_value(key_file, group, "Name", true);
            string ? exec = key_file_value(key_file, group, "Exec", false);
            if (name == null || name == "")
                continue;
            if (!bus_activated && (exec == null || exec.strip() == ""))
                continue;

            actions += new DesktopAction(id, name, exec, actions.length);
        }
        return actions;
    }

    /* The value of a key in a group of a key file, in the user's language if localized; null without the key */
    private static string ? key_file_value(KeyFile key_file, string group, string key, bool localized) {
        try {
            return localized ? key_file.get_locale_string(group, key, null) : key_file.get_string(group, key);
        } catch (KeyFileError e) {
            return null;
        }
    }

    /**
     * The program and arguments of an Exec key of a desktop entry, for a launch that opens no files
     *
     * Field codes are expanded as the Desktop Entry Specification describes: %f, %F, %u and
     * %U expand to nothing, %c to the app name in the user's language, %k to the file name of
     * the desktop entry, %i to --icon and the entry's Icon key (to nothing without one) and
     * %% to %. The deprecated codes expand to nothing and, as in GLib, so does a % followed
     * by any other character. Each value is quoted before the command line is split, so it
     * stays literal and a single argument, also inside a longer one as in --class=%c. The
     * command line is split with the quoting and escapes of the specification.
     *
     * @param exec The Exec key of the entry, or of one of its actions
     */
    public static string[] expand_exec_field_codes(DesktopAppInfo app_info, string exec) throws ShellError {
        var command_line = new StringBuilder();

        for (int i = 0; i < exec.length; ++i) {
            if (exec[i] != '%' || i + 1 == exec.length) {
                command_line.append_c(exec[i]);
                continue;
            }

            switch (exec[++i]) {
                case '%':
                    command_line.append_c('%');
                    break;
                case 'c':
                    command_line.append(Shell.quote(app_info.get_name()));
                    break;
                case 'k':
                    unowned string ? filename = app_info.get_filename();
                    if (filename != null)
                        command_line.append(Shell.quote(filename));
                    break;
                case 'i':
                    string ? icon = app_info.get_locale_string("Icon");
                    if (icon != null && icon != "")
                        command_line.append("--icon " + Shell.quote(icon));
                    break;
                default: // No files to pass, and the deprecated field codes
                    break;
            }
        }

        string[] argv;
        Shell.parse_argv(command_line.str, out argv);
        return argv;
    }

    /**
     * The AppMatch of the row of a desktop app on the apps page
     *
     * @param fields The fields filtering may use
     */
    public static AppMatch desktop_app_match(DesktopAppInfo app_info, AppField fields) {
        return new AppMatch(app_info.get_id() ?? "", app_info.get_name(), app_info.get_generic_name(),
                            string.joinv(" ", desktop_app_keywords(app_info)), app_info.get_description(), fields);
    }

    /**
     * The text of the row of a desktop action on the apps page: the action's own name. The
     * row is always shown under the row of its app, so the app name is not repeated; the
     * filter still matches it, see AppMatch.for_action().
     */
    public static string desktop_action_row_name(DesktopAction action) {
        return action.name;
    }

    /**
     * The icon an action row on the apps page shows in place of its app's icon, the same
     * for every action: a symbolic icon that stands for running something, the first of
     * these names the theme has. The first is in Adwaita, which GTK falls back to from any
     * theme.
     */
    public static GLib.Icon desktop_action_icon() {
        string[] names = { "media-playback-start-symbolic", "system-run-symbolic" };
        return new ThemedIcon.from_names(names);
    }

    /**
     * The AppMatch of the row of a desktop action on the apps page, see AppMatch.for_action()
     *
     * @param app The AppMatch of the row of the action's app, see desktop_app_match()
     */
    public static AppMatch desktop_action_match(AppMatch app, DesktopAction action) {
        return new AppMatch.for_action(app, action.id, action.name);
    }

    /* The key a launch is recorded under in the launch history: the desktop ID, and #<action> for an action */
    public static string launch_history_key(string app_id, string ? action_id) {
        return action_id == null ? app_id : app_id + "#" + action_id;
    }

    /**
     * A program and its arguments, started in its own systemd scope when systemd-run is available
     *
     * @param id Names the scope, see systemd_scope_unit_name()
     * @param argv The program and its arguments; the program may start with '-'
     */
    public static string[] get_scope_argv(string id, string[] argv) {
        if (CallerEnvironment.find_program("systemd-run") == null)
            return argv;

        string[] scope_argv = { "systemd-run", "--user", "--scope", "--unit", systemd_scope_unit_name(id), "--" };
        foreach (unowned string arg in argv)
            scope_argv += arg;
        return scope_argv;
    }

    /**
     * The launch history with one more launch: the newest max_len launches, ending with key
     */
    public static string[] append_launch_history(string[] ? history, string key, int max_len) {
        string[] result = {};
        if (history != null)
            result = history;
        result += key;
        if (result.length <= max_len)
            return result;

        string[] newest = result[result.length - max_len : result.length];
        return newest;
    }

    // Launches recorded in the launch history (the app-launch-counts setting), which ranks the rows of the apps page
    public const int LAUNCH_HISTORY_MAX_LEN = 32;

    /* Record a launch under key in the launch history, which keeps the newest LAUNCH_HISTORY_MAX_LEN */
    public static void record_launch(GLib.Settings settings, string key) {
        string[] history = append_launch_history(settings.get_strv("app-launch-counts"), key, LAUNCH_HISTORY_MAX_LEN);
        settings.set_strv("app-launch-counts", history);
    }

    /**
     * Build the command line that the commands page launches
     *
     * @param command A command line in shell syntax: a quoted path from the list, or the text typed by the user
     * @param terminal The terminal to run the command in, as get_terminal_argv() gives it, or null to run the command directly
     * @param hold If true the terminal stays open once the command ends (HOLD_TERMINAL_ARGV); only with a terminal
     * @return A command line for AppInfo.create_from_commandline()
     */
    public static string build_command_line(string command, string[] ? terminal, bool hold = false) {
        var commandline = new StringBuilder();

        // The program and its arguments follow the terminal's own arguments (-e for most)
        if (terminal != null) {
            foreach (unowned string arg in terminal)
                commandline.append(Shell.quote(arg) + " ");
            if (hold) {
                foreach (unowned string arg in HOLD_TERMINAL_ARGV)
                    commandline.append(Shell.quote(arg) + " ");
            }
        }
        commandline.append(command);

        // AppInfo expands % field codes as in a desktop file Exec key; keep literal % signs
        return commandline.str.replace("%", "%%");
    }

    /**
     * The directories of a PATH value that the commands page lists, each once
     *
     * Entries that name the same directory are listed once, at the first: with merged /usr,
     * /bin and /sbin are links to /usr/bin and /usr/sbin, and PATH may repeat an entry.
     * Directories that do not exist are skipped.
     */
    public static string[] command_dirs(string ? path_var) {
        string[] dirs = {};
        if (path_var == null)
            return dirs;

        var seen = new GenericSet<string>(str_hash, str_equal);
        foreach (unowned string dir in path_var.split(":")) {
            if (dir.length == 0)
                continue;
            string ? canonical = Posix.realpath(dir);
            if (canonical == null || seen.contains(canonical) || !FileUtils.test(canonical, FileTest.IS_DIR))
                continue;
            seen.add(canonical);
            dirs += dir;
        }
        return dirs;
    }

    /**
     * True for the entries of a PATH directory that are commands: executable files, also
     * through symbolic links. The info must be queried following links, with the type and
     * access::can-execute attributes.
     */
    public static bool is_command(FileInfo info) {
        return info.get_file_type() == FileType.REGULAR
               && info.get_attribute_boolean(FileAttribute.ACCESS_CAN_EXECUTE);
    }

    /*
     * The escaping algorithm operates as follows:
     * given a string, any "/" character is replaced by "-", and all other characters which
     * are not ASCII alphanumerics, ":", "_" or "." are replaced by C-style "\x2d" escapes.
     * In addition, "." is replaced with such a C-style escape when it would appear
     * as the first character in the escaped string.
     *
     * When the input qualifies as absolute file system path, this algorithm is extended
     * slightly: the path to the root directory "/"
     * is encoded as single dash "-".
     * In addition, any leading, trailing or duplicate "/" characters are removed from the string before
     * transformation. Example: /foo//bar/baz/ becomes "foo-bar-baz".
     * - systemd.unit.5.en
     */
    public static string systemd_escape(string unescaped) {
        var escaped = new StringBuilder();

        if (unescaped == "")
            return "";

        if (unescaped.data[0] == '.')
            escaped.append("\\x2e");
        else
            escaped.append_c(unescaped.@get(0));

        for (int i = 1; i < unescaped.length; ++i) {
            uint8 c = unescaped.data[i];

            if (
                (c > 31 && c < 46) ||
                (c > 58 && c < 65) ||
                (c > 90 && c < 97 && c != 95) ||
                (c > 122))      // escape
                escaped.append_printf("\\x%llx", c);
            else                                                            // copy
                escaped.append_c(unescaped.@get(i));
        }

        return escaped.str.replace("/", "-");
    }

    /**
     * Compare two desktop applications for sorting purposes
     *
     * This function implements the core logic for sorting desktop applications based on:
     * 1. Prefix matching with a query string (if provided)
     * 2. Launch counts (popularity)
     * 3. Alphabetical order as a fallback
     *
     * @param app_a_name The lowercase name of the first application
     * @param app_b_name The lowercase name of the second application
     * @param app_a_id The ID of the first application
     * @param app_b_id The ID of the second application
     * @param query_string The lowercase query string to match against (can be empty)
     * @param launch_counts A hash table mapping app IDs to launch counts
     * @return -1 if app_a should come before app_b, 1 if app_b should come before app_a, 0 if equal
     */
    public static int compare_desktop_apps(string app_a_name,
                                           string app_b_name,
                                           string app_a_id,
                                           string app_b_id,
                                           string query_string,
                                           HashTable<string, int> launch_counts) {
        // First priority: prefix matching with query string
        if (query_string.length > 0) {
            var app_a_has_prefix = app_a_name.has_prefix(query_string);
            var app_b_has_prefix = app_b_name.has_prefix(query_string);

            if (query_string.length > 1 && (app_a_has_prefix || app_b_has_prefix)) {
                if (app_b_has_prefix && !app_a_has_prefix)
                    return 1;
                else if (app_a_has_prefix && !app_b_has_prefix)
                    return -1;
            }
        }

        // Second priority: launch counts (popularity)
        var a_count = launch_counts.get(app_a_id);
        var b_count = launch_counts.get(app_b_id);

        if (a_count > 0 || b_count > 0) {
            if (a_count > b_count)
                return -1;
            else if (a_count < b_count)
                return 1;
            // If launch counts are equal, fall through to alphabetical ordering
        }

        // Third priority: alphabetical order
        int compare_result = app_a_name.ascii_casecmp(app_b_name);
        if (compare_result < 0)
            return -1;
        else if (compare_result > 0)
            return 1;
        else
            return 0;
    }

    /**
     * The keywords of a desktop entry, for the current locale
     *
     * GLib reads an item holding an escaped ";" (\;) differently by version: older ones
     * split it in two, newer ones drop the whole list. Such a list is read here as a
     * plain string list of the key GLib would pick, which splits on unescaped ";" only.
     */
    public static string[] desktop_app_keywords(DesktopAppInfo app_info) {
        // The first Keywords[xx] for the message languages, as GKeyFile picks it
        string key = "Keywords";
        foreach (unowned string language in Intl.get_language_names_with_category("LC_MESSAGES")) {
            var localized_key = "Keywords[%s]".printf(language);
            if (app_info.has_key(localized_key)) {
                key = localized_key;
                break;
            }
        }

        if (app_info.has_key(key)) {
            string[] keywords = app_info.get_string_list(key);
            foreach (unowned string keyword in keywords) {
                if (keyword.contains(";"))
                    return keywords;
            }
        }
        return app_info.get_keywords();
    }

    /**
     * The text the apps page searches besides the app name: the generic name, the
     * keywords and the comment, as the desktop file gives them for the current locale
     *
     * Each part is optional; they are separated by spaces so words do not run together.
     */
    public static string desktop_app_search_text(DesktopAppInfo app_info) {
        string[] parts = {};

        unowned string ? generic_name = app_info.get_generic_name();
        if (generic_name != null)
            parts += generic_name;

        foreach (unowned string keyword in desktop_app_keywords(app_info))
            parts += keyword;

        unowned string ? comment = app_info.get_description();
        if (comment != null)
            parts += comment;

        return string.joinv(" ", parts);
    }

    /**
     * The form in which filtering compares text: compatibility decomposition (NFKD),
     * combining marks dropped, then full Unicode case folding
     *
     * "Café" and "cafe", "Straße" and "strasse", "ﬁle" and "file" have the same folded form.
     */
    public static string fold_text(string text) {
        // NFKD leaves ASCII alone and it has no marks; its case folding is lowering
        bool is_ascii = true;
        for (int i = 0; i < text.length; ++i) {
            if (text.data[i] >= 0x80) {
                is_ascii = false;
                break;
            }
        }
        if (is_ascii)
            return text.ascii_down();

        string decomposed = (text.validate() ? text : text.make_valid()).normalize(-1, NormalizeMode.NFKD);
        var unmarked = new StringBuilder.sized(decomposed.length);
        int index = 0;
        unichar c;
        while (decomposed.get_next_char(ref index, out c)) {
            // ismark(): the nonspacing, spacing and enclosing marks. UnicodeType names the
            // spacing marks SPACING_MARK only in newer Vala bindings.
            if (!c.ismark())
                unmarked.append_unichar(c);
        }
        return unmarked.str.casefold();
    }

    /**
     * Match a filter query against the searchable text of a row
     *
     * The query is split into words at whitespace. A row matches when every
     * word occurs in at least one of its fields, in any order, compared in
     * their folded form (see fold_text()). An empty or blank query matches every row.
     *
     * @param query The text typed in the filter box
     * @param fields The searchable text of the row; null fields are skipped
     * @return true if every word of the query occurs in the fields
     */
    public static bool matches_all_words(string query, string ?[] fields) {
        var folded = new string ?[fields.length];
        for (int i = 0; i < fields.length; ++i)
            folded[i] = fields[i] != null ? fold_text(fields[i]) : null;

        return words_in_fields(query_words(query), folded);
    }

    /**
     * The words of a filter query, folded and split at whitespace
     */
    public static string[] query_words(string query) {
        string[] words = {};
        foreach (unowned string word in fold_text(query).split_set(" \t\r\n")) {
            if (word.length > 0) words += word;
        }
        return words;
    }

    /**
     * Split a filter of the apps page that asks for actions by name, as program:action
     *
     * The text up to the first colon names the program, and the rest, further colons
     * included, the action. Each part is split by query_words().
     *
     * @return false, with no words, if the filter has no colon
     */
    public static bool split_action_query(string query, out string[] program_words, out string[] action_words) {
        int colon = query.index_of_char(':');
        if (colon < 0) {
            program_words = {};
            action_words = {};
            return false;
        }
        program_words = query_words(query.substring(0, colon));
        action_words = query_words(query.substring(colon + 1));
        return true;
    }

    /**
     * matches_all_words() for a single field that is already folded,
     * with the query split by query_words(); for filtering many rows
     */
    public static bool contains_all_words(string folded_field, string[] words) {
        foreach (unowned string word in words) {
            if (!folded_field.contains(word)) return false;
        }
        return true;
    }

    /**
     * True if every word occurs in at least one of the folded fields; null fields are skipped
     */
    public static bool words_in_fields(string[] words, string ?[] folded_fields) {
        foreach (unowned string word in words) {
            bool found = false;
            foreach (unowned string ? field in folded_fields) {
                if (field != null && field.contains(word)) {
                    found = true;
                    break;
                }
            }
            if (!found) return false;
        }
        return true;
    }

    /**
     * True if the characters of word appear in text in the same order, with any
     * number of other characters between them
     */
    public static bool is_subsequence(string word, string text) {
        int word_index = 0, text_index = 0;
        unichar wanted, c;
        if (!word.get_next_char(ref word_index, out wanted))
            return true;
        while (text.get_next_char(ref text_index, out c)) {
            if (c == wanted && !word.get_next_char(ref word_index, out wanted))
                return true;
        }
        return false;
    }

    /**
     * The words of the filter text, split by query_words() once for each new text
     */
    public class QueryWords {
        private string ? text = null;
        private string[] words = {};

        public string[] words_for(string text) {
            if (text != this.text) {
                this.text = text;
                words = query_words(text);
            }
            return words;
        }
    }

    /**
     * The length, in characters, of the shortest stretch of text that holds the
     * characters of word in order, or -1 if there is none
     */
    public static int subsequence_span(string word, string text) {
        var wanted = chars_of(word);
        var chars = chars_of(text);
        if (wanted.length == 0)
            return 0;

        int best = -1;
        for (int start = 0; start < chars.length; ++start) {
            if (chars[start] != wanted[0]) continue;

            // The earliest end for this start
            int matched = 1, end = start + 1;
            for ( ; matched < wanted.length && end < chars.length; ++end) {
                if (chars[end] == wanted[matched]) matched++;
            }
            if (matched < wanted.length)
                break; // a later start cannot hold the word either
            if (best < 0 || end - start < best)
                best = end - start;
        }
        return best;
    }

    /**
     * The summed spans (see subsequence_span()) of the words in the folded fields, each
     * word taking its shortest span in any field, or -1 if a word is a subsequence of
     * none of them; null fields are skipped
     */
    public static int words_subsequence_span(string[] words, string ?[] folded_fields) {
        int total = 0;
        foreach (unowned string word in words) {
            int shortest = -1;
            foreach (unowned string ? field in folded_fields) {
                if (field == null) continue;
                int span = subsequence_span(word, field);
                if (span >= 0 && (shortest < 0 || span < shortest))
                    shortest = span;
            }
            if (shortest < 0)
                return -1;
            total += shortest;
        }
        return total;
    }

    /**
     * How a row matches the words of a filter
     */
    public enum MatchKind {
        // Not shown
        NONE,
        // Every word occurs in one of the row's fields
        WORDS,
        // Only by subsequence, with subsequence matching on
        SUBSEQUENCE
    }

    /**
     * Match the words of a filter against a row's folded fields
     *
     * @param words The filter, split by query_words(); an empty list matches every row
     * @param fields The fields the words are looked for in
     * @param main_fields The fields subsequence matching looks in
     * @param subsequence True if subsequence matching is switched on
     * @param span For MatchKind.SUBSEQUENCE the summed spans, see words_subsequence_span(); else 0
     */
    public static MatchKind match_words(string[] words, string ?[] fields, string ?[] main_fields, bool subsequence, out int span) {
        span = 0;
        if (words_in_fields(words, fields))
            return MatchKind.WORDS;
        if (subsequence) {
            span = words_subsequence_span(words, main_fields);
            if (span >= 0)
                return MatchKind.SUBSEQUENCE;
            span = 0;
        }
        return MatchKind.NONE;
    }

    /**
     * Order two rows of the windows or keybindings page: rows that match only by
     * subsequence after the others, and among them shorter summed spans first; then
     * the page's usual order, by the given text as GTK sorts strings
     */
    public static int compare_matched_rows(MatchKind kind_a, int span_a, string ? text_a,
                                           MatchKind kind_b, int span_b, string ? text_b) {
        bool a_later = kind_a == MatchKind.SUBSEQUENCE;
        bool b_later = kind_b == MatchKind.SUBSEQUENCE;
        if (a_later != b_later)
            return a_later ? 1 : -1;
        if (a_later && span_a != span_b)
            return span_a < span_b ? -1 : 1;
        return (text_a ?? "").collate(text_b ?? "");
    }

    /**
     * The groups the apps page orders filtered rows in, best first. NONE is not shown.
     */
    public enum AppTier {
        NONE,
        // The name is the filter
        EXACT,
        // The name starts with the filter
        PREFIX,
        // Every word starts a word of the name
        WORD_STARTS,
        // Every word occurs in the name
        IN_NAME,
        // Every word occurs in the name or the generic name
        IN_GENERIC_NAME,
        // A keyword or the comment is needed for some word
        IN_OTHER_FIELDS,
        // Only by subsequence of the name, with subsequence matching on
        SUBSEQUENCE
    }

    /**
     * The words of a folded text: its longest runs of letters and digits
     */
    public static string[] text_words(string text) {
        string[] words = {};
        var word = new StringBuilder();
        int index = 0;
        unichar c;
        while (text.get_next_char(ref index, out c)) {
            if (c.isalpha() || c.isdigit()) {
                word.append_unichar(c);
            } else if (word.len > 0) {
                words += word.str;
                word.truncate();
            }
        }
        if (word.len > 0)
            words += word.str;
        return words;
    }

    /**
     * The fields of a desktop app that filtering on the apps page may use
     */
    [Flags]
    public enum AppField {
        NAME,
        GENERIC_NAME,
        KEYWORDS,
        COMMENT;

        public const AppField ALL = NAME | GENERIC_NAME | KEYWORDS | COMMENT;

        /**
         * The fields named in a match-fields setting; unknown names are ignored
         */
        public static AppField from_names(string[] names) {
            AppField fields = 0;
            foreach (unowned string field_name in names) {
                switch (field_name) {
                    case "name":
                        fields |= NAME;
                        break;
                    case "generic-name":
                        fields |= GENERIC_NAME;
                        break;
                    case "keywords":
                        fields |= KEYWORDS;
                        break;
                    case "comment":
                        fields |= COMMENT;
                        break;
                    default:
                        break;
                }
            }
            return fields;
        }
    }

    /**
     * A row of the apps page as it is matched: a desktop app or one of its actions, with
     * the key its launches are counted under, the folded text, and the tier the row has
     * for the current filter
     */
    public class AppMatch : GLib.Object {
        public string id { get; private set; }
        // Folded name; subsequence matching and ordering use it whatever the fields
        public string name { get; private set; }
        // For the row of a desktop action, the row of its app; null for the row of an app
        public AppMatch ? app { get; private set; }
        // Folded fields the word rule may use, or null for those it may not
        private string ? matched_name;
        private string ? generic_name;
        private string ? keywords;
        private string ? comment;
        // Folded name of the desktop action of the row, null for the row of the app itself
        private string ? action_name;
        // For the row of an action: the words of the row text joined by single spaces, so
        // "Firefox: New Window" is "firefox new window", which a filter typed without the colon gives
        private string ? action_row_words;

        public AppTier tier { get; private set; default = AppTier.NONE; }
        // For AppTier.SUBSEQUENCE: the summed spans of the words in the name, see subsequence_span()
        public int span { get; private set; default = 0; }
        // Hidden while the launcher runs (Ctrl+Delete): never shown again
        public bool removed { get; set; default = false; }

        /**
         * @param id The key the row's launches are counted under: the desktop id (see launch_history_key())
         * @param name The text of the row: the app name
         * @param keywords The keywords joined with spaces, or null
         * @param fields The fields filtering may use
         */
        public AppMatch (string id, string name, string ? generic_name, string ? keywords, string ? comment,
                         AppField fields = AppField.ALL) {
            this.id = id;
            this.name = fold_text(name);
            this.matched_name = AppField.NAME in fields ? this.name : null;
            this.generic_name = generic_name != null && AppField.GENERIC_NAME in fields ? fold_text(generic_name) : null;
            this.keywords = keywords != null && AppField.KEYWORDS in fields ? fold_text(keywords) : null;
            this.comment = comment != null && AppField.COMMENT in fields ? fold_text(comment) : null;
        }

        /**
         * The row of a desktop action of app: its text for matching is "App: Action", though
         * the row shows only the action name under the row of the app; its other fields are
         * the app's, and its launches are counted under <desktop id>#<action id>
         *
         * One word of a filter must occur in the action name and not in the app name, so the
         * row is only listed for a filter that names the action rather than the app.
         */
        public AppMatch.for_action (AppMatch app, string action_id, string action_name) {
            this.id = launch_history_key(app.id, action_id);
            this.app = app;
            this.action_name = fold_text(action_name);
            // The folded form of "App: Action": folding leaves the colon and the space alone
            this.name = app.name + ": " + this.action_name;
            this.action_row_words = string.joinv(" ", text_words(this.name));
            this.matched_name = app.matched_name != null ? this.name : null;
            this.generic_name = app.generic_name;
            this.keywords = app.keywords;
            this.comment = app.comment;
        }

        /**
         * Set tier and span for a filter
         *
         * @param words The filter, split by query_words()
         * @param subsequence True if subsequence matching is switched on
         */
        public void rank(string[] words, bool subsequence) {
            tier = compute_tier(words, subsequence);
        }

        // True for the row of a desktop action rather than of the app itself
        public bool is_action {
            get { return action_name != null; }
        }

        /**
         * True for the row of an action whose name holds every word, as the part of a filter
         * after a colon asks; there is no subsequence matching here
         *
         * @param words That part of the filter, split by query_words()
         */
        public bool names_action_with(string[] words) {
            return action_name != null && contains_all_words(action_name, words);
        }

        private AppTier compute_tier(string[] words, bool subsequence) {
            span = 0;
            if (words.length == 0)
                return AppTier.NONE;
            if (action_name != null && !names_action(words))
                return AppTier.NONE;

            if (matched_name != null) {
                string query = string.joinv(" ", words);
                // An action row is also equal to a filter that is the action name alone or the
                // row text without its colon, and starts with the row text without its colon:
                // "firefox new window" and "new window" find New Window before New Private Window
                if (name == query || (action_name != null && (action_name == query || action_row_words == query)))
                    return AppTier.EXACT;
                if (name.has_prefix(query) || (action_row_words != null && action_row_words.has_prefix(query)))
                    return AppTier.PREFIX;
                if (starts_name_words(words))
                    return AppTier.WORD_STARTS;
                if (contains_all_words(name, words))
                    return AppTier.IN_NAME;
            }
            if (words_in_fields(words, { matched_name, generic_name }))
                return AppTier.IN_GENERIC_NAME;
            if (words_in_fields(words, { matched_name, generic_name, keywords, comment }))
                return AppTier.IN_OTHER_FIELDS;

            if (subsequence) {
                int total = words_subsequence_span(words, { name });
                if (total >= 0) {
                    span = total;
                    return AppTier.SUBSEQUENCE;
                }
            }
            return AppTier.NONE;
        }

        // True if one of the words occurs in the action name but not in the app name
        private bool names_action(string[] words) {
            foreach (unowned string word in words) {
                if (action_name.contains(word) && !app.name.contains(word))
                    return true;
            }
            return false;
        }

        private bool starts_name_words(string[] words) {
            var name_words = text_words(name);
            foreach (unowned string word in words) {
                bool found = false;
                foreach (unowned string name_word in name_words) {
                    if (name_word.has_prefix(word)) {
                        found = true;
                        break;
                    }
                }
                if (!found) return false;
            }
            return true;
        }
    }

    /**
     * Order two apps ranked for the same, non-empty filter
     *
     * Lower tiers first. Inside a tier favourites come first, by name; then
     * the app launched more often, except that subsequence matches go by span first; then
     * the folded names in code-point order, then the desktop ids.
     *
     * @param favorite_ranks The favourites' places, from rank_favorites(), or null for none
     * @return a negative value if a comes first, a positive one if b does, 0 if equal
     */
    public static int compare_app_matches(AppMatch a, AppMatch b, HashTable<string, int> launch_counts,
                                          HashTable<string, int> ? favorite_ranks = null) {
        if (a.tier != b.tier)
            return a.tier < b.tier ? -1 : 1;

        // An action ranks as a favourite when its app is one, and by its app's name
        if (favorite_ranks != null) {
            unowned AppMatch app_a = a.app ?? a;
            unowned AppMatch app_b = b.app ?? b;
            int by_favorite = compare_favorites(app_a.id, app_a.name, app_b.id, app_b.name, favorite_ranks);
            if (by_favorite != 0)
                return by_favorite;
        }

        if (a.tier == AppTier.SUBSEQUENCE && a.span != b.span)
            return a.span < b.span ? -1 : 1;

        int a_count = launch_counts.get(a.id);
        int b_count = launch_counts.get(b.id);
        if (a_count != b_count)
            return a_count > b_count ? -1 : 1;

        int by_name = strcmp(a.name, b.name);
        if (by_name != 0)
            return by_name < 0 ? -1 : 1;

        int by_id = strcmp(a.id, b.id);
        return by_id < 0 ? -1 : (by_id > 0 ? 1 : 0);
    }

    /**
     * The place of each desktop id in the favorite-apps list, counted from 0; an id
     * listed more than once has the place of its first entry
     */
    public static HashTable<string, int> rank_favorites(string[] favorites) {
        var ranks = new HashTable<string, int>(str_hash, str_equal);
        for (int i = 0; i < favorites.length; ++i) {
            if (!ranks.contains(favorites[i]))
                ranks.insert(favorites[i], i);
        }
        return ranks;
    }

    /**
     * Order two apps as favourites: a favourite before an app that is not one, and
     * favourites by name, alphabetically: the folded names in code-point order, then the
     * desktop ids. The order of the favorite-apps list does not count.
     *
     * @param a_name The name of app a, folded with fold_text()
     * @param b_name The name of app b, folded with fold_text()
     * @param favorite_ranks The favourites, from rank_favorites()
     * @return a negative value if a comes first, a positive one if b does, 0 if neither
     *         is a favourite or both are the same one
     */
    public static int compare_favorites(string a_id, string a_name, string b_id, string b_name,
                                        HashTable<string, int> favorite_ranks) {
        bool a_favorite = favorite_ranks.contains(a_id);
        bool b_favorite = favorite_ranks.contains(b_id);
        if (a_favorite != b_favorite)
            return a_favorite ? -1 : 1;
        if (!a_favorite)
            return 0;

        int by_name = strcmp(a_name, b_name);
        if (by_name != 0)
            return by_name < 0 ? -1 : 1;
        int by_id = strcmp(a_id, b_id);
        return by_id < 0 ? -1 : (by_id > 0 ? 1 : 0);
    }

    /**
     * The favorite-apps list with each desktop id once, at the place of its first entry;
     * the ids keep their order, including those of apps that are not shown
     */
    public static string[] unique_favorites(string[] favorites) {
        var ranks = rank_favorites(favorites);
        string[] unique = {};
        for (int i = 0; i < favorites.length; ++i) {
            if (ranks.get(favorites[i]) == i)
                unique += favorites[i];
        }
        return unique;
    }

    /**
     * The favorite-apps list after pinning or unpinning an app: an id that is listed
     * leaves the list, every entry of it, and one that is not is added at the end
     *
     * @return the new list, with each id once, as unique_favorites() gives it
     */
    public static string[] toggle_favorite(string[] favorites, string id) {
        string[] toggled = {};
        foreach (unowned string favorite in unique_favorites(favorites)) {
            if (favorite != id)
                toggled += favorite;
        }
        if (!(id in favorites))
            toggled += id;
        return toggled;
    }

    /**
     * The workspace a launch on a new workspace goes to, by the rule of Regolith's
     * next-free-workspace shortcut: the smallest positive number that no workspace has
     *
     * @param taken The number of each workspace the window manager reports; the
     *              workspaces whose names start with no number have none below 1
     */
    public static int next_free_workspace_number(int[] taken) {
        int number = 1;
        while (number in taken)
            number++;
        return number;
    }

    /**
     * The resource that names a workspace number in a Regolith session, with the number
     * written with at least two digits: wm.workspace.03.name for workspace 3
     */
    public static string workspace_name_resource(int number) {
        return "wm.workspace.%02d.name".printf(number);
    }

    /**
     * A workspace name quoted as one argument of a window manager command
     *
     * i3 takes the name inside double quotes, with double quotes and backslashes escaped.
     * sway keeps such backslashes in the name, so there a name holding a double quote
     * goes inside single quotes instead.
     */
    public static string quote_workspace_name(string name, string wm_name) {
        if (wm_name != "sway")
            return "\"" + name.replace("\\", "\\\\").replace("\"", "\\\"") + "\"";
        if (name.contains("\""))
            return "'" + name + "'";
        return "\"" + name + "\"";
    }

    /**
     * The resources sway-regolith reads set_from_resource values from: the trawl
     * service on the session bus. Empty when trawl is not running, in which case
     * sway uses each set_from_resource default.
     */
    public static async HashTable<string, string> read_trawl_resources() {
        try {
            var bus = yield Bus.get(BusType.SESSION);
            var reply = yield bus.call(
                TRAWL_BUS_NAME, TRAWL_OBJECT_PATH,
                "org.freedesktop.DBus.Properties", "Get",
                new Variant("(ss)", TRAWL_INTERFACE, "Resources"),
                new VariantType("(v)"), DBusCallFlags.NO_AUTO_START, 1000, null);
            return trawl_resources_from_reply(reply);
        } catch (GLib.Error err) {
            debug("No trawl resources: %s", err.message);
        }
        return new HashTable<string, string> (str_hash, str_equal);
    }

    /**
     * The value of a resource in an X resource database, as Xlib reads it, or null
     * when the resource is not set
     *
     * @param database The database text, as xrdb stores it on the display, or null
     */
    public static string ? lookup_x_resource(string ? database, string name) {
        if (database == null)
            return null;

        Xrm.initialize();
        var resources = Xrm.Database.from_string(database);
        if (resources == null)
            return null;
        unowned string ? type;
        Xrm.Value value;
        if (!resources.get_resource(name, name, out type, out value))
            return null;
        return ((string) value.addr).dup();
    }

    /**
     * The value of a resource in the X resource database of the display, the one
     * xrdb loads, or null when the resource is not set or the display is not X11
     */
    public static string ? read_x_resource(Gdk.Display display, string name) {
        var x11_display = display as Gdk.X11.Display;
        if (x11_display == null)
            return null;
        return lookup_x_resource(Xrm.resource_manager_string(x11_display.get_xdisplay()), name);
    }

    /**
     * True if the desktop id equals one of the patterns or fits it, where * stands
     * for any run of characters and ? for exactly one character
     */
    public static bool is_hidden_app(string id, string[] patterns) {
        foreach (unowned string pattern in patterns) {
            if (id == pattern || PatternSpec.match_simple(pattern, id))
                return true;
        }
        return false;
    }

    // Gtk.Entry counts positions in characters; Vala string indexes count bytes

    private static unichar[] chars_of(string text) {
        unichar[] chars = {};
        int index = 0;
        unichar c;
        while (text.get_next_char(ref index, out c))
            chars += c;
        return chars;
    }

    private static bool is_word_break(unichar c) {
        return c.isspace() || c.ispunct();
    }

    /**
     * The entry position Ctrl+w moves to: the start of the next word, or the end of the text
     *
     * @param pos A position in characters, as Gtk.Entry.get_position() gives it
     * @return A position in characters
     */
    public static int next_word_start(string text, int pos) {
        var chars = chars_of(text);
        bool found_word_break = false;

        for (int i = pos; i < chars.length; i++) {
            if (is_word_break(chars[i]))
                found_word_break = true;
            else if (found_word_break)
                return i;
        }

        return chars.length;
    }

    /**
     * The entry position Ctrl+b moves to: the start of the word before the one at pos, or 0
     *
     * @param pos A position in characters, as Gtk.Entry.get_position() gives it
     * @return A position in characters
     */
    public static int previous_word_start(string text, int pos) {
        var chars = chars_of(text);

        // Start of the word the position is in
        int start = int.min(pos, chars.length);
        while (start > 0 && !is_word_break(chars[start - 1]))
            start--;

        bool found_word = false;
        for (int i = start - 1; i >= 0; i--) {
            if (!is_word_break(chars[i]))
                found_word = true;
            else if (found_word)
                return i + 1;
        }

        return 0;
    }

    /**
     * The text between two entry positions, which count characters
     */
    public static string substring_chars(string text, int start, int end) {
        long start_byte = text.index_of_nth_char(start);
        return text.substring(start_byte, text.index_of_nth_char(end) - start_byte);
    }

    // A directory without the separators at its end, as GLib joins it into desktop file paths
    private static string trim_dir(string dir) {
        string trimmed = dir;
        while (trimmed.length > 1 && trimmed.has_suffix("/"))
            trimmed = trimmed.substring(0, trimmed.length - 1);
        return trimmed;
    }

    /**
     * The data directory a desktop file was read from: the one of data_dirs whose
     * applications folder holds the file (the longest, when they nest), or null
     *
     * @param data_dirs The user data directory and the system data directories, the
     *                  directories GLib reads desktop files from
     */
    public static string ? desktop_file_data_dir(string filename, string[] data_dirs) {
        string ? found = null;
        foreach (var dir in data_dirs) {
            string data_dir = trim_dir(dir);
            if (data_dir == "")
                continue;
            if (filename.has_prefix(Path.build_filename(data_dir, "applications") + "/")
                && (found == null || data_dir.length > found.length))
                found = data_dir;
        }
        return found;
    }

    /**
     * A short name for the place desktop files of a data directory come from, to tell
     * apart apps of the same name: "System", "/usr/local", "~/.local", "Flatpak",
     * "Flatpak (user)", "Snap", or else the directory, with the home folder as "~"
     */
    public static string data_dir_label(string data_dir, string user_data_dir, string home_dir) {
        string dir = trim_dir(data_dir);
        string home = trim_dir(home_dir);
        bool in_home = home != "/" && home != "" && dir.has_prefix(home + "/");

        if (dir.has_suffix("/flatpak/exports/share"))
            return in_home || dir == Path.build_filename(trim_dir(user_data_dir), "flatpak", "exports", "share")
                   ? "Flatpak (user)" : "Flatpak";
        if (dir == "/var/lib/snapd/desktop")
            return "Snap";
        if (dir == "/usr/share")
            return "System";
        if (dir == "/usr/local/share")
            return "/usr/local";
        if (dir == trim_dir(user_data_dir) && dir == Path.build_filename(home, ".local", "share"))
            return "~/.local";
        if (in_home)
            return "~" + dir.substring(home.length);
        return dir;
    }

    /**
     * Which apps the list shows where they come from: those that share their name with
     * another app from a different place. Names compare the way filtering folds them.
     *
     * @param names The names of the apps as listed
     * @param origins Where each app comes from, such as its data directory, or null when
     *                that is not known; such apps are never marked
     * @return For each app, whether its origin is shown
     */
    public static bool[] apps_needing_origin(string[] names, string ? [] origins) {
        var first_origin = new HashTable<string, string>(str_hash, str_equal);
        var mixed = new GenericSet<string>(str_hash, str_equal);
        var keys = new string[names.length];

        for (int i = 0; i < names.length; ++i) {
            keys[i] = fold_text(names[i].strip());
            if (origins[i] == null)
                continue;
            string ? first = first_origin.lookup(keys[i]);
            if (first == null)
                first_origin.insert(keys[i], origins[i]);
            else if (first != origins[i])
                mixed.add(keys[i]);
        }

        var result = new bool[names.length];
        for (int i = 0; i < names.length; ++i)
            result[i] = origins[i] != null && mixed.contains(keys[i]);
        return result;
    }

    /**
     * The Pango markup of an app's row: its name, then, when origin is not null, the
     * origin in smaller, dimmed text. Without an origin it shows exactly as the plain name.
     */
    public static string app_row_markup(string name, string ? origin) {
        string markup = Markup.escape_text(name);
        if (origin == null)
            return markup;
        // An em space apart; dimmed as GTK's dim-label class does (opacity 0.55)
        return markup + "\u2003<span size=\"smaller\" alpha=\"55%\">" + Markup.escape_text(origin) + "</span>";
    }
}
