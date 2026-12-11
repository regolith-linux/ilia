using Gtk;

// Default style
char * default_css = """
                .root_box {
                    margin: 8px;
                }

                window {
                    border-style: dotted;
                    border-width: 1px;
                }

                .filter_entry {
                    border: none;
                    background: none;
                    min-height: 36px;
                    min-width: 320px;
                }

                .notebook {
                    border: none;
                }

                .keybindings {
                    font-family: monospace;
                }
            """;

namespace Ilia {
    // Lets a new instance ask which page the running one is showing
    [DBus (name = "org.regolith.launcher.State")]
    interface RunningState : GLib.Object {
        public abstract string active_page() throws GLib.Error;
    }

    class RunningStateService : GLib.Object, RunningState {
        private unowned Application app;

        public RunningStateService(Application app) {
            this.app = app;
        }

        public string active_page() {
            return app.active_page();
        }
    }

    class Application : Gtk.Application {
        private GLib.HashTable<string, string ?> arg_map;
        private Ilia.DialogWindow window;
        private DBusConnection ? system_bus = null;
        private RunningStateService ? running_state = null;
        // Decided in local_command_line, before the base call replaces the running instance, and read in activate
        private bool toggle_close = false;

        public Application () {
            Object(
                application_id: "org.regolith.launcher",
                flags: ApplicationFlags.REPLACE | ApplicationFlags.ALLOW_REPLACEMENT
            );
        }

        protected override bool local_command_line(ref unowned string[] args, out int exit_status) {
            this.arg_map = parse_args(args);
            if (arg_map.contains("-h") || arg_map.contains("--help")) print_help_and_exit();
            if (arg_map.contains("-v") || arg_map.contains("--version")) print_version_and_exit();
            // Start reading the desktop files now, on a worker thread, so that it overlaps with GTK's startup.
            // GtkApplication only sets the locale in the base local_command_line(), so set it first:
            // GLib translates the desktop files' Name and Keywords as it reads them
            if (arg_map.contains("-a") || (arg_map.get("-p") ?? "apps").down() == "apps") {
                Intl.setlocale(LocaleCategory.ALL, "");
                DesktopAppPage.prefetch_apps();
            }
            // Ask before the base call: it replaces the running instance that answers the query
            toggle_close = (arg_map.get("-p") ?? "apps").down() == running_page();
            args[0] = null;
            return base.local_command_line(ref args, out exit_status);
        }

        internal string active_page() {
            return window != null ? window.active_page_key : "";
        }

        // Null when no instance owns the bus name or predates this interface, so the launch opens normally
        private string? running_page() {
            try {
                var state = Bus.get_proxy_sync<RunningState>(BusType.SESSION, get_application_id(), "/org/regolith/launcher");
                return state.active_page();
            } catch (GLib.Error e) {
                return null;
            }
        }

        // The state object stays reachable for as long as this instance owns the application bus name
        public override bool dbus_register(GLib.DBusConnection connection, string object_path) throws GLib.Error {
            bool registered = base.dbus_register(connection, object_path);
            try {
                running_state = new RunningStateService(this);
                connection.register_object<RunningState>(object_path, running_state);
            } catch (GLib.Error e) {
                stderr.printf("Cannot register the state interface: %s\n", e.message);
            }
            return registered;
        }

        protected override void activate() {
            // Until GTK has e6372d29; see KeyListenerGuard.vala
            KeyListenerGuard.install();

            if (toggle_close)
                Process.exit(0);

            // Use the backend GDK connected with: XDG_SESSION_TYPE is not set in every Wayland session
            // (sway started from a TTY), and GDK_BACKEND or a missing compositor can mean X11
            var is_wayland_session = Gdk.Display.get_default().get_type().name() == "GdkWaylandDisplay";

            // Set window manager: i3 also without I3SOCK when the socket the X root window names takes a connection
            string sway_sock = Environment.get_variable("SWAYSOCK");
            string i3_sock = Environment.get_variable("I3SOCK");

            string wm_name = "Unknown";
            if (sway_sock != null)
                wm_name = "sway";
            else if (i3_sock != null || IPCClient.i3_reachable())
                wm_name = "i3";

            var window = new Ilia.DialogWindow(this.arg_map, is_wayland_session, wm_name);
            window.set_application(this);

            // Grab inputs from wayland backend before showing window
            if (is_wayland_session) {
                bool is_layer_shell_supported = GtkLayerShell.is_supported();
                if (!is_layer_shell_supported) {
                    stderr.printf("The wayland compositor does not support the layer-shell protocol, aborting.");
                    Process.exit(1);
                }
                GtkLayerShell.init_for_window(window);
                GtkLayerShell.set_layer(window, GtkLayerShell.Layer.OVERLAY);
                GtkLayerShell.set_keyboard_mode(window, GtkLayerShell.KeyboardMode.EXCLUSIVE);
            }

            initialize_style(window, arg_map);
            close_on_sleep_or_lock(window);
            // Startup timing, shown with G_MESSAGES_DEBUG=all along with the pages' own timings
            var show_timer = new GLib.Timer();
            ulong first_draw = 0;
            first_draw = window.draw.connect(() => {
                debug("First draw (%.3f seconds since show_all)", show_timer.elapsed());
                window.disconnect(first_draw);
                return false;
            });
            window.show_all();

            // Grab inputs from X11 backend after showing window
            if (!is_wayland_session) {
                Gdk.Window gdkwin = window.get_window();
                var seat = grab_inputs(gdkwin);
                if (seat == null) {
                    stderr.printf("Failed to acquire access to input devices, aborting.");
                    Process.exit(1);
                }
                window.set_seat(seat);
            }

            // Handle mouse clicks by determining if a click is in or out of bounds
            // If we get a mouse click out of bounds of the window, exit.
            window.button_press_event.connect((event) => {
                int window_width = 0, window_height = 0;
                window.get_size(out window_width, out window_height);

                int mouse_x = (int) event.x;
                int mouse_y = (int) event.y;

                var click_out_bounds = ((mouse_x < 0 || mouse_y < 0) || (mouse_x > window_width || mouse_y > window_height));

                if (click_out_bounds)
                    window.quit();

                return !click_out_bounds;
            });
        }

        // Close when the system is about to suspend or the screen gets locked. On X11 ilia
        // grabs the keyboard and pointer, and while it does the screen locker cannot lock.
        private void close_on_sleep_or_lock(Ilia.DialogWindow window) {
            this.window = window;

            var session_bus = get_dbus_connection();
            if (session_bus != null)
                session_bus.signal_subscribe("org.gnome.ScreenSaver", "org.gnome.ScreenSaver", "ActiveChanged",
                                             "/org/gnome/ScreenSaver", null, DBusSignalFlags.NONE, on_sleep_or_lock_signal);

            Bus.get.begin(BusType.SYSTEM, null, (obj, res) => {
                try {
                    // Keep a reference: the subscription ends when the connection is freed
                    system_bus = Bus.get.end(res);
                    system_bus.signal_subscribe("org.freedesktop.login1", "org.freedesktop.login1.Manager", "PrepareForSleep",
                                                "/org/freedesktop/login1", null, DBusSignalFlags.NONE, on_sleep_or_lock_signal);
                } catch (GLib.Error e) {
                    stderr.printf("Cannot watch for suspend: %s\n", e.message);
                }
            });
        }

        private void on_sleep_or_lock_signal(DBusConnection connection, string ? sender, string path,
                                             string interface_name, string signal_name, Variant parameters) {
            if (is_sleep_or_lock_signal(interface_name, signal_name, parameters))
                window.quit();
        }

        private void initialize_style(Gtk.Window window, HashTable<string, string ?> arg_map) {
            try {
                if (arg_map.contains("-t") && arg_map.get("-t") != null) {
                    var file = File.new_for_path(arg_map.get("-t"));

                    if (!file.query_exists()) {
                        printerr("File '%s' does not exist.\n", file.get_path());
                        Process.exit(1);
                    }
                    Gtk.CssProvider css_provider = new Gtk.CssProvider();
                    css_provider.load_from_file(file);

                    Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), css_provider, Gtk.STYLE_PROVIDER_PRIORITY_USER);
                } else if (!arg_map.contains("-n")) {
                    Gtk.CssProvider css_provider = new Gtk.CssProvider();
                    css_provider.load_from_data((string) default_css);

                    Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), css_provider, Gtk.STYLE_PROVIDER_PRIORITY_USER);
                }
            } catch (GLib.Error ex) {
                error("Failed to initalize style: " + ex.message);
            }
        }

        // Grabs the input devices for a given window
        // Some systems exhibit behavior such that keyboard / mouse cannot be reliably grabbed.
        // As a workaround, this function will continue to attempt to grab these resources over an
        // increasing time window and eventually give up and exit if ultimately unable to aquire
        // the keyboard and mouse resources.
        Gdk.Seat ? grab_inputs(Gdk.Window gdkwin) {
            var display = gdkwin.get_display();  // Gdk.Display.get_default();
            if (display == null) {
                stderr.printf("Failed to get Display\n");
                return null;
            }

            var seat = display.get_default_seat();
            if (seat == null) {
                stdout.printf("Failed to get Seat from Display\n");
                return null;
            }

            int attempt = 0;
            Gdk.GrabStatus ? grabStatus = null;
            int wait_time = 1000;

            do {
                grabStatus = seat.grab(gdkwin, Gdk.SeatCapabilities.KEYBOARD | Gdk.SeatCapabilities.POINTER, true, null, null, null);
                if (grabStatus != Gdk.GrabStatus.SUCCESS) {
                    attempt++;
                    wait_time = wait_time * 2;
                    GLib.Thread.usleep(wait_time);
                }
            } while (grabStatus != Gdk.GrabStatus.SUCCESS && attempt < 8);

            if (grabStatus != Gdk.GrabStatus.SUCCESS) {
                stderr.printf("Aborting, failed to grab input: %d\n", grabStatus);
                return null;
            } else {
                return seat;
            }
        }

        void print_help_and_exit() {
            stdout.printf("Usage: ilia [-t stylesheet] [-n] [-a] [-p page]\n");
            stdout.printf("\n\t-t: specify path to custom stylesheet.\n");
            stdout.printf("\n\t-n: no custom styles\n");
            stdout.printf("\n\t-a: load all pages\n");
            stdout.printf("\npages:\n");
            stdout.printf("\t'apps' - launch desktop applications (default)\n");
            stdout.printf("\t'terminal' - launch a terminal command\n");
            stdout.printf("\t\t-q: quiet execution\n");
            stdout.printf("\t'notifications' - launch notifications manager\n");
            stdout.printf("\t'keybindings' - launch keybindings viewer\n");
            stdout.printf("\t'textlist' - select an item from a specified list\n");
            stdout.printf("\t\t-l: page label\n");
            stdout.printf("\t\t-i: page/item icon\n");
            stdout.printf("\t\t-n: no icon\n");
            stdout.printf("\t'windows' - navigate to a window\n");
            stdout.printf("\t'tracker' - search for files by content\n");
            Process.exit(0);
        }

        void print_version_and_exit() {
            stdout.printf("ilia version 0.19\n");
            Process.exit(0);
        }

        /**
         * Convert ["-v", "-s", "asdf", "-f", "qwe"] => {("-v", null), ("-s", "adsf"), ("-f", "qwe")}
         * Populates key of "cmd" with first arg.
         * NOTE: Currently does not support quoted parameter values.
         */
        HashTable<string, string ?> parse_args(string[] args) {
            var arg_hashtable = new HashTable<string, string ?>(str_hash, str_equal);

            if (args == null || args.length == 0)
                return arg_hashtable;

            string last_key = null;
            foreach (string token in args) {
                if (!arg_hashtable.contains("cmd")) {
                    arg_hashtable.set("cmd", token);
                } else if (is_key(token)) {
                    if (last_key != null)
                        arg_hashtable.set(last_key, null);
                    last_key = token;
                } else if (last_key != null) {
                    arg_hashtable.set(last_key, token);
                    last_key = null;
                } else {
                    // ignore
                }
            }

            if (last_key != null)   // Trailing single param
                arg_hashtable.set(last_key, null);
            /*
               foreach (var key in arg_hashtable.get_keys ()) {
                stdout.printf ("%s => %s\n", key, arg_hashtable.lookup(key));
               }
             */

            return arg_hashtable;
        }

        bool is_key(string inval) {
            return inval.has_prefix("-");
        }
    }
}

