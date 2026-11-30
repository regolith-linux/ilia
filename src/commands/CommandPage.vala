using Gtk;

namespace Ilia {
    // A dialog page that lists system commands on the path and allows for free-from launching in a terminal.
    class CommandPage : DialogPage, GLib.Object {
        private const int ITEM_VIEW_COLUMNS = 1;
        private const int ITEM_VIEW_COLUMN_NAME = 0;

        // Max number of files to read in sequence before yeilding
        private const int FS_FILE_READ_COUNT = 64;
        // The widget to display list of available options
        private Gtk.TreeView item_view;
        // Model for selections
        private Gtk.ListStore model;
        // Access state from model
        private Gtk.TreeIter iter;
        // View on model of filtered elements
        private Gtk.TreeModelFilter filter;

        private Gtk.Entry entry;

        private SessionContoller session_controller;

        private Gtk.Widget root_widget;

        private Gtk.TreePath path;

        private bool quiet = false;

        public string get_name() {
            return "<u>C</u>ommands";
        }

        public string get_icon_name() {
            return "utilities-terminal";
        }

        public string get_help() {
            return "This dialog allows for the executing commands on the user path. Initially all commands are presented. The user may filter the list in the top text box. The arrow keys may be used to select from the list, and enter or clicking on an item will launch it. If no item matches, enter runs the typed command line, including any arguments. With shift held, the terminal stays open once the command ends.";
        }

        public char get_keybinding() {
            return 'c';
        }

        public HashTable<string, string> ? get_keybindings() {
            var keybindings = new HashTable<string, string ?>(str_hash, str_equal);

            keybindings.set("enter", "Execute Command");
            keybindings.set("shift+enter", "Execute Command, Keep Terminal Open");

            return keybindings;
        }

        public async void initialize(GLib.Settings settings, HashTable<string, string ?> arg_map, Gtk.Entry entry, SessionContoller sessionController, string wm_name, bool is_wayland) throws GLib.Error {
            this.entry = entry;
            this.session_controller = sessionController;

            if (arg_map.contains("-q"))
                this.quiet = true;

            model = new Gtk.ListStore(ITEM_VIEW_COLUMNS, typeof (string), typeof (string));

            filter = new Gtk.TreeModelFilter(model, null);
            filter.set_visible_func(filter_func);

            create_item_view();

            load_commands_from_path.begin((obj, res) => {
                load_commands_from_path.end(res);

                model.set_sort_column_id(0, SortType.ASCENDING);
                set_selection();
            });

            var scrolled = new Gtk.ScrolledWindow(null, null);
            scrolled.add(item_view);
            scrolled.expand = true;

            root_widget = scrolled;
        }

        public Gtk.Widget get_root() {
            return root_widget;
        }

        // Initialize the view displaying selections
        private void create_item_view() {
            item_view = new Gtk.TreeView.with_model(filter);

            // Do not show column headers
            item_view.headers_visible = false;

            // Optimization
            item_view.fixed_height_mode = true;

            // Do not enable Gtk seearch
            item_view.enable_search = false;

            // Create columns
            item_view.insert_column_with_attributes(-1, "Name", new CellRendererText(), "text", ITEM_VIEW_COLUMN_NAME);

            // Launch app on one click
            item_view.set_activate_on_single_click(true);

            // Launch app on row selection
            item_view.row_activated.connect(on_row_activated);
        }

        public bool key_event(Gdk.EventKey event_key) {
            if (handle_emacs_vim_nav(item_view, path, event_key))
                return true;

            var keycode = event_key.keyval;

            // Shift+Enter: the same launch, with the terminal left open once the command ends
            bool hold = only_shift(event_key.state);

            if (is_enter_key(keycode) && !filter.get_iter_first(out iter) && entry.text.length > 0) {
                execute_command(entry.text, hold);
                return true;
            }

            if (is_enter_key(keycode) && hold) {
                // The highlighted row, which Enter alone has the list activate
                Gtk.TreeModel model;
                Gtk.TreeIter selected;
                if (item_view.get_selection().get_selected(out model, out selected))
                    execute_command_from_selection(selected, true);
                else if (filter.get_iter(out selected, path))
                    execute_command_from_selection(selected, true);
                return true;
            }

            return false;
        }

        // called on enter from TreeView
        private void on_row_activated(Gtk.TreeView treeview, Gtk.TreePath row_path, Gtk.TreeViewColumn column) {
            filter.get_iter(out iter, row_path);
            execute_command_from_selection(iter);
        }

        // filter selection based on contents of Entry
        void on_entry_changed() {
            filter.refilter();
            set_selection();
        }

        // called on enter when in text box
        void on_entry_activated() {
            if (filter.get_iter(out iter, path))
                execute_command_from_selection(iter);
        }

        // traverse the model and show items with metadata that matches entry filter string
        private bool filter_func(Gtk.TreeModel m, Gtk.TreeIter iter) {
            string queryString = entry.get_text().down().strip();

            if (queryString.length > 0) {
                GLib.Value app_info;
                string strval;
                model.get_value(iter, ITEM_VIEW_COLUMN_NAME, out app_info);
                strval = app_info.get_string();

                // Match the whole query, not each word: here a space starts the command's arguments
                return (strval != null && strval.down().contains(queryString));
            } else {
                return true;
            }
        }

        private async void load_commands_from_path() {
            foreach (unowned string path in command_dirs(Environment.get_variable("PATH")))
                yield load_commands_from_dir(File.new_for_path(path));
        }

        private async void load_commands_from_dir(File app_dir) {
            try {
                // Follow links: most commands are links (alternatives), and is_command() needs their targets
                var attributes = FileAttribute.STANDARD_NAME + "," + FileAttribute.STANDARD_TYPE + "," + FileAttribute.ACCESS_CAN_EXECUTE;
                var enumerator = yield app_dir.enumerate_children_async(attributes, FileQueryInfoFlags.NONE, Priority.DEFAULT);

                while (true) {
                    var app_files = yield enumerator.next_files_async(FS_FILE_READ_COUNT, Priority.DEFAULT);

                    if (app_files == null)
                        break;

                    foreach (var info in app_files) {
                        if (!is_command(info))
                            continue;

                        string file_path = app_dir.get_child(info.get_name()).get_path();

                        model.append(out iter);
                        model.set(
                            iter,
                            ITEM_VIEW_COLUMN_NAME, file_path
                        );
                    }
                }
            } catch (Error err) {
                stderr.printf("Error: list_files failed: %s\n", err.message);
            }
        }

        // Highlight the first row: the best match for the text typed
        private void set_selection() {
            item_view.get_selection().set_mode(SelectionMode.SINGLE);
            if (path == null)
                path = new Gtk.TreePath.first();
            select_first_row(item_view, path);
        }

        public void show() {
            item_view.grab_focus();
        }

        // launch a desktop app
        public void execute_command_from_selection(Gtk.TreeIter selection, bool hold = false) {
            string cmd_path;
            filter.@get(selection, ITEM_VIEW_COLUMN_NAME, out cmd_path);

            if (cmd_path != null) execute_command(Shell.quote(cmd_path), hold);
        }

        /*
         * command is in shell syntax: a quoted path, or a typed command line with arguments.
         * By default the terminal exits when the program exits; with hold it stays open, showing
         * what the program wrote. GLib's own choice of terminal cannot be held open.
         */
        private void execute_command(string command, bool hold = false) {
            try {
                // The scope is named after the program the command runs, not the terminal it runs in
                string program = get_command_program(command);

                // if -q is given, run the command without opening a terminal emulator
                string[] ? terminal = this.quiet ? null : get_terminal_argv();

                AppInfo runner;
                if (this.quiet || terminal != null) {
                    var app_info = AppInfo.create_from_commandline(build_command_line(command, terminal, hold), null, GLib.AppInfoCreateFlags.NONE);
                    runner = get_runner_app_info(app_info, program);
                } else {
                    // GLib picks a terminal it knows, and runs the command outside a scope, as for a Terminal=true app
                    runner = AppInfo.create_from_commandline(build_command_line(command, null), null, GLib.AppInfoCreateFlags.NEEDS_TERMINAL);
                }

                if (!runner.launch(null, null))
                    stderr.printf("Error: execute_command failed\n");

                session_controller.quit();
            } catch (GLib.Error err) {
                stderr.printf("Error: execute_command failed: %s\n", err.message);
            }
        }
    }
}
