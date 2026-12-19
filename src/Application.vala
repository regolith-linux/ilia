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
    class Application : Gtk.Application {
        // On X11, how long ilia waits for the keyboard and the pointer, counted from its start
        const int64 INPUT_WAIT_LIMIT = 10 * TimeSpan.SECOND;

        private GLib.HashTable<string, string ?> arg_map;
        private Ilia.DialogWindow ? window = null;
        private DBusConnection ? system_bus = null;
        private bool is_wayland_session;
        private string wm_name;
        // When ilia started, on the monotonic clock
        private int64 start_time;
        // Stops the wait for the keyboard and the pointer on X11
        private Cancellable input_wait = new Cancellable();
        // The window has been shown; on X11, while ilia held the keyboard and the pointer
        private bool window_shown = false;

        /**
         * 0 if the window was shown, else 1. The first-login script relies on it to know
         * whether the user has seen the window.
         */
        public int exit_status {
            get {
                return window_shown ? 0 : 1;
            }
        }

        public Application () {
            Object(
                application_id: "org.regolith.launcher",
                flags: ApplicationFlags.REPLACE | ApplicationFlags.ALLOW_REPLACEMENT
            );
            start_time = GLib.get_monotonic_time();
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
            args[0] = null;
            return base.local_command_line(ref args, out exit_status);
        }

        protected override void activate() {
            // Until GTK has e6372d29; see KeyListenerGuard.vala
            KeyListenerGuard.install();

            // Use the backend GDK connected with: XDG_SESSION_TYPE is not set in every Wayland session
            // (sway started from a TTY), and GDK_BACKEND or a missing compositor can mean X11
            is_wayland_session = Gdk.Display.get_default().get_type().name() == "GdkWaylandDisplay";

            // The window manager, from its IPC socket: sway, i3 (also without I3SOCK when the socket
            // the X root window names takes a connection), or other when neither is found
            wm_name = "other";
            if ((Environment.get_variable("SWAYSOCK") ?? "") != "")
                wm_name = "sway";
            else if ((Environment.get_variable("I3SOCK") ?? "") != "" || IPCClient.i3_reachable())
                wm_name = "i3";

            initialize_style(arg_map);
            close_on_sleep_or_lock();

            if (is_wayland_session)
                show_window();
            else
                show_window_with_input.begin();
        }

        // A newer ilia has taken over: if this one still waits for the keyboard and the pointer,
        // it ends without showing its window
        protected override bool name_lost() {
            input_wait.cancel();
            return base.name_lost();
        }

        // On X11, takes the keyboard and the pointer, then shows the window. While another
        // program holds either of them, ilia waits with nothing on screen, up to INPUT_WAIT_LIMIT
        // after its start, and keeps answering the session.
        private async void show_window_with_input() {
            var input = new InputGrab(Gdk.Display.get_default());

            // Keep running while there is no window yet
            hold();
            if (yield input.take(start_time + INPUT_WAIT_LIMIT, input_wait)) {
                show_window();
                // From now on, closing the window lets go of both devices
                window.set_seat(input.seat);
                // Closing it before the grab has moved onto it stops the wait
                window.destroy.connect(() => input_wait.cancel());
                if (yield input.move_to(window, input_wait)) {
                    release();
                    return;
                }
                if (!input_wait.is_cancelled()) {
                    stderr.printf("The window manager did not map the window in time, giving up.\n");
                    window_shown = false;
                    window.quit();
                }
                input.release();
            } else if (!input_wait.is_cancelled()) {
                stderr.printf("Could not grab the keyboard and the pointer in %d seconds, giving up.\n",
                              (int) (INPUT_WAIT_LIMIT / TimeSpan.SECOND));
            }
            quit();
            release();
        }

        // Creates the window and shows it. On X11, call it only while holding the keyboard and
        // the pointer.
        private void show_window() {
            window = new Ilia.DialogWindow(this.arg_map, is_wayland_session, wm_name);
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

            // Startup timing, shown with G_MESSAGES_DEBUG=all along with the pages' own timings
            var show_timer = new GLib.Timer();
            ulong first_draw = 0;
            first_draw = window.draw.connect(() => {
                debug("First draw (%.3f seconds since show_all)", show_timer.elapsed());
                window.disconnect(first_draw);
                return false;
            });
            window.show_all();
            window_shown = true;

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
        // If ilia still waits for them, it ends without showing its window.
        private void close_on_sleep_or_lock() {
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
            if (!is_sleep_or_lock_signal(interface_name, signal_name, parameters))
                return;

            input_wait.cancel();
            if (window != null)
                window.quit();
            else
                quit();
        }

        private void initialize_style(HashTable<string, string ?> arg_map) {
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

        void print_help_and_exit() {
            stdout.printf("Usage: ilia [-t stylesheet] [-n] [-a] [--no-help] [-p page]\n");
            stdout.printf("\n\t-t: specify path to custom stylesheet.\n");
            stdout.printf("\n\t-n: no custom styles\n");
            stdout.printf("\n\t-a: load all pages\n");
            stdout.printf("\n\t--no-help: no help page, and no tabs when a single page is shown\n");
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
            stdout.printf("\t'wifi' - join or leave a wireless network\n");
            stdout.printf("\t'bluetooth' - connect or disconnect a Bluetooth device\n");
            stdout.printf("\t'power' - choose a power profile\n");
            stdout.printf("\t'<name>' - a page defined in the file ilia/pages/<name>.page of an XDG configuration directory\n");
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

