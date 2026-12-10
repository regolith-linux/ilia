using Gtk;

namespace Ilia {
    class DesktopAppPage : DialogPage, GLib.Object {
        private static GLib.Timer app_timer;
        private const int ITEM_VIEW_COLUMNS = 8;
        private const int ITEM_VIEW_COLUMN_ICON = 0;
        private const int ITEM_VIEW_COLUMN_NAME = 1;
        private const int ITEM_VIEW_COLUMN_MATCH = 2;
        private const int ITEM_VIEW_COLUMN_APPINFO = 3;
        // What the row shows: the name, and where the app comes from when another app has its name
        private const int ITEM_VIEW_COLUMN_MARKUP = 4;
        // The tooltip of such a row, its desktop file; null for other rows
        private const int ITEM_VIEW_COLUMN_TOOLTIP = 5;
        // The desktop action of the row, null for the row of the app itself
        private const int ITEM_VIEW_COLUMN_ACTION = 6;

        // Marks the rows of the apps whose actions Right shows
        private const string ACTIONS_CUE = "›";
        // How far the names of action rows are set in, in pixels
        private const int ACTION_INDENT = 24;
        // Drawn in the icon column of every action row, see desktop_action_icon()
        private GLib.Icon action_icon = desktop_action_icon();
        // Set while sync_expanded_rows() opens and closes rows
        private bool syncing_rows = false;
        // The font weight of the row's name: FAVORITE_WEIGHT for a pinned app, normal for other rows
        private const int ITEM_VIEW_COLUMN_FAVORITE = 7;
        // A slightly heavier name marks a favourite
        private const int FAVORITE_WEIGHT = (int) Pango.Weight.SEMIBOLD;

        // Number of past launches to store (to determine sort rank)
        private const uint HISTORY_MAX_LEN = 32;
        // Max number of files to read in sequence before yeilding
        private const int FS_FILE_READ_COUNT = 128;
        // Roots of app dirs env var.  See https://github.com/flatpak/flatpak/issues/1286#issuecomment-354554684
        private const string XDG_DATA_DIRS = "XDG_DATA_DIRS";
        // The message bus itself, which starts apps from their service files
        private const string DBUS_NAME = "org.freedesktop.DBus";
        private const string DBUS_PATH = "/org/freedesktop/DBus";
        // Time an app has to answer an activation request before the page closes
        private const int ACTIVATE_TIMEOUT_MS = 3000;
        // Longest a launch waits for the GPU information, from the key press or click
        private const int GPU_INFO_TIMEOUT_MS = 2000;

        // The widget to display list of available options
        private Gtk.TreeView item_view;
        // Shows the cue on the rows of apps with actions
        private Gtk.TreeViewColumn cue_column;
        // Model for selections: the apps, each with its actions under it. An action row is
        // only ever shown under the row of its app, see filter_func() and sync_expanded_rows().
        private Gtk.TreeStore model;
        // Access state from model
        private Gtk.TreeIter iter;
        // View on model of filtered elements
        private Gtk.TreeModelFilter filter;
        // Active icon theme
        private Gtk.IconTheme icon_theme;

        private Gtk.Entry entry;

        private GLib.Settings settings;

        private SessionContoller session_controller;

        private string[] launch_history;

        private HashTable<string, int> launch_counts;

        private int icon_size;

        // Set once an app is launched; the page closes afterwards
        private bool launching = false;

        // Rows that fail the word rule are shown when the words are subsequences of the name
        private bool fuzzy_matching;

        // Desktop ids and patterns of the apps that are never listed
        private string[] hidden_apps;

        // The fields of an app that filtering uses: the name and those in match-fields
        private AppField match_fields;

        // The place of each favourite in favorite-apps
        private HashTable<string, int> favorite_ranks;

        // The window manager, which a launch on a new workspace asks to switch
        private string wm_name;

        // The filter text the rows were last ranked for, and its words; for a filter with a
        // colon, the words before the first colon, which the apps are ranked for
        private string ? ranked_text = null;
        private string[] ranked_words = {};
        // For a filter with a colon, the words after the first colon, which the names of the
        // listed actions hold; null for a filter without a colon
        private string[] ? action_words = null;

        // The app whose actions are shown under its row (Right), or null
        private DesktopAppInfo ? expanded_app = null;

        private Gtk.Widget root_widget;

        private Gtk.TreePath path;

        // The desktop files, enumerated on a worker thread started as early as possible so that
        // the parse overlaps with GTK's own startup (theme CSS, fontconfig). Handed to the main
        // thread through an idle callback; only the main thread touches these fields.
        private static bool prefetch_started = false;
        private static bool prefetch_done = false;
        private static GLib.List<AppInfo> ? prefetched_apps = null;
        // The actions of the entries by desktop ID, read on the same thread (that reads the files again)
        private static HashTable<string, GenericArray<DesktopAction> > ? prefetched_actions = null;
        private static SourceFunc ? prefetch_waiter = null;

        // Set once the desktop files are in the model
        private bool apps_loaded = false;
        // Enter was pressed before the list arrived: launch the best match once it has
        private bool activate_when_loaded = false;
        // ... and Shift was held with it
        private bool activate_shifted_when_loaded = false;

        // The GPUs and the environment that starts a program on the other one
        private SwitcherooGpus gpus = new SwitcherooGpus();

        // That Enter was Ctrl+Enter: launch on a new workspace
        private bool new_workspace_when_loaded = false;

        public static void prefetch_apps() {
            if (prefetch_started) return;
            prefetch_started = true;
            // Let GIO set up its VFS on this thread before the worker starts. Otherwise the worker's
            // first GFile (a desktop entry whose Icon is a path) sets it up, and to do that it needs
            // GIO's module lock. GTK's startup on this thread can hold that lock at the same time while
            // it builds the GSettings backend, and the keyfile backend and dconf 51 create a GFile while
            // they are built, so each thread waits for the other forever. See
            // https://gitlab.gnome.org/GNOME/glib/-/issues/843 and
            // https://gitlab.gnome.org/GNOME/dconf/-/commit/0d7ead64 (file_is_on_nfs)
            GLib.Vfs.get_default();
            new Thread<void *>("ilia-apps", () => {
                var list = AppInfo.get_all();
                var actions = read_actions(list);
                Idle.add(() => {
                    prefetched_apps = (owned) list;
                    prefetched_actions = actions;
                    prefetch_done = true;
                    if (prefetch_waiter != null) {
                        var waiter = (owned) prefetch_waiter;
                        waiter();
                    }
                    return false;
                }, Priority.HIGH);
                return null;
            });
        }

        private static HashTable<string, GenericArray<DesktopAction> > read_actions(GLib.List<AppInfo> app_list) {
            var actions = new HashTable<string, GenericArray<DesktopAction> >(str_hash, str_equal);
            foreach (unowned AppInfo app in app_list) {
                var desktop_app = app as DesktopAppInfo;
                if (desktop_app == null || desktop_app.get_id() == null || !desktop_app.should_show())
                    continue;

                var app_actions = new GenericArray<DesktopAction>();
                foreach (var action in get_desktop_actions(desktop_app))
                    app_actions.add(action);
                if (app_actions.length > 0)
                    actions.insert(desktop_app.get_id(), app_actions);
            }
            return actions;
        }

        private async GLib.List<AppInfo> get_app_list() {
            prefetch_apps();
            if (!prefetch_done) {
                prefetch_waiter = get_app_list.callback;
                yield;
            }
            return (owned) prefetched_apps;
        }

        public string get_name() {
            return "<u>A</u>pplications";
        }

        public string get_icon_name() {
            return "view-app-grid-symbolic";
        }

        public string get_help() {
            return "This dialog allows for the launching of desktop applications. Initially all desktop apps are presented. The user may filter the list in the top text box. The arrow keys may be used to select from the list, and enter or clicking on an item will launch it. Apps that prefer the discrete GPU are launched on it, and with shift held, the item is launched on the other GPU of a machine with two. Applications that offer additional actions, such as opening a new window, are marked with › at the end of their row: the right arrow key, or a click on the mark, shows the actions under the application, and the left arrow key hides them. Actions are also listed under their application once the filter text names them, and a filter written as \"application:action\" lists the actions of the matching applications.";
        }

        public char get_keybinding() {
            return 'a';
        }

        public HashTable<string, string> ? get_keybindings() {
            var keybindings = new HashTable<string, string ?>(str_hash, str_equal);

            keybindings.set("enter", "Launch Application");
            keybindings.set("shift+enter", "Launch on Other GPU");
            keybindings.set("ctrl+delete", "Hide Application");
            keybindings.set("right", "Show Actions");
            keybindings.set("left", "Hide Actions");
            keybindings.set("ctrl+f", "Add or Remove Favorite");
            keybindings.set("alt+up", "Move Favorite Up");
            keybindings.set("alt+down", "Move Favorite Down");
            keybindings.set("ctrl+enter", "Launch on a New Workspace");

            return keybindings;
        }

        public async void initialize(GLib.Settings settings, HashTable<string, string ?> arg_map, Gtk.Entry entry, SessionContoller sessionController, string wm_name, bool is_wayland) throws GLib.Error {
            app_timer = new GLib.Timer();
            app_timer.start();
            // Ask about the GPUs now, so the answer is there when a launch needs it
            gpus.start.begin();
            this.settings = settings;
            this.entry = entry;
            this.session_controller = sessionController;
            this.wm_name = wm_name;

            launch_history = settings.get_strv("app-launch-counts");
            launch_counts = load_launch_counts(launch_history);
            icon_size = settings.get_int("icon-size");
            fuzzy_matching = settings.get_boolean("fuzzy-matching");
            hidden_apps = settings.get_strv("hidden-apps");
            match_fields = AppField.NAME | AppField.from_names(settings.get_strv("match-fields"));
            favorite_ranks = rank_favorites(settings.get_strv("favorite-apps"));
            // Changes by other programs, and the page's own: its keys only write the setting
            settings.changed["favorite-apps"].connect(on_favorites_changed);

            model = new Gtk.TreeStore(ITEM_VIEW_COLUMNS, typeof (Gdk.Pixbuf), typeof (string), typeof (AppMatch), typeof (DesktopAppInfo),
                                      typeof (string), typeof (string), typeof (DesktopAction), typeof (int));

            filter = new Gtk.TreeModelFilter(model, null);
            filter.set_visible_func(filter_func);

            create_item_view();

            var scrolled = new Gtk.ScrolledWindow(null, null);
            scrolled.get_style_context().add_class("scrolled_window");
            scrolled.add(item_view);
            scrolled.expand = true;

            root_widget = scrolled;

            // Keys can arrive before the list does: the navigation handler needs a path
            set_selection();

            // The window is built and shown while the desktop files are still being read
            var app_list = yield get_app_list();

            load_apps(app_list);

            model.set_sort_func(ITEM_VIEW_COLUMN_NAME, app_sort_func);
            model.set_sort_column_id(ITEM_VIEW_COLUMN_NAME, SortType.ASCENDING);

            // Text typed before the list arrived may list actions under their apps
            refilter();
            set_selection();
            apps_loaded = true;
            if (activate_when_loaded && new_workspace_when_loaded)
                launch_selected_on_new_workspace();
            else if (activate_when_loaded)
                activate_highlighted(activate_shifted_when_loaded);

            // Load app icons once the list is on screen. The model must only be
            // accessed from the GTK main thread: walking it from another thread races
            // with the re-sort done on every keystroke (ilia#78, ilia#90).
            if (icon_size > 0)
                Idle.add(() => { start_icon_loading(); return false; }, Priority.DEFAULT_IDLE);
        }

        public Gtk.Widget get_root() {
            return root_widget;
        }

        public bool key_event(Gdk.EventKey key) {
            if (is_enter_key(key.keyval) && only_control(key)) {
                // Taken here, or the list would launch the app as for Enter
                if (apps_loaded) {
                    launch_selected_on_new_workspace();
                } else {
                    activate_when_loaded = true;
                    new_workspace_when_loaded = true;
                }
                return true;
            }
            if (is_enter_key(key.keyval) && (!apps_loaded || only_shift(key.state))) {
                // Shift+Enter launches the highlighted app on the other GPU
                activate_highlighted(only_shift(key.state));
                return true;
            }
            if (key.keyval == Gdk.Key.Delete && (key.state & Gdk.ModifierType.CONTROL_MASK) != 0) {
                // Taken whether or not a row is highlighted: it never edits the filter here
                hide_selected_app();
                return true;
            }
            if (is_favorite_key(key)) {
                toggle_selected_favorite();
                return true;
            }
            if ((key.keyval == Gdk.Key.Up || key.keyval == Gdk.Key.Down) && only_alt(key)) {
                // Taken even when the favourite cannot move, so that the selection does not move instead
                move_selected_favorite(key.keyval == Gdk.Key.Up);
                return true;
            }
            if (key.keyval == Gdk.Key.Right)
                return on_right_key();
            if (key.keyval == Gdk.Key.Left)
                return on_left_key();
            return handle_emacs_vim_nav(item_view, path, key);
        }

        // Ctrl+f is ilia's on this page, also when i3 binds it
        public bool owns_key(Gdk.EventKey key) {
            return is_favorite_key(key);
        }

        // Ctrl+f, which pins or unpins the highlighted app
        private static bool is_favorite_key(Gdk.EventKey key) {
            return (key.keyval == Gdk.Key.f || key.keyval == Gdk.Key.F) && only_control(key);
        }

        // Control held, without Alt or Super
        private static bool only_control(Gdk.EventKey key) {
            return (key.state & Gdk.ModifierType.CONTROL_MASK) != 0
                   && (key.state & (Gdk.ModifierType.MOD1_MASK | Gdk.ModifierType.SUPER_MASK)) == 0;
        }

        // Alt held, without Control or Super
        private static bool only_alt(Gdk.EventKey key) {
            return (key.state & Gdk.ModifierType.MOD1_MASK) != 0
                   && (key.state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SUPER_MASK)) == 0;
        }

        // The AppMatch of the highlighted row, or null when no row is highlighted
        private AppMatch ? selected_match() {
            Gtk.TreeModel selected_model;
            Gtk.TreeIter selected;
            if (!item_view.get_selection().get_selected(out selected_model, out selected))
                return null;

            AppMatch match;
            filter.@get(selected, ITEM_VIEW_COLUMN_MATCH, out match);
            return match;
        }

        // The desktop id of the highlighted app, or null when no row or an action row is highlighted
        private string ? selected_app_id() {
            AppMatch ? match = selected_match();
            return match != null && !match.is_action ? match.id : null;
        }

        /**
         * Pin the highlighted app, or unpin it when it is a favourite. The favourites are read
         * as they are stored now, so changes other programs made since the page opened are kept.
         * Favourites are apps: nothing happens on an action row.
         */
        private void toggle_selected_favorite() {
            string ? id = selected_app_id();
            if (id == null)
                return;

            settings.set_strv("favorite-apps", toggle_favorite(settings.get_strv("favorite-apps"), id));
            GLib.Settings.sync();
        }

        /**
         * Move the highlighted favourite before the favourite shown above it, or after the one
         * shown below it, as stored now. Nothing moves while the filter holds words, which may
         * leave out favourites between the two; nor when the highlighted app is no favourite, or
         * no favourite is shown on that side of it.
         */
        private void move_selected_favorite(bool up) {
            Gtk.TreeModel selected_model;
            Gtk.TreeIter selected;
            if (!item_view.get_selection().get_selected(out selected_model, out selected) || ranked_words.length > 0)
                return;

            // Without words the favourites come first, so the neighbouring favourite is the neighbouring row
            Gtk.TreeIter neighbor = selected;
            if (!(up ? filter.iter_previous(ref neighbor) : filter.iter_next(ref neighbor)))
                return;
            AppMatch match;
            filter.@get(selected, ITEM_VIEW_COLUMN_MATCH, out match);
            AppMatch neighbor_match;
            filter.@get(neighbor, ITEM_VIEW_COLUMN_MATCH, out neighbor_match);
            if (!favorite_ranks.contains(match.id) || !favorite_ranks.contains(neighbor_match.id))
                return;

            settings.set_strv("favorite-apps", move_favorite(settings.get_strv("favorite-apps"), match.id, neighbor_match.id, up));
            GLib.Settings.sync();
        }

        /**
         * Mark and order the rows for favorite-apps as it is now, whoever changed it. The
         * highlighted app, or action, stays highlighted. Only app rows are marked.
         */
        private void on_favorites_changed() {
            favorite_ranks = rank_favorites(settings.get_strv("favorite-apps"));
            // Rows read later are marked as they are added
            if (!apps_loaded)
                return;

            AppMatch ? selected = selected_match();
            // A changed row of a sorted store moves at once: leave the rows in place until all are marked
            model.set_sort_column_id(Gtk.SortColumn.UNSORTED, SortType.ASCENDING);
            Gtk.TreeIter row_iter;
            for (bool next = model.get_iter_first(out row_iter); next; next = model.iter_next(ref row_iter)) {
                AppMatch match;
                model.@get(row_iter, ITEM_VIEW_COLUMN_MATCH, out match);
                model.set(row_iter, ITEM_VIEW_COLUMN_FAVORITE, favorite_weight(match.id));
            }
            model.set_sort_column_id(ITEM_VIEW_COLUMN_NAME, SortType.ASCENDING);

            if (selected != null)
                select_match(selected);
        }

        // The font weight of the name of an app
        private int favorite_weight(string id) {
            return favorite_ranks.contains(id) ? FAVORITE_WEIGHT : (int) Pango.Weight.NORMAL;
        }

        // Highlight the row of an app or action, if it is shown
        private void select_match(AppMatch target) {
            Gtk.TreeIter app_row;
            for (bool next = filter.get_iter_first(out app_row); next; next = filter.iter_next(ref app_row)) {
                AppMatch match;
                filter.@get(app_row, ITEM_VIEW_COLUMN_MATCH, out match);
                if (match == target) {
                    select_row(filter.get_path(app_row));
                    return;
                }
                if (target.app != match)
                    continue;
                // An action is shown only while its app is open
                Gtk.TreeIter action_row;
                for (bool more = filter.iter_children(out action_row, app_row); more; more = filter.iter_next(ref action_row)) {
                    filter.@get(action_row, ITEM_VIEW_COLUMN_MATCH, out match);
                    var action_path = filter.get_path(action_row);
                    if (match == target && item_view.is_row_expanded(filter.get_path(app_row))) {
                        select_row(action_path);
                        return;
                    }
                }
                select_row(filter.get_path(app_row));
                return;
            }
        }

        /**
         * Right: show the actions of the highlighted app under it, or, once they are shown,
         * highlight the first of them. On one of those actions it does nothing.
         *
         * @return false when the highlighted row has no actions to show, so Right switches pages
         */
        private bool on_right_key() {
            var row = selected_path();
            if (row == null)
                return false;
            if (in_expanded_app(row)) {
                if (row.get_depth() == 1) {
                    row.down();
                    select_row(row);
                }
                return true;
            }

            Gtk.TreeIter selected;
            filter.get_iter(out selected, row);
            if (!has_actions(selected))
                return false;
            DesktopAppInfo app_info;
            filter.@get(selected, ITEM_VIEW_COLUMN_APPINFO, out app_info);
            expand_app(app_info);
            return true;
        }

        /**
         * Left: hide the actions shown under an app, from the app or from one of the actions
         *
         * @return false on any other row, so Left switches pages
         */
        private bool on_left_key() {
            if (!in_expanded_app(selected_path()))
                return false;
            collapse_app();
            return true;
        }

        /**
         * Show all the actions of an app under its row, which is highlighted, whatever the
         * filter lists. The actions of any other app that were shown this way are hidden.
         */
        private void expand_app(DesktopAppInfo app_info) {
            collapse_app();
            expanded_app = app_info;
            refilter();
            select_row(app_row_path(app_info));
        }

        /**
         * Hide the actions shown under an app. When one of them was highlighted, the app is.
         */
        private void collapse_app() {
            if (expanded_app == null)
                return;
            var app_row = app_row_path(expanded_app);
            expanded_app = null;
            if (app_row != null)
                item_view.collapse_row(app_row);
            // The filter may list some of the actions under the app again
            refilter();
        }

        // Moving the highlight off the app whose actions are shown, and off those actions, hides them
        private void on_cursor_changed() {
            if (syncing_rows)
                return;
            Gtk.TreePath ? cursor;
            item_view.get_cursor(out cursor, null);
            if (expanded_app != null && !in_expanded_app(cursor))
                collapse_app();
        }

        // A click on the cue shows or hides the actions of the app, and launches nothing
        private bool on_cue_pressed(Gdk.EventButton event) {
            if (event.window != item_view.get_bin_window())
                return false;
            Gtk.TreePath row;
            unowned Gtk.TreeViewColumn column;
            int cell_x, cell_y;
            if (!item_view.get_path_at_pos((int) event.x, (int) event.y, out row, out column, out cell_x, out cell_y) || column != cue_column)
                return false;

            Gtk.TreeIter clicked;
            filter.get_iter(out clicked, row);
            if (!has_actions(clicked))
                return false;
            // The second press of a double click is taken too, so that it does not launch the app
            if (event.type == Gdk.EventType.BUTTON_PRESS) {
                DesktopAppInfo app_info;
                filter.@get(clicked, ITEM_VIEW_COLUMN_APPINFO, out app_info);
                if (app_info == expanded_app)
                    collapse_app();
                else
                    expand_app(app_info);
            }
            return true;
        }

        // The path of the row of an app itself, or null when the filter does not list it
        private Gtk.TreePath ? app_row_path(DesktopAppInfo app_info) {
            Gtk.TreeIter row;
            for (bool next = filter.get_iter_first(out row); next; next = filter.iter_next(ref row)) {
                DesktopAppInfo row_app;
                filter.@get(row, ITEM_VIEW_COLUMN_APPINFO, out row_app);
                if (row_app == app_info)
                    return filter.get_path(row);
            }
            return null;
        }

        /**
         * True for the row of an app that has actions to show, whether the filter lists any of
         * them or not: the cue marks it, and Right shows them
         */
        private bool has_actions(Gtk.TreeIter filter_row) {
            Gtk.TreeIter app_row;
            filter.convert_iter_to_child_iter(out app_row, filter_row);
            Gtk.TreeIter action_row;
            for (bool next = model.iter_children(out action_row, app_row); next; next = model.iter_next(ref action_row)) {
                AppMatch match;
                model.@get(action_row, ITEM_VIEW_COLUMN_MATCH, out match);
                if (!match.removed)
                    return true;
            }
            return false;
        }

        // True if row is the row of the app whose actions are shown, or of one of those actions
        private bool in_expanded_app(Gtk.TreePath ? row) {
            if (row == null || expanded_app == null)
                return false;
            var app_row = app_row_path(expanded_app);
            return app_row != null && (row.compare(app_row) == 0 || row.is_descendant(app_row));
        }

        private Gtk.TreePath ? selected_path() {
            Gtk.TreeModel selected_model;
            Gtk.TreeIter selected;
            if (!item_view.get_selection().get_selected(out selected_model, out selected))
                return null;
            return selected_model.get_path(selected);
        }

        // Highlight a row, and have Ctrl+n and Ctrl+p start from it
        private void select_row(Gtk.TreePath row) {
            item_view.set_cursor(row, null, false);
            move_path_to(path, row);
        }

        /**
         * Hide the highlighted app or action: add its desktop id, or <desktop id>#<action id>,
         * to the hidden-apps setting, unless it is listed already, and take its rows out of
         * the list. The row that takes its place is highlighted, or the new last row when it
         * was the last; see select_after_hidden_action() for an action.
         *
         * The setting is read again rather than taken from startup, so the id is added to
         * the list as it is stored now.
         */
        private void hide_selected_app() {
            Gtk.TreeModel selected_model;
            Gtk.TreeIter selected;
            if (!item_view.get_selection().get_selected(out selected_model, out selected))
                return;

            AppMatch match;
            DesktopAppInfo app_info;
            filter.@get(selected, ITEM_VIEW_COLUMN_MATCH, out match, ITEM_VIEW_COLUMN_APPINFO, out app_info);
            if (match == null)
                return;
            var position = filter.get_path(selected);

            string[] hidden = settings.get_strv("hidden-apps");
            if (!(match.id in hidden)) {
                hidden += match.id;
                settings.set_strv("hidden-apps", hidden);
                GLib.Settings.sync();
            }

            match.removed = true;
            // An app goes with the actions shown under it
            if (app_info == expanded_app && !match.is_action)
                expanded_app = null;
            refilter();
            // The app it shared its name with may now be the only one
            update_origins();

            if (match.is_action) {
                // The app loses its cue with its last action
                refresh_app_row(app_info);
                select_after_hidden_action(app_info, position);
            } else {
                select_top_level_row(position.get_indices()[0]);
            }
        }

        /**
         * After an action was hidden, highlight the action that takes its place under the app,
         * else the new last action there, else the app, whose actions are then closed. When the
         * app was only listed for that action, the row that takes the app's place is.
         */
        private void select_after_hidden_action(DesktopAppInfo app_info, Gtk.TreePath action_row) {
            var app_row = app_row_path(app_info);
            if (app_row == null) {
                select_top_level_row(action_row.get_indices()[0]);
                return;
            }
            Gtk.TreeIter app_iter;
            filter.get_iter(out app_iter, app_row);
            int remaining = item_view.is_row_expanded(app_row) ? filter.iter_n_children(app_iter) : 0;
            if (remaining == 0) {
                if (app_info == expanded_app)
                    expanded_app = null;
                select_row(app_row);
                return;
            }
            select_row(new Gtk.TreePath.from_indices(app_row.get_indices()[0], int.min(action_row.get_indices()[1], remaining - 1)));
        }

        // Highlight the app row at index, or the last one when there are fewer
        private void select_top_level_row(int index) {
            if (filter.iter_n_children(null) == 0)
                return;
            move_path_to(path, new Gtk.TreePath.from_indices(index));
            clamp_path_to_rows(path, filter);
            item_view.set_cursor(path, null, false);
        }

        /**
         * Have the view take the row of an app again, so that the cue, also as assistive
         * technology reads it, follows the actions it has left
         */
        private void refresh_app_row(DesktopAppInfo app_info) {
            var app_row = app_row_path(app_info);
            if (app_row == null)
                return;
            Gtk.TreeIter filter_iter, row;
            filter.get_iter(out filter_iter, app_row);
            filter.convert_iter_to_child_iter(out row, filter_iter);
            model.row_changed(model.get_path(row), row);
        }

        /**
         * Highlight the best match for the text typed: the first app, or the action listed
         * under it that ranks above it
         */
        private void set_selection() {
            item_view.get_selection().set_mode(SelectionMode.SINGLE);
            if (path == null)
                path = new Gtk.TreePath.first();
            select_first_row(item_view, path);

            Gtk.TreeIter first;
            if (!filter.get_iter_first(out first))
                return;
            int best = best_listed_action(first);
            if (best >= 0)
                select_row(new Gtk.TreePath.from_indices(0, best));
        }

        /**
         * The index of the action listed under an app row of the filter that ranks first, if it
         * ranks above the app itself; else -1. With a colon, the app row stands for its actions,
         * the first of which is taken.
         */
        private int best_listed_action(Gtk.TreeIter app_row) {
            AppMatch app_match;
            filter.@get(app_row, ITEM_VIEW_COLUMN_MATCH, out app_match);
            AppMatch ? best = action_words == null && app_match.tier != AppTier.NONE ? app_match : null;
            int best_index = -1;
            Gtk.TreeIter action_row;
            int index = 0;
            for (bool next = filter.iter_children(out action_row, app_row); next; next = filter.iter_next(ref action_row), ++index) {
                AppMatch match;
                filter.@get(action_row, ITEM_VIEW_COLUMN_MATCH, out match);
                if (!lists_action(match))
                    continue;
                if (best == null || (action_words == null && compare_app_matches(match, best, launch_counts) < 0)) {
                    best = match;
                    best_index = index;
                }
            }
            return best_index;
        }

        public void show() {
            item_view.grab_focus ();
            debug("DesktopAppPage ready to accept keystrokes (%.3f seconds since app start)", app_timer.elapsed());
        }

        // Initialize the view displaying selections
        private void create_item_view() {
            item_view = new Gtk.TreeView.with_model(filter);
            item_view.get_style_context().add_class("item_view");
            // Do not show column headers
            item_view.headers_visible = false;

            // Optimization
            item_view.fixed_height_mode = true;

            // Disable Gtk search
            item_view.enable_search = false;

            // The actions of an app are listed under it, set in, once Right shows them. The
            // cue at the end of the row stands in for GTK's expander arrow.
            item_view.show_expanders = false;
            item_view.level_indentation = ACTION_INDENT;

            // Create columns
            if (icon_size > 0)
                item_view.insert_column_with_data_func(-1, "Icon", new CellRendererPixbuf(), render_icon);

            int columns = item_view.insert_column_with_attributes(-1, "Name", new CellRendererText(), "markup", ITEM_VIEW_COLUMN_MARKUP,
                                                                  "weight", ITEM_VIEW_COLUMN_FAVORITE);
            var name_column = item_view.get_column(columns - 1);
            name_column.expand = true;
            // Its cell is the one assistive technology reports as expandable and expanded
            item_view.set_expander_column(name_column);
            item_view.set_tooltip_column(ITEM_VIEW_COLUMN_TOOLTIP);

            var cue_renderer = new CellRendererText();
            // As wide whatever row is measured first
            cue_renderer.width_chars = 2;
            cue_renderer.xalign = 0.5f;
            columns = item_view.insert_column_with_data_func(-1, "Actions", cue_renderer, render_cue);
            cue_column = item_view.get_column(columns - 1);

            // The list keeps the table role it has always had: GTK makes the view of a tree
            // model a tree table
            item_view.get_accessible().set_role(Atk.Role.TABLE);

            // Launch app on one click
            item_view.set_activate_on_single_click(true);

            // Launch app on row selection
            item_view.row_activated.connect(on_row_activated);

            // A click launches the row it was pressed and released on, and Shift+click launches it
            // on the other GPU. The tree view does not activate rows for clicks with Shift held,
            // which it takes to extend the selection, and its own single-click activation needs
            // the row to be highlighted under the pointer, which it may not be under an X11
            // pointer grab; so clicks are followed here as well.
            item_view.button_press_event.connect(on_button_pressed);
            item_view.button_release_event.connect(on_button_released);
            item_view.cursor_changed.connect(on_cursor_changed);
        }

        // The row the primary button was pressed on, and whether Shift was held
        private Gtk.TreePath ? clicked_path = null;
        private bool clicked_shifted = false;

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
            if (on_cue_pressed(event)) {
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
            if (released_path != null && released_path.compare(pressed_path) == 0 && filter.get_iter(out iter, released_path))
                execute_app(iter, clicked_shifted);
            return false;
        }

        /**
         * An app row shows the app's icon. An action row, whose name is only the action's
         * own, shows the action icon in the theme's insensitive (dimmed) colour instead, the
         * same on every action row: the app it belongs to is the row above.
         */
        private void render_icon(Gtk.TreeViewColumn column, Gtk.CellRenderer cell, Gtk.TreeModel row_model, Gtk.TreeIter row) {
            Gdk.Pixbuf ? icon;
            DesktopAction ? action;
            row_model.@get(row, ITEM_VIEW_COLUMN_ICON, out icon, ITEM_VIEW_COLUMN_ACTION, out action);

            var icon_cell = (Gtk.CellRendererPixbuf) cell;
            if (action != null)
                icon_cell.gicon = action_icon;
            else
                icon_cell.pixbuf = icon;
            icon_cell.sensitive = action == null;
        }

        // The cue marks the rows of the apps with actions to show
        private void render_cue(Gtk.TreeViewColumn column, Gtk.CellRenderer cell, Gtk.TreeModel row_model, Gtk.TreeIter row) {
            ((Gtk.CellRendererText) cell).text = has_actions(row) ? ACTIONS_CUE : "";
        }

        private void refilter() {
            filter.refilter();
            sync_expanded_rows();
        }

        /**
         * Open the rows of the apps the filter lists actions of, and of the app whose actions
         * Right showed; close the others. The actions of a closed app are in the filter, so
         * that assistive technology reports its row as expandable, but not on screen.
         */
        private void sync_expanded_rows() {
            syncing_rows = true;
            Gtk.TreeIter row;
            for (bool next = filter.get_iter_first(out row); next; next = filter.iter_next(ref row)) {
                DesktopAppInfo app_info;
                filter.@get(row, ITEM_VIEW_COLUMN_APPINFO, out app_info);
                Gtk.TreeIter app_row;
                filter.convert_iter_to_child_iter(out app_row, row);
                var row_path = filter.get_path(row);
                if (app_info == expanded_app || app_lists_actions(app_row))
                    item_view.expand_row(row_path, false);
                else
                    item_view.collapse_row(row_path);
            }
            syncing_rows = false;
        }

        // called on enter from TreeView
        private void on_row_activated(Gtk.TreeView treeview, Gtk.TreePath row_path, Gtk.TreeViewColumn column) {
            filter.get_iter(out iter, row_path);
            execute_app(iter);
        }

        // filter selection based on contents of Entry
        void on_entry_changed() {
            // Any change to the filter hides the actions shown under an app
            expanded_app = null;
            item_view.collapse_all();

            rank_rows();
            // Cause resorting
            // TODO: find cleaner way of causing re-sort
            model.set_sort_func(ITEM_VIEW_COLUMN_NAME, app_sort_func);
            refilter();
            set_selection();
        }

        // called on enter when in text box
        void on_entry_activated() {
            activate_highlighted(false);
        }

        /*
         * Launch the highlighted app, on the other GPU when shifted; once the list has loaded
         * if it has not yet
         */
        private void activate_highlighted(bool shifted) {
            if (!apps_loaded) {
                activate_when_loaded = true;
                activate_shifted_when_loaded = shifted;
                return;
            }
            if (filter.get_iter(out iter, path))
                execute_app(iter, shifted);
        }

        /**
         * Rank every row for the text in the filter box, unless that was done already
         *
         * Filtering and sorting both use the ranks, and either may run first for a new text.
         */
        private void rank_rows() {
            string text = entry.get_text();
            if (text == ranked_text)
                return;
            ranked_text = text;
            string[] program_words, words_after_colon;
            if (split_action_query(text, out program_words, out words_after_colon)) {
                ranked_words = program_words;
                action_words = words_after_colon;
            } else {
                ranked_words = query_words(text);
                action_words = null;
            }

            model.@foreach((rows, row_path, row) => {
                AppMatch match;
                rows.@get(row, ITEM_VIEW_COLUMN_MATCH, out match);
                if (match != null)
                    match.rank(ranked_words, fuzzy_matching);
                return false;
            });
        }

        /**
         * True for an action row the filter text lists under its app: with a colon, an action
         * of an app listed for the words before it (any app without words) whose name holds
         * the words after it; without one, an action that the words name, see AppMatch.for_action()
         */
        private bool lists_action(AppMatch match) {
            if (match.removed || match.app.removed)
                return false;
            if (action_words != null)
                return (ranked_words.length == 0 || match.app.tier != AppTier.NONE) && match.names_action_with(action_words);
            return ranked_words.length > 0 && match.tier != AppTier.NONE;
        }

        // True if the filter text lists any of the actions of the app of a row of the model
        private bool app_lists_actions(Gtk.TreeIter app_row) {
            Gtk.TreeIter action_row;
            for (bool next = model.iter_children(out action_row, app_row); next; next = model.iter_next(ref action_row)) {
                AppMatch match;
                model.@get(action_row, ITEM_VIEW_COLUMN_MATCH, out match);
                if (lists_action(match))
                    return true;
            }
            return false;
        }

        /**
         * What an app row of the model ranks by for a filter without a colon: the better of
         * the app itself, when the words match it, and the actions listed under it
         */
        private AppMatch group_match(Gtk.TreeIter app_row) {
            AppMatch app_match;
            model.@get(app_row, ITEM_VIEW_COLUMN_MATCH, out app_match);
            AppMatch ? best = app_match.tier != AppTier.NONE ? app_match : null;
            Gtk.TreeIter action_row;
            for (bool next = model.iter_children(out action_row, app_row); next; next = model.iter_next(ref action_row)) {
                AppMatch match;
                model.@get(action_row, ITEM_VIEW_COLUMN_MATCH, out match);
                if (lists_action(match) && (best == null || compare_app_matches(match, best, launch_counts) < 0))
                    best = match;
            }
            return best ?? app_match;
        }

        /**
         * Sort function for the application list
         *
         * With a filter, app rows go by the tiers of compare_app_matches(), favourites first in
         * each, an app that the filter lists actions of by the best of it and them; without one,
         * favourites first and then the rest by the testable compare_desktop_apps utility
         * function. With a colon, the apps go in the order the words before it give them. The
         * actions under an app keep the order of its entry.
         */
        private int app_sort_func(TreeModel model, TreeIter a, TreeIter b) {
            rank_rows();

            // The actions under an app
            Gtk.TreeIter parent;
            if (model.iter_parent(out parent, a)) {
                DesktopAction action_a, action_b;
                model.@get(a, ITEM_VIEW_COLUMN_ACTION, out action_a);
                model.@get(b, ITEM_VIEW_COLUMN_ACTION, out action_b);
                return action_a.position - action_b.position;
            }

            if (ranked_words.length > 0) {
                if (action_words != null) {
                    AppMatch match_a, match_b;
                    model.@get(a, ITEM_VIEW_COLUMN_MATCH, out match_a);
                    model.@get(b, ITEM_VIEW_COLUMN_MATCH, out match_b);
                    return compare_app_matches(match_a, match_b, launch_counts, favorite_ranks);
                }
                return compare_app_matches(group_match(a), group_match(b), launch_counts, favorite_ranks);
            }

            // Without words before a colon, the apps go in the order of the list without a filter
            string query_string = action_words != null ? "" : entry.get_text().down();

            DesktopAppInfo app_a, app_b;
            model.@get(a, ITEM_VIEW_COLUMN_APPINFO, out app_a);
            model.@get(b, ITEM_VIEW_COLUMN_APPINFO, out app_b);

            int by_favorite = compare_favorites(app_a.get_id(), app_b.get_id(), favorite_ranks);
            if (by_favorite != 0)
                return by_favorite;

            return compare_desktop_apps(
                app_a.get_name().down(),
                app_b.get_name().down(),
                app_a.get_id(),
                app_b.get_id(),
                query_string,
                launch_counts
            );
        }

        private HashTable<string, int> load_launch_counts(string[] history) {
            var table = new HashTable<string, int>(str_hash, str_equal);

            for (int i = 0; i < history.length; ++i) {
                var app_name = history[i];
                if (table.contains(app_name))
                    table.replace(app_name, table.get(app_name) + 1);
                else
                    table.insert(app_name, 1);
            }


            return table;
        }

        // traverse the model and show items with metadata that matches entry filter string
        private bool filter_func(Gtk.TreeModel m, Gtk.TreeIter iter) {
            rank_rows();

            AppMatch match;
            DesktopAppInfo app_info;
            model.@get(iter, ITEM_VIEW_COLUMN_MATCH, out match, ITEM_VIEW_COLUMN_APPINFO, out app_info);
            if (match == null || match.removed || (match.is_action && match.app.removed))
                return false;

            if (match.is_action) {
                // Under the app whose actions Right showed: all of them
                if (app_info == expanded_app)
                    return true;
                // Under an app the filter lists actions of: those, else all, which stay out of
                // sight under the closed row of the app (see sync_expanded_rows())
                Gtk.TreeIter app_row;
                model.iter_parent(out app_row, iter);
                return lists_action(match) || !app_lists_actions(app_row);
            }

            // An app the filter lists actions of is shown with them, and the app whose
            // actions Right showed stays
            if (app_info == expanded_app || app_lists_actions(iter))
                return true;
            // With a colon only the apps with actions to list are
            if (action_words != null)
                return false;
            // Without a filter every app is listed
            if (ranked_words.length == 0)
                return true;
            // Each word may match one of the fields in match-fields
            return match.tier != AppTier.NONE;
        }

        private void load_apps(GLib.List<AppInfo> app_list) {
            // determine theme for icons
            icon_theme = Gtk.IconTheme.get_default();
            // Set a blank icon to avoid visual jank as real icons are loaded. It stays for apps
            // without a loadable icon, so it must be transparent (a new pixbuf is not cleared).
            Gdk.Pixbuf ? blank_icon = null;
            if (icon_size > 0) {
                blank_icon = new Gdk.Pixbuf(Gdk.Colorspace.RGB, true, 8, icon_size, icon_size);
                blank_icon.fill(0x00000000);
            }

            foreach (AppInfo appinfo in app_list) {
                read_desktop_file(appinfo as DesktopAppInfo, blank_icon);
            }
            update_origins();
            debug("Finished loading all apps (%.3f seconds since app start)", app_timer.elapsed());
        }

        // app_info is the object from AppInfo.get_all(): creating a new DesktopAppInfo from the
        // id would parse the desktop file a second time
        private void read_desktop_file(DesktopAppInfo ? app_info, Gdk.Pixbuf ? icon_img) {
            if (app_info != null && app_info.should_show() && !is_hidden_app(app_info.get_id() ?? "", hidden_apps)) {
                string app_id = app_info.get_id() ?? "";

                var app_match = desktop_app_match(app_info, match_fields);
                var app_row = append_row(null, app_info.get_name(), app_match, app_info, null, icon_img);

                // Each action the entry declares has a row under the app, shown once Right expands it, or
                // when the filter names it (see filter_func()). An action is counted, and hidden by
                // Ctrl+Delete, as <desktop id>#<action id>.
                unowned GenericArray<DesktopAction> ? actions = app_info.get_id() != null ? prefetched_actions.lookup(app_info.get_id()) : null;

                if (actions != null) {
                    foreach (var action in actions) {
                        string key = launch_history_key(app_id, action.id);
                        if (is_hidden_app(key, hidden_apps))
                            continue;
                        string name = desktop_action_row_name(action);
                        var match = desktop_action_match(app_match, action);
                        append_row(app_row, name, match, app_info, action, null);
                    }
                }
            }
        }

        /**
         * Set what each row shows. When an app of the same name comes from another place, for
         * example the same program installed from the distribution and from Flatpak, the row
         * shows where it comes from after the name, and its tooltip is the desktop file. Other
         * rows show only the name. Hidden apps don't count. Only rows that change are set.
         * Action rows keep the name they were added with.
         */
        private void update_origins() {
            string[] data_dirs = { Environment.get_user_data_dir() };
            foreach (var dir in Environment.get_system_data_dirs())
                data_dirs += dir;

            Gtk.TreeIter[] rows = {};
            string[] names = {};
            string ? [] origins = {};
            Gtk.TreeIter row_iter;
            for (bool next = model.get_iter_first(out row_iter); next; next = model.iter_next(ref row_iter)) {
                AppMatch match;
                DesktopAppInfo app_info;
                DesktopAction ? action;
                model.@get(row_iter, ITEM_VIEW_COLUMN_MATCH, out match, ITEM_VIEW_COLUMN_APPINFO, out app_info,
                           ITEM_VIEW_COLUMN_ACTION, out action);
                if (action != null || (match != null && match.removed))
                    continue;
                string ? filename = app_info.get_filename();
                string ? origin = null;
                if (filename != null)
                    origin = desktop_file_data_dir(filename, data_dirs) ?? Path.get_dirname(filename);
                rows += row_iter;
                names += app_info.get_name();
                origins += origin;
            }

            var shown = apps_needing_origin(names, origins);
            for (int i = 0; i < rows.length; ++i) {
                string ? label = null;
                string ? tooltip = null;
                DesktopAppInfo app_info;
                string ? old_markup;
                string ? old_tooltip;
                model.@get(rows[i], ITEM_VIEW_COLUMN_APPINFO, out app_info,
                           ITEM_VIEW_COLUMN_MARKUP, out old_markup, ITEM_VIEW_COLUMN_TOOLTIP, out old_tooltip);
                if (shown[i]) {
                    label = Filename.display_name(data_dir_label(origins[i], Environment.get_user_data_dir(), Environment.get_home_dir()));
                    tooltip = Markup.escape_text(Filename.display_name(app_info.get_filename()));
                }
                string markup = app_row_markup(names[i], label);
                if (markup != old_markup || tooltip != old_tooltip)
                    model.set(rows[i], ITEM_VIEW_COLUMN_MARKUP, markup, ITEM_VIEW_COLUMN_TOOLTIP, tooltip);
            }
        }

        private Gtk.TreeIter append_row(Gtk.TreeIter ? parent, string name, AppMatch match, DesktopAppInfo app_info, DesktopAction ? action, Gdk.Pixbuf ? icon_img) {
            // Text typed before the list arrived
            if (ranked_text != null)
                match.rank(ranked_words, fuzzy_matching);

            // The row arrives with its values: the filter looks at an app's action rows to
            // decide about the app, and must not meet one without its match
            Gtk.TreeIter row;
            model.insert_with_values(
                out row, parent, -1,
                ITEM_VIEW_COLUMN_ICON, icon_img,
                ITEM_VIEW_COLUMN_NAME, name,
                // update_origins() adds where an app comes from when another app has its name
                ITEM_VIEW_COLUMN_MARKUP, Markup.escape_text(name),
                ITEM_VIEW_COLUMN_MATCH, match,
                ITEM_VIEW_COLUMN_APPINFO, app_info,
                ITEM_VIEW_COLUMN_ACTION, action,
                ITEM_VIEW_COLUMN_FAVORITE, action == null ? favorite_weight(match.id) : (int) Pango.Weight.NORMAL
            );
            return row;
        }

        // Icons are looked up on the main thread (the theme cache makes that cheap) and decoded
        // on GTK's worker threads, a few at a time. Rows are queued in the order they are shown
        // so the visible rows get their icons first.
        private const int ICON_LOAD_PARALLELISM = 4;
        private TreeIter[] icon_queue = {};
        private int icon_queue_next = 0;
        private int icons_in_flight = 0;

        // Queue every app row: the ones visible through the filter first, then the rest, so
        // that rows hidden by text typed before the list arrived still get their icons
        private void start_icon_loading() {
            var queued = new bool[model.iter_n_children(null)];
            TreeIter filter_iter;
            for (bool next = filter.get_iter_first(out filter_iter); next; next = filter.iter_next(ref filter_iter)) {
                TreeIter child_iter;
                filter.convert_iter_to_child_iter(out child_iter, filter_iter);
                icon_queue += child_iter;
                queued[model.get_path(child_iter).get_indices()[0]] = true;
            }
            TreeIter model_iter;
            int row = 0;
            for (bool next = model.get_iter_first(out model_iter); next; next = model.iter_next(ref model_iter), ++row) {
                if (!queued[row])
                    icon_queue += model_iter;
            }
            for (int i = 0; i < ICON_LOAD_PARALLELISM; ++i)
                load_next_icon();
        }

        private void load_next_icon() {
            while (icon_queue_next < icon_queue.length) {
                var iter = icon_queue[icon_queue_next++];

                Value app_info_val;
                model.get_value(iter, ITEM_VIEW_COLUMN_APPINFO, out app_info_val);
                var icon = ((DesktopAppInfo) app_info_val.get_object()).get_icon();
                if (icon == null) continue;

                // Themed icons go by their plain name: lookup_by_gicon() also tries the "-symbolic"
                // variant (GLib adds it to the icon's name list), which the theme chain finds (grey,
                // in Adwaita) before the colour icon in gnome
                Gtk.IconInfo ? icon_info;
                if (icon is ThemedIcon)
                    icon_info = icon_theme.lookup_icon(icon.to_string(), icon_size, Gtk.IconLookupFlags.FORCE_SIZE);
                else
                    icon_info = icon_theme.lookup_by_gicon(icon, icon_size, Gtk.IconLookupFlags.FORCE_SIZE);
                if (icon_info == null) continue;

                icons_in_flight++;
                icon_info.load_icon_async.begin(null, (obj, res) => {
                    try {
                        var pixbuf = icon_info.load_icon_async.end(res);
                        // GtkTreeStore iterators persist across re-sorting and rows are never removed
                        model.set(iter, ITEM_VIEW_COLUMN_ICON, pixbuf);
                    } catch (Error e) {
                        debug("Icon not loaded: %s", e.message);
                    }
                    icons_in_flight--;
                    load_next_icon();
                });
                return;
            }
            if (icons_in_flight == 0)
                debug("Finished loading all icons (%.3f seconds since app start)", app_timer.elapsed());
        }

        /*
         * Launch a desktop app, or one of its actions, at most once: a double click activates the row twice
         *
         * An app that prefers the other GPU is started with the variables that select it.
         * A shifted launch (Shift+Enter, Shift+click) does the opposite on a machine with two
         * GPUs, and is a plain launch when that is not known to be the case.
         */
        public void execute_app(Gtk.TreeIter selection, bool shifted = false) {
            if (launching)
                return;
            launching = true;
            int64 pressed_at = get_monotonic_time();

            DesktopAppInfo app_info;
            DesktopAction ? action;
            filter.@get(selection, ITEM_VIEW_COLUMN_APPINFO, out app_info, ITEM_VIEW_COLUMN_ACTION, out action);

            if (action != null) {
                execute_action(app_info, action);
                return;
            }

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

        /**
         * Launch the highlighted app on the next free workspace, at most once. Nothing happens
         * when no row is highlighted.
         */
        private void launch_selected_on_new_workspace() {
            Gtk.TreeModel selected_model;
            Gtk.TreeIter selected;
            if (!item_view.get_selection().get_selected(out selected_model, out selected) || launching)
                return;
            launching = true;

            DesktopAppInfo app_info;
            DesktopAction ? action;
            filter.@get(selected, ITEM_VIEW_COLUMN_APPINFO, out app_info, ITEM_VIEW_COLUMN_ACTION, out action);
            launch_on_new_workspace.begin(app_info, action, get_monotonic_time());
        }

        /**
         * Switch to the next free workspace, which the switch creates, and then start the app,
         * or the action of it, there as Enter does. The workspace gets the name its wm.workspace.NN.name resource
         * gives it; under sway the resources are the ones trawl serves, elsewhere those of the
         * X resource database.
         */
        private async void launch_on_new_workspace(DesktopAppInfo app_info, DesktopAction ? action, int64 pressed_at) {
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
                string ? name = trawl_resources != null ? trawl_resources.get(resource) : read_x_resource(item_view.get_display(), resource);
                if (name == null || name == "")
                    name = number.to_string();

                // The window manager answers once it has switched, so the app opens there
                ipc.runCommand("workspace number " + quote_workspace_name(name, wm_name));
            } catch (GLib.Error e) {
                stderr.printf("Failed to switch to a new workspace: %s\n", e.message);
            }
            if (action != null)
                execute_action(app_info, action);
            else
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
                    AppLaunchContext ? context = null;
                    if (environment != null) {
                        context = new AppLaunchContext();
                        for (int i = 0; i + 1 < environment.length; i += 2)
                            if (is_environment_name(environment[i]))
                                context.setenv(environment[i], environment[i + 1]);
                    }
                    launched = app_info.launch(null, context);
                } else {
                    string[] ? envp = null;
                    if (environment != null)
                        envp = environ_with_variables(Environ.get(), environment);
                    Pid pid;
                    Process.spawn_async(get_desktop_working_directory(app_info),
                                        get_desktop_launch_argv(app_info, app_info.get_commandline() ?? "", terminal),
                                        envp, SpawnFlags.SEARCH_PATH, null, out pid);
                }

                if (launched)
                    add_to_launch_history(launch_history_key(app_info.get_id(), null));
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

                add_to_launch_history(launch_history_key(app_info.get_id(), null));
            } catch (GLib.Error e) {
                stderr.printf("Failed to activate %s: %s\n", app_info.get_name(), e.message);
            }
            session_controller.quit();
            application.release();
        }

        /*
         * Start an action of a desktop app
         *
         * The action's command runs in its own scope, as the app does. A DBusActivatable app is
         * asked over the session bus instead, and its command is not used.
         */
        private void execute_action(DesktopAppInfo app_info, DesktopAction action) {
            string ? bus_name = get_dbus_activation_name(app_info);
            if (bus_name != null) {
                activate_action.begin(app_info, action, bus_name);
                return;
            }

            string[] ? terminal = needs_terminal(app_info) ? get_terminal_argv() : null;
            if (needs_terminal(app_info) && terminal == null) {
                // GLib picks a terminal it knows, and runs the action outside a scope, as for the app
                app_info.launch_action(action.id, new AppLaunchContext());
                add_to_launch_history(launch_history_key(app_info.get_id(), action.id));
                session_controller.quit();
                return;
            }

            try {
                Process.spawn_async(get_desktop_working_directory(app_info),
                                    get_desktop_launch_argv(app_info, action.exec, terminal),
                                    null, SpawnFlags.SEARCH_PATH, null, null);
                add_to_launch_history(launch_history_key(app_info.get_id(), action.id));
            } catch (GLib.Error e) {
                stderr.printf("Failed to launch %s: %s\n", action.name, e.message);
            }
            session_controller.quit();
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

                add_to_launch_history(launch_history_key(app_info.get_id(), action.id));
            } catch (GLib.Error e) {
                stderr.printf("Failed to activate %s: %s\n", action.name, e.message);
            }
            session_controller.quit();
        }

        // Record a launch, for the sort order
        private void add_to_launch_history(string key) {
            launch_history = append_launch_history(launch_history, key, (int) HISTORY_MAX_LEN);
            settings.set_strv("app-launch-counts", launch_history);
        }
    }
}
