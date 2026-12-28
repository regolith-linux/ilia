using Gtk;

namespace Ilia {
    public const int KEY_CODE_ESCAPE = 65307;
    public const int KEY_CODE_LEFT_ALT = 65513;
    public const int KEY_CODE_RIGHT_ALT = 65514;
    public const int KEY_CODE_SUPER = 65515;
    public const int KEY_CODE_SUPER_R = 65516;
    public const int KEY_CODE_UP = 65364;
    public const int KEY_CODE_DOWN = 65362;
    public const int KEY_CODE_ENTER = 65293;
    public const int KEY_CODE_KP_ENTER = 65421;
    public const int KEY_CODE_PGDOWN = 65366;
    public const int KEY_CODE_PGUP = 65365;
    public const int KEY_CODE_HOME = 65360;
    public const int KEY_CODE_END = 65367;
    public const int KEY_CODE_KP_HOME = 65429;
    public const int KEY_CODE_KP_END = 65436;
    public const int KEY_CODE_RIGHT = 65363;
    public const int KEY_CODE_LEFT = 65361;
    public const int KEY_CODE_PLUS = 43;
    public const int KEY_CODE_MINUS = 45;
    public const int KEY_CODE_QUESTION = 63;

    public const int KEY_CODE_PRINTSRC = 65377;
    public const int KEY_CODE_BRIGHT_UP = 269025026;
    public const int KEY_CODE_BRIGHT_DOWN = 269025027;
    public const int KEY_CODE_MIC_MUTE = 269025202;
    public const int KEY_CODE_VOLUME_UP = 269025043;
    public const int KEY_CODE_VOLUME_DOWN = 269025041;
    public const int KEY_CODE_VOLUME_MUTE = 269025042;

    // Primary UI
    public class DialogWindow : Window, SessionContoller {
        const int MIN_WINDOW_WIDTH = 160;
        const int MIN_WINDOW_HEIGHT = 100;

        // Reference to all active dialog pages
        private DialogPage[] dialog_pages;
        // The total number of pages (including help, if it is shown)
        private int total_pages = -1;
        // Specifies the array index for dialog_pages of active page
        private uint active_page = 0;
        // Mode switcher
        private Gtk.Notebook notebook;
        // Filtering text box
        private Gtk.Entry entry;
        // Settings backend
        private GLib.Settings settings;

        private Gtk.Grid grid;
        // Controls access to keyboard and mouse
        protected Gdk.Seat seat;

        // The last page: describes the page shown before it; null when help is hidden
        private HelpPage ? help_page = null;

        private string wm_name;
        private bool is_wayland;
        // The submenu path given with -p page/path, as given; null for none
        private string ? menu_path = null;

        // Page key of the active tab e.g. "notifications"
        public string active_page_key { get; private set; default = ""; }
        private string[] page_keys = {};

        // The desktop's layout-switch shortcuts; on X11 ilia switches the layout itself, as its keyboard grab keeps them from the desktop
        private InputSourceSwitcher ? layout_switcher = null;
        // Super keydown that no sway binding has taken over yet
        private bool super_quit_pending = false;

        // Super was pressed as part of a layout-switch shortcut; exit if it is released on its own
        private bool exit_on_super_release = false;
        // On X11, hands the keys ilia does not use to i3's bindings or to the desktop, as its keyboard grab keeps them from both
        private X11KeyForwarder ? key_forwarder = null;
        // On sway, which runs its bindings while ilia is open: ilia closes when one runs
        private SwayBindingWatcher ? binding_watcher = null;

        public DialogWindow (HashTable<string, string ?> arg_map, bool is_wayland_session, string wm_name) {
            Object(type: Gtk.WindowType.POPUP); // Window is unmanaged
            window_position = WindowPosition.CENTER_ALWAYS;

            this.wm_name = wm_name;
            this.is_wayland = is_wayland_session;

            settings = new GLib.Settings("org.regolith-linux.ilia");

            entry = new Gtk.Entry();
            entry.get_style_context().add_class("filter_entry");
            entry.hexpand = true;
            entry.button_press_event.connect((event) => {
                // Disable context menu as causes de-focus event to exit execution
                return event.button == 3; // squelch right button click event
            });

            entry.changed.connect(on_entry_changed);

            notebook = new Notebook();
            notebook.get_style_context().add_class("notebook");
            notebook.set_tab_pos(PositionType.BOTTOM);

            // A page, or page/entry/... for a submenu of a menu page
            string page_arg = arg_map.get("-p") ?? "Apps";
            int slash = page_arg.index_of_char('/');
            string focus_page = slash < 0 ? page_arg : page_arg.substring(0, slash);
            menu_path = slash < 0 ? null : page_arg.substring(slash + 1);
            bool all_page_mode = arg_map.contains("-a");

            init_pages(arg_map, focus_page, all_page_mode);

            grid = new Gtk.Grid();
            grid.get_style_context().add_class("root_box");
            grid.attach(entry, 0, 0, 1, 1);
            grid.attach(notebook, 0, 1, 1, 1);
            add(grid);

            if (is_wayland_session)
                set_size_request(settings.get_int("window-width"), settings.get_int("window-height"));
            else
                set_default_size(settings.get_int("window-width"), settings.get_int("window-height"));


            // Exit if focus leaves us
            focus_out_event.connect(() => {
                // Removing the seat's last keyboard (one wtype run, a virtual or Bluetooth keyboard going away) also
                // takes keyboard focus on Wayland, though it went nowhere; the next keyboard to appear focuses ilia again
                if (is_wayland && !seat_has_keyboard())
                    return false;
                quit();
                return false;
            });

            layout_switcher = InputSourceSwitcher.from_settings(Gdk.Keymap.get_for_display(get_display()));

            if (!is_wayland && wm_name != "sway") {
                key_forwarder = new X11KeyForwarder(get_display(), wm_name == "i3");
                key_forwarder.release_input.connect(release_input);
                key_forwarder.finished.connect(() => close());
            } else if (wm_name == "sway") {
                try {
                    binding_watcher = new SwayBindingWatcher();
                    // sway has already acted; just get out of the way of the result
                    binding_watcher.binding_run.connect((command) => {
                        // A relaunch of ilia asks this instance for its page and then
                        // replaces it, which it cannot do once this instance has quit
                        if (launches_ilia(command))
                            super_quit_pending = false;
                        else
                            quit();
                    });
                } catch (GLib.Error e) {
                    stderr.printf("Unable to follow the bindings of sway: %s\n", e.message);
                }
            }

            // In the background copy the process goes on after the window: let go of what the
            // window holds, so that it and its pages, which hold it in turn, are freed
            destroy.connect(() => {
                if (binding_watcher != null)
                    binding_watcher.stop();
                dialog_pages = {};
                help_page = null;
            });

            // On Wayland GTK 3 keeps the window's GdkWindow, with its surface state, after the
            // window is gone: give it back once GTK is done with it
            if (is_wayland)
                unrealize.connect(() => {
                    Gdk.Window gdk_window = get_window();
                    Idle.add(() => {
                        release_kept_reference(gdk_window);
                        return Source.REMOVE;
                    });
                });

            // Route keys based on function
            key_press_event.connect((key) => {
                if (layout_switcher != null && !is_wayland) {
                    int direction = layout_switcher.match(key.keyval, keyval_in_first_layout(key), key.state);
                    if (direction != 0) {
                        exit_on_super_release = false;
                        layout_switcher.switch_source.begin(direction);
                        return true;
                    }
                    if (exit_on_super_release && key.is_modifier == 0) { // Super did not start a layout switch after all
                        exit_on_super_release = false;
                        // The key goes on to i3, as if Super had closed ilia when it was pressed
                        if (key_forwarder == null || !key_forwarder.key_pressed(key))
                            quit();
                        return true;
                    }
                }

                // A page showing its own text input takes the keys typed into it
                bool super_held = (key.state & Gdk.ModifierType.SUPER_MASK) != 0;
                if (key.keyval != KEY_CODE_ESCAPE && !is_super_key(key.keyval) && !super_held && dialog_pages[active_page].take_key(key))
                    return true;

                if (key_forwarder != null && !is_own_key(key) && key_forwarder.key_pressed(key))
                    return true;

                if ((key.state & Gdk.ModifierType.MOD1_MASK) == Gdk.ModifierType.MOD1_MASK) { // ALT
                    // Enable page nav keybindings in all page mode.
                    int page = page_of_letter(shortcut_key(key));
                    if (page >= 0) {
                        notebook.set_current_page(page);
                        return true;
                    }
                    if (key.keyval == '+') { // Expand dialog
                        change_size(128);
                        return true;
                    }
                    if (key.keyval == '-') { // Contract dialog
                        change_size(-128);
                        return true;
                    }
                } else if ((key.state & Gdk.ModifierType.CONTROL_MASK) == Gdk.ModifierType.CONTROL_MASK) {
                    // movement with vim commands and editing with Ctrl key
                    uint shortcut = shortcut_key(key);
                    if (shortcut == 'h') { // Left - vim style
                        int pos = entry.get_position();
                        if (pos > 0)
                            entry.set_position(pos - 1);
                        return true;
                    }
                    if (shortcut == 'l') { // Right - vim style
                        int pos = entry.get_position();
                        if (pos < entry.text.char_count())
                            entry.set_position(pos + 1);
                        return true;
                    }
                    if (shortcut == 'j' || shortcut == 'n') { // Down - vim/emacs style
                        bool key_handled = dialog_pages[active_page].key_event(key);
                        return key_handled;
                    }
                    if (shortcut == 'k' || shortcut == 'p') { // Up - vim/emacs style
                        bool key_handled = dialog_pages[active_page].key_event(key);
                        return key_handled;
                    }
                    if (shortcut == '0') { // Beginning of line - vim style
                        entry.set_position(0);
                        return true;
                    }
                    if (key.keyval == Gdk.Key.dollar) { // End of line (Ctrl+$) - vim style
                        entry.set_position(-1);
                        return true;
                    }
                    if (shortcut == 'a') { // Select all - like Ctrl+A
                        entry.select_region(0, -1);
                        return true;
                    }
                    if (shortcut == 'w') { // Forward one word - vim style
                        move_forward_word();
                        return true;
                    }
                    if (shortcut == 'b') { // Back one word - vim style
                        move_backward_word();
                        return true;
                    }
                    if (shortcut == 'c') { // Copy - Ctrl+C
                        clipboard_copy();
                        return true;
                    }
                    if (shortcut == 'v') { // Paste - Ctrl+V
                        clipboard_paste();
                        return true;
                    }
                    if (shortcut == 'x') { // Cut - Ctrl+X
                        clipboard_cut();
                        return true;
                    }
                }

                bool key_handled = false;
                switch (key.keyval) {
                        case KEY_CODE_ESCAPE: // Explicit exit, unless the page has something to cancel
                            if (!dialog_pages[active_page].cancel())
                                quit();
                            break;
                        case KEY_CODE_SUPER:
                        case KEY_CODE_SUPER_R: // Explicit exit, unless Super is pressed to complete a held layout-switch shortcut
                            if (layout_switcher != null && layout_switcher.super_starts_shortcut(key.state)) {
                                // On Wayland the compositor takes the rest of the shortcut, so ilia never sees it
                                exit_on_super_release = !is_wayland;
                                break;
                            }
                            if (binding_watcher != null)
                                super_quit_pending = true;
                            else
                                quit();
                            break;
                        case KEY_CODE_BRIGHT_UP:
                        case KEY_CODE_BRIGHT_DOWN:
                        case KEY_CODE_MIC_MUTE:
                        case KEY_CODE_VOLUME_UP:
                        case KEY_CODE_VOLUME_DOWN:
                        case KEY_CODE_VOLUME_MUTE:
                        case KEY_CODE_PRINTSRC: // Implicit exit
                            quit();
                            break;
                        case KEY_CODE_UP:
                        case KEY_CODE_DOWN:
                        case KEY_CODE_PGDOWN:
                        case KEY_CODE_HOME:
                        case KEY_CODE_END:
                        case KEY_CODE_KP_HOME:
                        case KEY_CODE_KP_END:
                        case KEY_CODE_PGUP: // Let UI handle these nav keys
                            dialog_pages[active_page].show();
                            break;
                        case KEY_CODE_ENTER:
                        case KEY_CODE_KP_ENTER: // Let the page accept typed text that matches no item, else activate the selected item
                            key_handled = dialog_pages[active_page].key_event(key);
                            if (!key_handled)
                                dialog_pages[active_page].show();
                            break;
                        case KEY_CODE_RIGHT:
                        case KEY_CODE_LEFT: // Let the page shown use them (the apps page shows and hides actions, a menu page goes up with Alt+Left), else switch pages; with a lone page, move the cursor in the filter
                            if (notebook.get_current_page() == (int) active_page)
                                key_handled = dialog_pages[active_page].key_event(key);
                            if (!key_handled) {
                                if (total_pages > 1)
                                    notebook.grab_focus();
                                else
                                    entry.grab_focus_without_selecting();
                            }
                            break;
                        default:            // Pass key event to active page for handling
                            key_handled = dialog_pages[active_page].key_event(key);
                            if (!key_handled)
                                entry.grab_focus_without_selecting();  // causes entry to consume all unhandled key events
                            break;
                }

                return key_handled;
            });

            key_release_event.connect((key) => {
                if (key_forwarder != null && key_forwarder.key_released(key))
                    return true;
                if (super_quit_pending && is_super_key(key.keyval)) {
                    super_quit_pending = false;
                    quit();
                    return true;
                }
                if (exit_on_super_release && is_super_key(key.keyval))
                    quit();
                return false;
            });

            entry.activate.connect(on_entry_activated);

            dialog_pages[active_page].show();  // Get page ready to use
        }

        public override void show_all() {
            base.show_all();
            entry.visible = dialog_pages[active_page].has_filter();
            notebook.set_current_page((int) active_page);
            notebook.switch_page.connect(on_page_switch);
        }

        /**
         * True for the keys that ilia uses itself, which never go to the window manager:
         * Escape, Enter (without Super), list and page navigation, Backspace and Delete with any
         * modifiers; ilia's Control and Alt combinations, and those of the active page; Super;
         * and keys that type a character.
         */
        private bool is_own_key(Gdk.EventKey key) {
            bool control = (key.state & Gdk.ModifierType.CONTROL_MASK) != 0;
            bool alt = (key.state & Gdk.ModifierType.MOD1_MASK) != 0;
            bool super = (key.state & Gdk.ModifierType.SUPER_MASK) != 0;

            switch (key.keyval) {
                case KEY_CODE_ESCAPE:
                case KEY_CODE_SUPER:
                case KEY_CODE_SUPER_R:
                case KEY_CODE_UP:
                case KEY_CODE_DOWN:
                case KEY_CODE_PGUP:
                case KEY_CODE_PGDOWN:
                case KEY_CODE_HOME:
                case KEY_CODE_END:
                case KEY_CODE_KP_HOME:
                case KEY_CODE_KP_END:
                case KEY_CODE_LEFT:
                case KEY_CODE_RIGHT:
                case Gdk.Key.BackSpace:
                case Gdk.Key.Delete:
                    return true;
                case KEY_CODE_ENTER:
                case KEY_CODE_KP_ENTER:
                    return !super;
                default:
                    break;
            }

            if (dialog_pages[active_page].owns_key(key))
                return true;

            if (control && !alt && !super) {
                if (key.keyval == Gdk.Key.dollar)
                    return true;
                switch (shortcut_key(key)) {
                    case 'h': case 'l': case 'j': case 'k': case 'n': case 'p': case '0':
                    case 'a': case 'w': case 'b': case 'c': case 'v': case 'x':
                        return true;
                    default:
                        return false;
                }
            }

            if (alt && !control && !super) {
                if (key.keyval == KEY_CODE_PLUS || key.keyval == KEY_CODE_MINUS)
                    return true;
                return page_of_letter(shortcut_key(key)) >= 0;
            }

            if (!control && !alt && !super) {
                unichar typed = Gdk.keyval_to_unicode(key.keyval);
                return typed != 0 && !typed.iscntrl();
            }

            return false;
        }

        // Whether a sway binding command runs ilia, e.g. "exec /usr/bin/ilia -p notifications"
        private static bool launches_ilia(string command) {
            foreach (string word in command.split_set(" ,;")) {
                word = word.replace("\"", "").replace("'", "");
                if (word == "ilia" || word.has_suffix("/ilia"))
                    return true;
            }
            return false;
        }

        // The page that Alt and the letter selects (a shortcut key, in lower case), or -1
        private int page_of_letter(uint letter) {
            for (int i = 0; i < total_pages; ++i) {
                char page_key = dialog_pages[i].get_keybinding();
                if (page_key != 0 && letter == page_key)
                    return i;
            }
            return -1;
        }

        // The key of a key event as it is in the first layout
        private uint keyval_in_first_layout(Gdk.EventKey key) {
            uint keyval;
            int effective_group, level;
            Gdk.ModifierType consumed;

            var keymap = Gdk.Keymap.get_for_display(get_display());
            if (keymap.translate_keyboard_state(key.hardware_keycode, key.state, 0, out keyval, out effective_group, out level, out consumed))
                return keyval;
            return key.keyval;
        }

        private bool seat_has_keyboard() {
            var default_seat = get_display().get_default_seat();
            return default_seat != null && default_seat.get_slaves(Gdk.SeatCapabilities.KEYBOARD).length() > 0;
        }

        public void set_seat(Gdk.Seat seat) {
            this.seat = seat;
        }

        private void init_pages(HashTable<string, string ?> arg_map, string focus_page, bool all_page_mode) {
            if (all_page_mode) {
                total_pages = create_all_pages(arg_map, focus_page, ref active_page);
            } else {
                total_pages = 1;
                active_page = 0;
                create_page(focus_page, arg_map);
            }

            // Exit if unable to load active page
            if (dialog_pages[0] == null) {
                stderr.printf("No page loaded, exiting\n");
                Process.exit(1);
            }

            // The help page comes last, in both modes, and is a page like the others
            if (HelpPage.is_wanted(arg_map, settings.get_boolean("show-help"))) {
                help_page = new HelpPage(dialog_pages);
                help_page.initialize.begin(settings, arg_map, entry, this, this.wm_name, this.is_wayland);
                dialog_pages += help_page;
            }
            total_pages = dialog_pages.length;

            // A lone page needs no tab to reach it: draw neither the tab row nor a frame in its place
            notebook.show_tabs = total_pages > 1;
            notebook.show_border = total_pages > 1;

            // This allows for multiple page loads.  Until startup performance is addressed, only load one page.
            for (int i = 0; i < total_pages; ++i) {
                Gtk.Box box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
                var label = new Label(null);
                label.set_markup(dialog_pages[i].get_name());
                var image = new Image.from_icon_name(dialog_pages[i].get_icon_name(), Gtk.IconSize.BUTTON);
                var button = new Button();
                button.set_can_focus(false);
                button.relief = ReliefStyle.NONE;
                button.add(image);
                int page = i;
                button.clicked.connect(() => {
                    notebook.set_current_page(page);
                });

                box.pack_start(button, false, false, 0);
                box.pack_start(label, false, false, 5);
                box.show_all();
                notebook.append_page(dialog_pages[i].get_root(), box);
            }
        }

        // The built-in pages that -a shows; their tabs are ordered by name along with those of the page files
        private const string[] ALL_PAGES_BUILTIN = { "apps", "terminal", "notifications", "keybindings", "windows", "tracker" };

        // The keybindings and windows pages need i3 or sway; the other built-in pages work under any window manager
        private bool is_builtin_page_shown(string page_id) {
            if (page_id == "keybindings" || page_id == "windows")
                return wm_name == "i3" || wm_name == "sway";
            return true;
        }

        private DialogPage ? new_builtin_page(string page_id) {
            switch (page_id) {
                case "apps":
                    return new DesktopAppPage();
                case "terminal":
                    return new CommandPage();
                case "notifications":
                    return new RoficationPage();
                case "keybindings":
                    return new KeybingingsPage();
                case "textlist":
                    return new TextListPage();
                case "windows":
                    return new WindowPage();
                case "tracker":
                    return new TrackerPage();
                // The quick panels are shown on their own only: -a leaves them out
                case "wifi":
                    return new WifiPage();
                case "bluetooth":
                    return new BluetoothPage();
                case "power":
                    return new PowerPage();
                default:
                    return null;
            }
        }

        // A page for a page file, using key as its letter (0 for none); a menu opens at start_path
        private DialogPage new_file_page(PageFile file, char key, MenuEntry[] ? start_path = null) {
            switch (file.source) {
                case PageSource.APPS:
                    return new PageFileAppsPage(file, key);
                case PageSource.ENTRIES:
                    return new PageFileMenuPage(file, key, start_path);
                default:
                    return new PageFileTextPage(file, key);
            }
        }

        /**
         * The submenus that -p page/path names in a page file; exits if it names none
         *
         * @param file The page, or null if it is not a page file
         * @return null when -p names no submenu
         */
        private MenuEntry[] ? start_menu(string page_name, PageFile ? file) {
            if (menu_path == null)
                return null;
            MenuEntry[] ? path = file != null ? file.find_menu(menu_path.split("/"), wm_name) : null;
            if (path == null) {
                stderr.printf("ilia: page '%s' has no menu '%s'\n", page_name, menu_path);
                Process.exit(1);
            }
            return path;
        }

        private DialogPage begin_page(DialogPage page, HashTable<string, string ?> arg_map) {
            page.initialize.begin(settings, arg_map, entry, this, this.wm_name, this.is_wayland);
            return page;
        }

        // The page exists, but not under this window manager: no window is shown
        private void exit_page_not_available(string page_name) {
            stderr.printf("ilia: page '%s' is not available under the current window manager\n", page_name);
            Process.exit(1);
        }

        private void create_page(string focus_page, HashTable<string, string ?> arg_map) {
            dialog_pages = new DialogPage[1];
            string page_id = focus_page.down();
            page_keys = { page_id };
            active_page_key = page_id;

            if (PageFile.is_builtin_page(page_id)) {
                if (!is_builtin_page_shown(page_id))
                    exit_page_not_available(focus_page);
                // The page files are read, and problems with them reported, whichever page is opened
                PageFile.load_all();
                start_menu(focus_page, null);
                // Null if this build leaves the page out
                var page = new_builtin_page(page_id);
                if (page != null)
                    dialog_pages[0] = begin_page(page, arg_map);
            } else if (PageFile.is_valid_id(focus_page)) {
                foreach (var file in PageFile.load_all()) {
                    if (file.id.ascii_down() != focus_page.ascii_down())
                        continue;
                    if (!file.is_shown_under(wm_name))
                        exit_page_not_available(focus_page);
                    dialog_pages[0] = begin_page(new_file_page(file, file.key, start_menu(focus_page, file)), arg_map);
                    break;
                }
            }

            if (dialog_pages[0] == null)
                stderr.printf("Unknown page type: %s\n", focus_page);
        }

        /**
         * Creates pages for all generally usable pages: the built-in ones that work under the
         * window manager and those from page files that are shown under it, in alphabetical
         * order of their names (see PageFile.tab_order()); the help page comes after them
         *
         * Built-in pages keep their letters. A page file's Key is ignored when a built-in page
         * or a page whose tab comes earlier already uses the letter.
         */
        private int create_all_pages(HashTable<string, string ?> arg_map, string focus_page, ref uint start_page) {
            DialogPage[] pages = {};
            string[] page_ids = {};
            string[] names = {};
            bool[] builtin = {};
            // The letters taken so far: those of the built-in pages, then of the page files in tab order
            string used_keys = "";

            foreach (unowned string page_id in ALL_PAGES_BUILTIN) {
                if (!is_builtin_page_shown(page_id))
                    continue;
                var page = new_builtin_page(page_id);
                pages += page;
                page_ids += page_id;
                names += HelpPage.plain_page_name(page.get_name());
                builtin += true;
                used_keys += page.get_keybinding().to_string();
            }

            bool focus_exists = PageFile.is_builtin_page(focus_page);
            // -p page/path: the page must be a menu shown here, with that submenu
            PageFile ? focus_file = null;
            PageFile[] files = {};
            string[] file_names = {};
            foreach (var file in PageFile.load_all()) {
                focus_exists = focus_exists || file.id.ascii_down() == focus_page.ascii_down();
                if (!file.is_shown_under(wm_name))
                    continue;
                if (file.id.ascii_down() == focus_page.ascii_down())
                    focus_file = file;
                files += file;
                file_names += file.name;
            }
            MenuEntry[] ? start_path = start_menu(focus_page, focus_file);

            // The page files claim their letters in the order their tabs are shown
            foreach (int index in PageFile.tab_order(file_names, new bool[file_names.length])) {
                var file = files[index];
                char key = file.key;
                if (key != 0 && used_keys.index_of_char(key) >= 0) {
                    stderr.printf("ilia: page file '%s': the letter of Key '%c' is already used by another page, ignoring it\n", file.path, key);
                    key = 0;
                }
                if (key != 0)
                    used_keys += key.to_string();

                pages += new_file_page(file, key, file == focus_file ? start_path : null);
                page_ids += file.id.ascii_down();
                names += file.name;
                builtin += false;
            }

            // last page, help, will be initialized later in init
            DialogPage[] ordered = {};
            string[] ordered_keys = {};
            start_page = 0;
            foreach (int index in PageFile.tab_order(names, builtin)) {
                // Start on the page asked for, if it is shown
                if (page_ids[index] == focus_page.down())
                    start_page = ordered.length;
                ordered += begin_page(pages[index], arg_map);
                ordered_keys += page_ids[index];
            }
            dialog_pages = ordered;
            page_keys = ordered_keys;
            if (start_page < page_keys.length)
                active_page_key = page_keys[start_page];

            if (!focus_exists)
                stderr.printf("Unknown page type: %s\n", focus_page);

            return ordered.length;
        }

        // Resize the dialog, bigger or smaller
        void change_size(int delta) {
            int width, height;
            get_size(out width, out height);

            width += delta;
            height += delta;

            // Ignore changes past min bounds
            if (width < MIN_WINDOW_WIDTH || height < MIN_WINDOW_HEIGHT) return;

            var monitor = this.get_screen().get_display().get_monitor(0);    // Assume first monitor
            if (monitor != null) {
                var geometry = monitor.get_geometry();

                if (width >= geometry.width || height >= geometry.height) return;
            }

            // On Wayland the window is sized by its size request, which is also its minimum size
            if (is_wayland)
                set_size_request(width, height);
            resize(width, height);

            settings.set_int("window-width", width);
            settings.set_int("window-height", height);
        }

        void on_page_switch(Widget ? page, uint page_num) {
            if (page_num >= total_pages || dialog_pages[page_num] == null)
                return;

            if (dialog_pages[page_num] == help_page) {
                // Describe the page the user comes from; there is nothing to filter
                if (active_page != page_num)
                    help_page.describe(dialog_pages[active_page]);
                active_page = page_num;
                active_page_key = "help";
                entry.set_sensitive(false);
            } else {
                active_page = page_num;
                if (page_num < page_keys.length)
                    active_page_key = page_keys[page_num];

                entry.set_sensitive(true);
                entry.visible = dialog_pages[active_page].has_filter();
                dialog_pages[active_page].on_entry_changed();
            }
            dialog_pages[active_page].show();
        }

        // filter selection based on contents of Entry
        void on_entry_changed() {
            dialog_pages[active_page].on_entry_changed();
        }

        void on_entry_activated() {
            dialog_pages[active_page].on_entry_activated();
        }

        void clipboard_copy() {
            var display = this.get_screen().get_display();
            var clipboard = Clipboard.get_for_display(display, Gdk.SELECTION_CLIPBOARD);

            int start, end;
            if (entry.get_selection_bounds(out start, out end)) {
                string selected_text = substring_chars(entry.get_text(), start, end);
                clipboard.set_text(selected_text, selected_text.length);
            } else {
                clipboard.set_text(entry.get_text(), entry.get_text().length);
            }
            clipboard.store();
        }

        void clipboard_cut() {
            var display = this.get_screen().get_display();
            var clipboard = Clipboard.get_for_display(display, Gdk.SELECTION_CLIPBOARD);

            int start, end;
            if (entry.get_selection_bounds(out start, out end)) {
                string selected_text = substring_chars(entry.get_text(), start, end);
                clipboard.set_text(selected_text, selected_text.length);
                clipboard.store();

                // Delete selected text
                entry.get_buffer().delete_text(start, end - start);
            }
        }

        void clipboard_paste() {
            var display = this.get_screen().get_display();
            var clipboard = Clipboard.get_for_display(display, Gdk.SELECTION_CLIPBOARD);

            // Don't wait for the text: wait_for_text() runs a nested main loop until the clipboard
            // owner answers, and an owner that hangs keeps ilia running for up to two minutes.
            clipboard.request_text((clipboard, text) => {
                if (text == null)
                    return;

                int start, end;

                if (entry.get_selection_bounds(out start, out end))
                    entry.get_buffer().delete_text(start, end - start);
                entry.insert_at_cursor(text);
            });
        }

        void move_forward_word() {
            entry.set_position(next_word_start(entry.get_text(), entry.get_position()));
        }

        void move_backward_word() {
            entry.set_position(previous_word_start(entry.get_text(), entry.get_position()));
        }

        // Hide and give up the keyboard and pointer, and wait until the X server has done so.
        // Hide first: on X11 the window is never on screen while ilia does not hold them.
        private void release_input() {
            hide();
            if (seat != null) {
                seat.ungrab();
                seat = null;
            }
            get_display().sync();
        }

        public void quit() {
            release_input();
            close();
        }

        // Go at once, without the delete event that close() sends from the main loop: a window
        // the background copy replaces is gone before the next one shows
        public void dismiss() {
            release_input();
            destroy();
        }

        /**
         * Give back the reference GTK 3's Wayland backend takes on each window it creates and,
         * having no DestroyNotify to wait for as on X11, never drops. The caller holds the
         * window too: a destroyed window with one more reference is held by the backend alone.
         * The backend's handler for monitor changes, which it leaves on the screen with the
         * window as its data, goes first: it would run on the freed window.
         *
         * @return whether the reference was given back
         */
        internal static bool release_kept_reference(Gdk.Window window) {
            if (!window.is_destroyed() || window.ref_count != 2)
                return false;
            SignalHandler.disconnect_matched(window.get_display().get_default_screen(), SignalMatchType.DATA,
                                             0, 0, null, null, window);
            window.unref();
            return true;
        }
    }
}
