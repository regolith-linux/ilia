namespace Ilia {
    /**
     * Takes a press on a list of apps before AppRowClicks follows it as a click, such as one on
     * a control drawn in a row; true when it took the press
     */
    public delegate bool RowPressFilter(Gdk.EventButton event);

    /**
     * Follows the clicks on the rows of a list of apps: clicked is emitted for the row the
     * primary button was pressed and released on, shifted when Shift was held, which launches
     * it on the other GPU
     *
     * The tree view does not activate rows for clicks with Shift held, which it takes to
     * extend the selection, and its own single-click activation needs the row to be
     * highlighted under the pointer, which it may not be under an X11 pointer grab; so clicks
     * are followed here as well. Shift+click does not change the selection.
     *
     * A press that the press filter takes is not followed, and the tree view does not see it.
     */
    public class AppRowClicks : GLib.Object {
        public signal void clicked(Gtk.TreePath path, bool shifted);

        private Gtk.TreeView item_view;
        // The row the primary button was pressed on, and whether Shift was held
        private Gtk.TreePath ? clicked_path = null;
        private bool clicked_shifted = false;
        private RowPressFilter ? press_filter;

        public AppRowClicks (Gtk.TreeView item_view, owned RowPressFilter ? press_filter = null) {
            this.item_view = item_view;
            this.press_filter = (owned) press_filter;
            item_view.button_press_event.connect(on_button_pressed);
            item_view.button_release_event.connect(on_button_released);
        }

        private Gtk.TreePath ? row_at(Gdk.EventButton event) {
            if (event.window != item_view.get_bin_window())
                return null;
            Gtk.TreePath ? row_path = null;
            if (!item_view.get_path_at_pos((int) event.x, (int) event.y, out row_path, null, null, null))
                return null;
            return row_path;
        }

        private bool on_button_pressed(Gdk.EventButton event) {
            if (event.button != Gdk.BUTTON_PRIMARY)
                return false;
            if (press_filter != null && press_filter(event)) {
                clicked_path = null;
                return true;
            }
            if (event.type != Gdk.EventType.BUTTON_PRESS)
                return false;

            clicked_path = row_at(event);
            clicked_shifted = only_shift(event.state);
            // Shift+click does not change the selection
            return clicked_shifted;
        }

        private bool on_button_released(Gdk.EventButton event) {
            if (event.button != Gdk.BUTTON_PRIMARY || clicked_path == null)
                return false;

            var pressed_path = (owned) clicked_path;
            var released_path = row_at(event);
            if (released_path != null && released_path.compare(pressed_path) == 0)
                clicked(released_path, clicked_shifted);
            return false;
        }
    }

    /**
     * Starts desktop apps and their actions for a page, as the apps page does, records each
     * launch in the launch history, and closes ilia
     *
     * Only one app or action is started: a double click activates a row twice.
     */
    public class AppLauncher : GLib.Object {
        // The message bus itself, which starts apps from their service files
        private const string DBUS_NAME = "org.freedesktop.DBus";
        private const string DBUS_PATH = "/org/freedesktop/DBus";
        // Time an app has to answer an activation request before the page closes
        private const int ACTIVATE_TIMEOUT_MS = 3000;
        // Longest a launch waits for the GPU information, from the key press or click
        private const int GPU_INFO_TIMEOUT_MS = 2000;

        private GLib.Settings settings;
        private SessionContoller session_controller;
        // Set once an app is launched; the page closes afterwards
        private bool launching = false;
        // The GPUs and the environment that starts a program on the other one
        private SwitcherooGpus gpus = new SwitcherooGpus();

        /*
         * The GPU information is asked for here, so that the answer is there when a launch
         * needs it
         */
        public AppLauncher (GLib.Settings settings, SessionContoller session_controller) {
            this.settings = settings;
            this.session_controller = session_controller;
            gpus.start.begin();
        }

        /**
         * Launch a desktop app, unless one was launched already, then close
         *
         * The app runs in its own systemd scope (see get_desktop_launch_argv()); a
         * DBusActivatable app is asked over the session bus instead.
         *
         * An app that prefers the other GPU is started with the variables that select it.
         * A shifted launch (Shift+Enter, Shift+click) does the opposite on a machine with two
         * GPUs, and is a plain launch when that is not known to be the case.
         */
        public void launch(DesktopAppInfo app_info, bool shifted = false) {
            if (launching)
                return;
            launching = true;
            int64 pressed_at = get_monotonic_time();

            bool prefers = prefers_non_default_gpu(app_info);
            // The variables never apply to an app that is only started over the bus
            bool can_take_variables = get_dbus_activation_name(app_info) == null || has_desktop_exec(app_info);
            if ((!prefers && !shifted) || !can_take_variables) {
                start_app(app_info, null, ACTIVATE_TIMEOUT_MS);
                return;
            }
            launch_with_gpu_choice.begin(app_info, prefers, shifted, pressed_at);
        }

        private async void launch_with_gpu_choice(DesktopAppInfo app_info, bool prefers, bool shifted, int64 pressed_at) {
            bool known = yield gpus.wait(pressed_at + GPU_INFO_TIMEOUT_MS * 1000);
            // The time waited counts towards the time the page stays open after the key press or click
            int waited_ms = (int) ((get_monotonic_time() - pressed_at) / 1000);

            bool other_gpu = prefers;
            if (shifted && known && gpus.has_dual_gpu() == true)
                other_gpu = !prefers;

            string[] ? environment = null;
            if (other_gpu && known && gpus.other_gpu_env().length > 0)
                environment = gpus.other_gpu_env();
            start_app(app_info, environment, int.max(ACTIVATE_TIMEOUT_MS - waited_ms, 1));
        }

        /*
         * Start an app, with the variables in environment (names and values in turn) added to
         * its environment when that is not null. An app started over the bus is activated,
         * unless it gets variables and has an Exec key, which is then used instead; a running
         * app has activate_timeout_ms to answer.
         */
        private void start_app(DesktopAppInfo app_info, string[] ? environment, int activate_timeout_ms) {
            string ? bus_name = get_dbus_activation_name(app_info);
            if (bus_name != null && (environment == null || !has_desktop_exec(app_info))) {
                activate_app.begin(app_info, bus_name, activate_timeout_ms);
                return;
            }

            try {
                bool launched = true;
                string[] ? terminal = needs_terminal(app_info) ? get_terminal_argv() : null;
                if (needs_terminal(app_info) && terminal == null) {
                    // GLib picks a terminal it knows, and runs the entry outside a scope
                    AppLaunchContext ? context = CallerEnvironment.create_launch_context();
                    if (environment != null) {
                        if (context == null)
                            context = new AppLaunchContext();
                        for (int i = 0; i + 1 < environment.length; i += 2)
                            if (is_environment_name(environment[i]))
                                context.setenv(environment[i], environment[i + 1]);
                    }
                    launched = app_info.launch(null, context);
                } else {
                    string[] ? envp = CallerEnvironment.get_environ();
                    if (environment != null)
                        envp = environ_with_variables(envp ?? Environ.get(), environment);
                    Pid pid;
                    Process.spawn_async(get_desktop_working_directory(app_info),
                                        get_desktop_launch_argv(app_info, app_info.get_commandline() ?? "", terminal),
                                        envp, CallerEnvironment.search_path_flags(), null, out pid);
                }

                if (launched)
                    record_launch(settings, launch_history_key(app_info.get_id(), null));
                else
                    stderr.printf("Failed to launch %s\n", app_info.get_name());
            } catch (GLib.Error e) {
                stderr.printf("Failed to launch %s: %s\n", app_info.get_name(), e.message);
            }
            session_controller.quit();
        }

        /*
         * Start a DBusActivatable app over the session bus, with Activate on its
         * org.freedesktop.Application interface, as the Desktop Entry Specification describes
         */
        private async void activate_app(DesktopAppInfo app_info, string bus_name, int timeout_ms) {
            // Keep running until the app answers, also once the window has closed on losing the
            // focus, as it does when the launch has switched the workspace
            var application = GLib.Application.get_default();
            application.hold();
            try {
                var bus = yield Bus.get(BusType.SESSION);

                // Have the bus start the app first if it is not running: a message that waits
                // for its destination to start is dropped once the sender has disconnected.
                var has_owner = yield bus.call(DBUS_NAME, DBUS_PATH, DBUS_NAME, "NameHasOwner",
                                               new Variant("(s)", bus_name), new VariantType("(b)"),
                                               DBusCallFlags.NONE, -1);

                if (!has_owner.get_child_value(0).get_boolean())
                    yield bus.call(DBUS_NAME, DBUS_PATH, DBUS_NAME, "StartServiceByName",
                                   new Variant("(su)", bus_name, (uint32) 0), new VariantType("(u)"),
                                   DBusCallFlags.NONE, -1);

                var platform_data = new VariantBuilder(new VariantType("a{sv}"));
                yield bus.call(bus_name, get_dbus_activation_path(bus_name), "org.freedesktop.Application",
                               "Activate", new Variant("(a{sv})", platform_data),
                               null, DBusCallFlags.NO_AUTO_START, timeout_ms);

                record_launch(settings, launch_history_key(app_info.get_id(), null));
            } catch (GLib.Error e) {
                stderr.printf("Failed to activate %s: %s\n", app_info.get_name(), e.message);
            }
            session_controller.quit();
            application.release();
        }

        /*
         * Start an action of a desktop app, unless an app or action was started already, then close
         *
         * The action's command runs in its own scope, as the app does. A DBusActivatable app is
         * asked over the session bus instead, and its command is not used. Its launches are
         * recorded under <desktop id>#<action id>.
         */
        public void launch_action(DesktopAppInfo app_info, DesktopAction action) {
            if (launching)
                return;
            launching = true;
            start_action(app_info, action);
        }

        private void start_action(DesktopAppInfo app_info, DesktopAction action) {
            string ? bus_name = get_dbus_activation_name(app_info);
            if (bus_name != null) {
                activate_action.begin(app_info, action, bus_name);
                return;
            }

            string[] ? terminal = needs_terminal(app_info) ? get_terminal_argv() : null;
            if (needs_terminal(app_info) && terminal == null) {
                // GLib picks a terminal it knows, and runs the action outside a scope, as for the app
                app_info.launch_action(action.id, CallerEnvironment.create_launch_context() ?? new AppLaunchContext());
                record_launch(settings, launch_history_key(app_info.get_id(), action.id));
                session_controller.quit();
                return;
            }

            try {
                Process.spawn_async(get_desktop_working_directory(app_info),
                                    get_desktop_launch_argv(app_info, action.exec, terminal),
                                    CallerEnvironment.get_environ(), CallerEnvironment.search_path_flags(), null, null);
                record_launch(settings, launch_history_key(app_info.get_id(), action.id));
            } catch (GLib.Error e) {
                stderr.printf("Failed to launch %s: %s\n", action.name, e.message);
            }
            session_controller.quit();
        }

        /**
         * Launch a desktop app, or one of its actions, on the next free workspace, unless an
         * app or action was started already, then close
         *
         * The window manager wm_name switches to the workspace with the lowest number that no
         * workspace has, which the switch creates, named by its wm.workspace.NN.name resource:
         * under sway the resources trawl serves, elsewhere those of the X resource database of
         * display. The app then starts there as launch() or launch_action() starts it.
         */
        public void launch_on_new_workspace(DesktopAppInfo app_info, DesktopAction ? action, string wm_name, Gdk.Display display) {
            if (launching)
                return;
            launching = true;
            launch_on_new_workspace_async.begin(app_info, action, wm_name, display, get_monotonic_time());
        }

        private async void launch_on_new_workspace_async(DesktopAppInfo app_info, DesktopAction ? action, string wm_name, Gdk.Display display, int64 pressed_at) {
            // Choose the GPU as Enter does, before the switch takes the focus from the window;
            // as with Enter, actions start without the variables
            string[] ? environment = null;
            bool can_take_variables = get_dbus_activation_name(app_info) == null || has_desktop_exec(app_info);
            if (action == null && prefers_non_default_gpu(app_info) && can_take_variables) {
                bool known = yield gpus.wait(pressed_at + GPU_INFO_TIMEOUT_MS * 1000);
                if (known && gpus.other_gpu_env().length > 0)
                    environment = gpus.other_gpu_env();
            }
            int waited_ms = (int) ((get_monotonic_time() - pressed_at) / 1000);

            // Read first: no other window manager request may come between finding the free
            // number and switching to it
            HashTable<string, string> ? trawl_resources = null;
            if (wm_name == "sway")
                trawl_resources = yield read_trawl_resources();

            try {
                var ipc = new IPCClient(wm_name);
                int[] taken = {};
                foreach (var workspace in ipc.getWorkspaces())
                    taken += workspace.num;
                int number = next_free_workspace_number(taken);

                string resource = workspace_name_resource(number);
                string ? name = trawl_resources != null ? trawl_resources.get(resource) : read_x_resource(display, resource);
                if (name == null || name == "")
                    name = number.to_string();

                // The window manager answers once it has switched, so the app opens there
                ipc.runCommand("workspace number " + quote_workspace_name(name, wm_name));
            } catch (GLib.Error e) {
                stderr.printf("Failed to switch to a new workspace: %s\n", e.message);
            }
            if (action != null)
                start_action(app_info, action);
            else
                start_app(app_info, environment, int.max(ACTIVATE_TIMEOUT_MS - waited_ms, 1));
        }

        /*
         * Start an action of a DBusActivatable app with ActivateAction on its
         * org.freedesktop.Application interface, as the Desktop Entry Specification describes
         */
        private async void activate_action(DesktopAppInfo app_info, DesktopAction action, string bus_name) {
            // Keep running until the app answers, as activate_app() does
            var application = GLib.Application.get_default();
            application.hold();
            try {
                var bus = yield Bus.get(BusType.SESSION);

                // Have the bus start the app first if it is not running: a message that waits
                // for its destination to start is dropped once the sender has disconnected.
                var has_owner = yield bus.call(DBUS_NAME, DBUS_PATH, DBUS_NAME, "NameHasOwner",
                                               new Variant("(s)", bus_name), new VariantType("(b)"),
                                               DBusCallFlags.NONE, -1);

                if (!has_owner.get_child_value(0).get_boolean())
                    yield bus.call(DBUS_NAME, DBUS_PATH, DBUS_NAME, "StartServiceByName",
                                   new Variant("(su)", bus_name, (uint32) 0), new VariantType("(u)"),
                                   DBusCallFlags.NONE, -1);

                var parameters = new VariantBuilder(new VariantType("av"));
                var platform_data = new VariantBuilder(new VariantType("a{sv}"));
                yield bus.call(bus_name, get_dbus_activation_path(bus_name), "org.freedesktop.Application",
                               "ActivateAction", new Variant("(sava{sv})", action.id, parameters, platform_data),
                               null, DBusCallFlags.NO_AUTO_START, ACTIVATE_TIMEOUT_MS);

                record_launch(settings, launch_history_key(app_info.get_id(), action.id));
            } catch (GLib.Error e) {
                stderr.printf("Failed to activate %s: %s\n", action.name, e.message);
            }
            session_controller.quit();
            application.release();
        }
    }
}
