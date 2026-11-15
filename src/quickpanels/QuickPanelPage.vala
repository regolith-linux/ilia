using Gtk;

namespace Ilia {
    /**
     * One row of a quick panel: an icon, a name and a line of labelled values ("Signal 72 %",
     * "WPA2", "Connected"), and the key that identifies what the row stands for (a network
     * name, a device address, a profile name), which the highlight follows while the list
     * changes. An active row (the connected network or device, the active profile) is marked.
     *
     * A status row only reports that something is unavailable: typing never hides it.
     */
    public class PanelRow : GLib.Object {
        public string key { get; private set; }
        public string name { get; private set; }
        public string icon_name { get; private set; }
        public string[] details { get; private set; }
        // A small icon after the text for one of the details: a lock, a battery level
        public string badge_icon { get; private set; }
        public bool active { get; private set; }
        public bool status { get; private set; }

        public PanelRow (string key, string name, string icon_name, string[] details, string badge_icon = "", bool active = false, bool status = false) {
            this.key = key;
            this.name = name;
            this.icon_name = icon_name;
            this.details = details;
            this.badge_icon = badge_icon;
            this.active = active;
            this.status = status;
        }

        public PanelRow.status_row (string name, string icon_name, string hint = "") {
            string[] details = {};
            if (hint != "")
                details += hint;
            this("status:" + name, name, icon_name, details, "", false, true);
        }
    }

    /**
     * Where the last action of a panel stands, for each row: nothing, waiting for the
     * service (busy, with what it is doing: "Connecting…"), or failed (with the reason).
     *
     * One action runs at a time. Starting one clears the failure an earlier one left, so
     * a failure stays on its row until the next action. A success leaves nothing behind:
     * the row then shows what the service reports (Connected, the profile marked active).
     */
    public class PanelActions : GLib.Object {
        public enum State {
            IDLE,
            BUSY,
            FAILED
        }

        // The row of the action that is running or that failed last; null when there is none
        private string ? row_key = null;
        private State row_state = State.IDLE;
        private string row_message = "";

        public bool running {
            get {
                return row_state == State.BUSY;
            }
        }

        /**
         * Start an action on the row identified by key, saying what it does. False, and
         * nothing changes, while another action is running.
         */
        public bool start(string key, string message) {
            if (running)
                return false;
            row_key = key;
            row_state = State.BUSY;
            row_message = message;
            return true;
        }

        // A later step of the running action: "Pairing…", then "Connecting…"
        public void progress(string message) {
            if (running)
                row_message = message;
        }

        // The running action succeeded
        public void succeed() {
            row_key = null;
            row_state = State.IDLE;
            row_message = "";
        }

        // The running action failed, or an action could not start on key, for reason
        public void fail(string key, string reason) {
            row_key = key;
            row_state = State.FAILED;
            row_message = reason;
        }

        // Forget the running action without an outcome (it goes on elsewhere, as in a password prompt)
        public void clear() {
            succeed();
        }

        public State state_of(string key) {
            return key == row_key ? row_state : State.IDLE;
        }

        public string message_of(string key) {
            return key == row_key ? row_message : "";
        }
    }

    /**
     * True when a row named name remains for the filter text query: its name holds every
     * word of the text, ignoring case and accents as on the other pages (see
     * matches_all_words()). An empty text keeps every row.
     */
    public static bool panel_name_matches(string name, string query) {
        return matches_all_words(query, { name });
    }

    /**
     * The text of a row: its name, and under it, smaller and dimmer, its details joined by
     * " · ". While an action runs on the row the second line says what it does; after a
     * failure it gives the reason, ahead of the details.
     */
    public static string panel_row_markup(string name, string[] details, PanelActions.State state = PanelActions.State.IDLE, string message = "") {
        string line;
        switch (state) {
            case PanelActions.State.BUSY:
                line = message;
                break;
            case PanelActions.State.FAILED:
                string[] parts = { message };
                foreach (var detail in details)
                    parts += detail;
                line = string.joinv(" · ", parts);
                break;
            default:
                line = string.joinv(" · ", details);
                break;
        }
        var markup = new StringBuilder(Markup.escape_text(name));
        if (line != "")
            markup.append_printf("\n<span size=\"small\" alpha=\"70%%\">%s</span>", Markup.escape_text(line));
        return markup.str;
    }

    /**
     * The text of a failed call, short enough for a row: "Not allowed" for a refusal,
     * "No reply" when the service did not answer in time, "Service not running" when it
     * is gone, else the message the service sent with its error.
     */
    public static string panel_error_message(GLib.Error err) {
        if (err is IOError.TIMED_OUT || err is DBusError.NO_REPLY || err is DBusError.TIMEOUT || err is DBusError.TIMED_OUT)
            return "No reply";
        if (err is DBusError.SERVICE_UNKNOWN || err is DBusError.NAME_HAS_NO_OWNER || err is IOError.NOT_CONNECTED)
            return "Service not running";
        if (err is DBusError.ACCESS_DENIED || err is DBusError.AUTH_FAILED)
            return "Not allowed";
        string ? remote = DBusError.get_remote_error(err);
        if (remote != null && (remote.has_suffix(".PermissionDenied") || remote.has_suffix(".NotAuthorized") || remote.has_suffix(".AccessDenied")))
            return "Not allowed";
        var copy = err.copy();
        DBusError.strip_remote_error(copy);
        return copy.message;
    }

    /**
     * The common part of the Wi-Fi, Bluetooth and power panels: a list of rows, each with an
     * icon, a name and labelled values, that the filter text narrows by name, filled from a
     * service on the system bus and read again whenever that service announces a change.
     * A line above the list says what Enter does.
     *
     * Enter runs the page's action on the highlighted row, and the row shows how it goes:
     * a busy mark and what is being done ("Connecting…"), then either what the service now
     * reports (the active row marked) or a warning icon and the reason it failed. The
     * window stays open until it is closed; the outcome is also written on standard error
     * when an action fails, as "ilia: <row name>: <reason>".
     *
     * Nothing waits for a service: the window takes keys while the rows are read.
     */
    abstract class QuickPanelPage : DialogPage, GLib.Object {
        protected const string PROPERTIES_IFACE = "org.freedesktop.DBus.Properties";
        protected const string OBJECT_MANAGER_IFACE = "org.freedesktop.DBus.ObjectManager";
        // How long an action waits for the service's reply
        protected const int ACTION_TIMEOUT_MS = 5000;
        // Reading the state waits as long as the service takes; the list stays empty meanwhile
        protected const int READ_TIMEOUT_MS = int.MAX;
        // A change is announced in several signals (an object, then its properties): read once they are in
        private const uint REFRESH_DELAY_MS = 40;
        protected const string MARK_ACTIVE_ICON = "object-select-symbolic";
        protected const string MARK_FAILED_ICON = "dialog-warning-symbolic";
        // GTK 3's spinner draws process-working-symbolic, which current Adwaita no longer has
        protected const string MARK_BUSY_ICON = "content-loading-symbolic";

        private const int ITEM_VIEW_COLUMN_KEY = 0;
        private const int ITEM_VIEW_COLUMN_NAME = 1;
        private const int ITEM_VIEW_COLUMN_ICON = 2;
        private const int ITEM_VIEW_COLUMN_MARKUP = 3;
        private const int ITEM_VIEW_COLUMN_BADGE = 4;
        private const int ITEM_VIEW_COLUMN_ACTIVE = 5;
        private const int ITEM_VIEW_COLUMN_MARK = 6;
        private const int ITEM_VIEW_COLUMN_STATUS = 7;

        // The system bus; null until connected, or when it cannot be reached
        protected DBusConnection ? bus = null;
        protected SessionContoller session_controller;
        protected Gtk.Entry entry;
        protected PanelActions actions = new PanelActions();

        private Gtk.ListStore model;
        private Gtk.TreeModelFilter filter;
        private Gtk.TreeView item_view;
        private Gtk.Stack stack;
        private Gtk.Box root_widget;

        // The rows shown, by key, to draw them again when an action changes state
        private HashTable<string, PanelRow> rows_by_key = new HashTable<string, PanelRow>(str_hash, str_equal);

        // The highlighted row as Ctrl+n and Ctrl+p move it
        private Gtk.TreePath nav_path = new Gtk.TreePath.first();
        private uint refresh_source = 0;
        private bool refreshing = false;
        private bool refresh_again = false;
        protected bool left { get; private set; default = false; }

        /**
         * Connect to the service, follow its signals and read the rows the first time.
         * Called once the system bus is connected, or failed to connect (bus is null then).
         */
        protected abstract async void start();

        /**
         * Read the rows from the service; null when they could not be read, which leaves
         * the list as it is.
         */
        protected abstract async GenericArray<PanelRow> ? read_rows();

        /**
         * Act on the row identified by key, which is highlighted: Enter was pressed. The page
         * reports how it goes through actions, and calls actions_changed().
         */
        protected abstract async void activate(string key);

        /**
         * What Enter does on this page, in one line above the list.
         */
        protected abstract string get_hint();

        /**
         * The text the filter entry shows while it is empty.
         */
        protected virtual string get_filter_placeholder() {
            return "";
        }

        /**
         * Whether the active row is marked with a radio button (a choice of one among a few,
         * as power profiles) rather than a check mark.
         */
        protected virtual bool marks_with_radio() {
            return false;
        }

        /**
         * Create the views the page shows in place of the list (see add_view())
         */
        protected virtual void create_views() {
        }

        /**
         * The launcher is about to leave: undo what the page started.
         */
        protected virtual void leaving() {
        }

        public abstract string get_name();

        public abstract string get_icon_name();

        public abstract string get_help();

        public abstract char get_keybinding();

        public abstract HashTable<string, string> ? get_keybindings();

        public async void initialize(GLib.Settings settings, HashTable<string, string ?> arg_map, Gtk.Entry entry, SessionContoller sessionController, string wm_name, bool is_wayland) throws GLib.Error {
            this.entry = entry;
            this.session_controller = sessionController;
            if (has_filter())
                entry.placeholder_text = get_filter_placeholder();

            model = new Gtk.ListStore(8, typeof (string), typeof (string), typeof (string), typeof (string), typeof (string),
                                      typeof (bool), typeof (string), typeof (bool));
            filter = new Gtk.TreeModelFilter(model, null);
            filter.set_visible_func(filter_func);

            create_item_view();

            var scrolled = new Gtk.ScrolledWindow(null, null);
            scrolled.add(item_view);
            scrolled.expand = true;

            var hint = new Gtk.Label(get_hint());
            hint.get_style_context().add_class("dim-label");
            hint.get_style_context().add_class("quick_panel_hint");
            hint.halign = Gtk.Align.START;
            hint.xalign = 0;
            hint.ellipsize = Pango.EllipsizeMode.END;
            hint.margin_start = 6;
            hint.margin_top = 4;
            hint.margin_bottom = 4;

            stack = new Gtk.Stack();
            stack.transition_type = Gtk.StackTransitionType.NONE;
            // The list is the view shown first: a stack shows the first child that is visible
            scrolled.show_all();
            stack.add_named(scrolled, "list");
            create_views();
            stack.visible_child_name = "list";

            root_widget = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
            root_widget.pack_start(hint, false, false, 0);
            root_widget.pack_start(stack, true, true, 0);
            // After Escape, or when the window is closed
            root_widget.destroy.connect(leave);

            Bus.get.begin(BusType.SYSTEM, null, (obj, res) => {
                try {
                    bus = Bus.get.end(res);
                } catch (GLib.Error err) {
                    bus = null;
                }
                start.begin();
            });
        }

        public Gtk.Widget get_root() {
            return root_widget;
        }

        public virtual bool has_filter() {
            return true;
        }

        public virtual bool cancel() {
            return false;
        }

        public virtual bool take_key(Gdk.EventKey event_key) {
            return false;
        }

        private void create_item_view() {
            item_view = new Gtk.TreeView.with_model(filter);
            item_view.headers_visible = false;
            item_view.enable_search = false;
            item_view.get_selection().set_mode(SelectionMode.SINGLE);
            item_view.get_style_context().add_class("item_view");

            var icon = new CellRendererPixbuf();
            icon.stock_size = Gtk.IconSize.LARGE_TOOLBAR;
            icon.xpad = 6;
            icon.ypad = 4;
            item_view.insert_column_with_attributes(-1, "Icon", icon, "icon-name", ITEM_VIEW_COLUMN_ICON);

            var text = new CellRendererText();
            text.ellipsize = Pango.EllipsizeMode.END;
            var text_column = new Gtk.TreeViewColumn.with_attributes("Name", text, "markup", ITEM_VIEW_COLUMN_MARKUP);
            text_column.expand = true;
            item_view.append_column(text_column);

            var badge = new CellRendererPixbuf();
            badge.stock_size = Gtk.IconSize.SMALL_TOOLBAR;
            badge.xpad = 4;
            item_view.insert_column_with_attributes(-1, "Badge", badge, "icon-name", ITEM_VIEW_COLUMN_BADGE);

            // The state of the row: the radio button of a choice, then a busy mark, a check mark or a warning
            var state_column = new Gtk.TreeViewColumn();
            state_column.title = "State";
            if (marks_with_radio()) {
                var radio = new CellRendererToggle();
                radio.radio = true;
                radio.activatable = false;
                radio.xpad = 6;
                state_column.pack_start(radio, false);
                state_column.set_attributes(radio, "active", ITEM_VIEW_COLUMN_ACTIVE);
                state_column.set_cell_data_func(radio, (column, cell, m, iter) => {
                    bool status;
                    m.@get(iter, ITEM_VIEW_COLUMN_STATUS, out status);
                    cell.visible = !status;
                });
            }
            var mark = new CellRendererPixbuf();
            mark.stock_size = Gtk.IconSize.SMALL_TOOLBAR;
            mark.xpad = 6;
            state_column.pack_start(mark, false);
            state_column.set_attributes(mark, "icon-name", ITEM_VIEW_COLUMN_MARK);
            // Clear of the overlay scrollbar, which takes clicks near the right edge
            state_column.min_width = 40;
            item_view.append_column(state_column);

            item_view.set_activate_on_single_click(true);
            item_view.row_activated.connect((row_path, column) => {
                Gtk.TreeIter iter;
                if (filter.get_iter(out iter, row_path)) {
                    item_view.set_cursor(row_path, null, false);
                    activate_highlighted();
                }
            });
        }

        // Status rows always remain
        private bool filter_func(Gtk.TreeModel m, Gtk.TreeIter iter) {
            string name;
            bool status;
            m.@get(iter, ITEM_VIEW_COLUMN_NAME, out name, ITEM_VIEW_COLUMN_STATUS, out status);

            if (status || !has_filter())
                return true;
            return panel_name_matches(name ?? "", entry.get_text());
        }

        public void on_entry_changed() {
            if (!has_filter() || stack.visible_child_name != "list")
                return;
            filter.refilter();
            highlight(null);
        }

        public void on_entry_activated() {
            // Enter is taken in key_event()
        }

        public virtual void show() {
            if (stack.visible_child_name == "list")
                item_view.grab_focus();
        }

        public virtual bool key_event(Gdk.EventKey event_key) {
            // Ctrl+n/j and Ctrl+p/k move the highlight, as on the other pages
            if (showing_list() && handle_emacs_vim_nav(item_view, nav_path, event_key))
                return true;
            if (is_enter_key(event_key.keyval)) {
                activate_highlighted();
                return true;
            }
            // Without a filter, typing does nothing
            if (!has_filter()) {
                unichar typed = Gdk.keyval_to_unicode(event_key.keyval);
                return typed != 0 && !typed.iscntrl();
            }
            return false;
        }

        /**
         * Add a view the page shows in place of the list, as a password prompt
         */
        protected void add_view(Gtk.Widget view, string name) {
            stack.add_named(view, name);
        }

        /**
         * Show the view named name in place of the list ("list" for the list). The filter
         * entry keeps its text, and takes none while another view is shown.
         */
        protected void show_view(string name) {
            stack.visible_child_name = name;
            entry.sensitive = name == "list";
            if (name == "list")
                item_view.grab_focus();
        }

        protected bool showing_list() {
            return stack.visible_child_name == "list";
        }

        // The key of the highlighted row, or null when no row is highlighted
        protected string ? highlighted_key() {
            Gtk.TreeModel m;
            Gtk.TreeIter iter;
            if (!item_view.get_selection().get_selected(out m, out iter))
                return null;
            string key;
            m.@get(iter, ITEM_VIEW_COLUMN_KEY, out key);
            return key;
        }

        // Highlight the row identified by key, or the first row when there is no such row
        protected void highlight(string ? key) {
            Gtk.TreeIter iter;
            if (!filter.get_iter_first(out iter))
                return;

            Gtk.TreePath target = new Gtk.TreePath.first();
            if (key != null) {
                do {
                    string row_key;
                    filter.@get(iter, ITEM_VIEW_COLUMN_KEY, out row_key);
                    if (row_key == key) {
                        target = filter.get_path(iter);
                        break;
                    }
                } while (filter.iter_next(ref iter));
            }
            item_view.set_cursor(target, null, false);
        }

        /**
         * Show these rows in place of the current ones; the highlight stays on the row it
         * was on while that row is listed.
         */
        protected void set_rows(GenericArray<PanelRow> rows) {
            string ? highlighted = highlighted_key();

            rows_by_key = new HashTable<string, PanelRow>(str_hash, str_equal);
            foreach (var row in rows.data)
                rows_by_key.insert(row.key, row);

            // Change only the cells that differ: rows that stay the same are left alone, for
            // the accessibility tools reading them meanwhile as much as for the highlight
            Gtk.TreeIter iter;
            bool more = model.get_iter_first(out iter);
            foreach (var row in rows.data) {
                if (!more)
                    model.append(out iter);
                update_row(iter, row);
                if (more)
                    more = model.iter_next(ref iter);
            }
            while (more)
                more = model.remove(ref iter);

            if (highlighted == null || highlighted_key() != highlighted)
                highlight(highlighted);
        }

        // The cells of the row at iter for row, given the state of the last action
        private void update_row(Gtk.TreeIter iter, PanelRow row) {
            var state = actions.state_of(row.key);
            string markup = panel_row_markup(row.name, row.details, state, actions.message_of(row.key));
            string mark = "";
            if (state == PanelActions.State.BUSY)
                mark = MARK_BUSY_ICON;
            else if (state == PanelActions.State.FAILED)
                mark = MARK_FAILED_ICON;
            else if (row.active && !marks_with_radio())
                mark = MARK_ACTIVE_ICON;

            string old_key, old_name, old_icon, old_markup, old_badge, old_mark;
            bool old_active, old_status;
            model.@get(iter,
                       ITEM_VIEW_COLUMN_KEY, out old_key,
                       ITEM_VIEW_COLUMN_NAME, out old_name,
                       ITEM_VIEW_COLUMN_ICON, out old_icon,
                       ITEM_VIEW_COLUMN_MARKUP, out old_markup,
                       ITEM_VIEW_COLUMN_BADGE, out old_badge,
                       ITEM_VIEW_COLUMN_ACTIVE, out old_active,
                       ITEM_VIEW_COLUMN_MARK, out old_mark,
                       ITEM_VIEW_COLUMN_STATUS, out old_status);
            if (old_key != row.key)
                model.set(iter, ITEM_VIEW_COLUMN_KEY, row.key);
            if (old_status != row.status)
                model.set(iter, ITEM_VIEW_COLUMN_STATUS, row.status);
            if (old_name != row.name)
                model.set(iter, ITEM_VIEW_COLUMN_NAME, row.name);
            if (old_icon != row.icon_name)
                model.set(iter, ITEM_VIEW_COLUMN_ICON, row.icon_name);
            if (old_markup != markup)
                model.set(iter, ITEM_VIEW_COLUMN_MARKUP, markup);
            if (old_badge != row.badge_icon)
                model.set(iter, ITEM_VIEW_COLUMN_BADGE, row.badge_icon);
            if (old_active != row.active)
                model.set(iter, ITEM_VIEW_COLUMN_ACTIVE, row.active);
            if (old_mark != mark)
                model.set(iter, ITEM_VIEW_COLUMN_MARK, mark);
        }

        /**
         * Draw the rows again after the state of an action changed
         */
        protected void actions_changed() {
            if (left)
                return;
            Gtk.TreeIter iter;
            bool more = model.get_iter_first(out iter);
            while (more) {
                string key;
                model.@get(iter, ITEM_VIEW_COLUMN_KEY, out key);
                var row = rows_by_key.lookup(key);
                if (row != null)
                    update_row(iter, row);
                more = model.iter_next(ref iter);
            }
        }

        // Show a single status row
        protected void set_status(string name, string icon_name, string hint = "") {
            var rows = new GenericArray<PanelRow>();
            rows.add(new PanelRow.status_row(name, icon_name, hint));
            set_rows(rows);
        }

        // Read the rows again soon: the service announced a change
        protected void request_refresh() {
            if (refresh_source != 0 || left)
                return;
            refresh_source = Timeout.add(REFRESH_DELAY_MS, () => {
                refresh_source = 0;
                refresh.begin();
                return Source.REMOVE;
            });
        }

        // Read the rows now; one reading at a time, so that an older one never replaces a newer one
        protected async void refresh() {
            if (refreshing) {
                refresh_again = true;
                return;
            }
            refreshing = true;
            do {
                refresh_again = false;
                var rows = yield read_rows();
                if (rows != null && !left)
                    set_rows(rows);
            } while (refresh_again && !left);
            refreshing = false;
        }

        // Read the rows again whenever the service sends a signal
        protected void follow_service(string bus_name) {
            bus.signal_subscribe(bus_name, null, null, null, null, DBusSignalFlags.NONE,
                                 (connection, sender, path, iface, signal_name, parameters) => request_refresh());
        }

        // Enter on a row: nothing while an action is running
        private void activate_highlighted() {
            if (actions.running || !showing_list())
                return;
            string ? key = highlighted_key();
            if (key == null)
                return;
            activate.begin(key, (obj, res) => {
                activate.end(res);
            });
        }

        /**
         * Start an action on the row identified by key, which shows message ("Connecting…")
         * and a busy mark until the action ends. False while another action is running.
         */
        protected bool begin_action(string key, string message) {
            if (!actions.start(key, message))
                return false;
            actions_changed();
            return true;
        }

        // The running action moved on to its next step
        protected void action_progress(string message) {
            actions.progress(message);
            actions_changed();
        }

        // The running action succeeded: the row shows what the service reports
        protected void action_succeeded() {
            actions.succeed();
            actions_changed();
        }

        /**
         * The action on the row identified by key failed, or could not start, for reason:
         * the row says so until the next action, and so does standard error.
         */
        protected void action_failed(string key, string reason) {
            actions.fail(key, reason);
            var row = rows_by_key.lookup(key);
            stderr.printf("ilia: %s: %s\n", row != null ? row.name : key, reason);
            actions_changed();
        }

        private void leave() {
            if (left)
                return;
            left = true;
            if (refresh_source != 0) {
                Source.remove(refresh_source);
                refresh_source = 0;
            }
            leaving();
        }

        /**
         * Call a method of a service on the system bus. Reading calls wait as long as the
         * service takes; actions pass ACTION_TIMEOUT_MS or longer.
         */
        protected async Variant call(string bus_name, string path, string iface, string method, Variant ? parameters,
                                     string ? reply_type, int timeout = READ_TIMEOUT_MS) throws GLib.Error {
            if (bus == null)
                throw new IOError.NOT_CONNECTED("The system bus is not connected");
            return yield bus.call(bus_name, path, iface, method, parameters,
                                  reply_type != null ? new VariantType(reply_type) : null,
                                  DBusCallFlags.NO_AUTO_START, timeout, null);
        }

        // Whether bus_name has an owner on the system bus
        protected async bool has_owner(string bus_name) {
            try {
                var reply = yield call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                       "NameHasOwner", new Variant("(s)", bus_name), "(b)");
                return reply.get_child_value(0).get_boolean();
            } catch (GLib.Error err) {
                return false;
            }
        }

        // All the properties of an interface, as a{sv}
        protected async Variant get_all(string bus_name, string path, string iface) throws GLib.Error {
            var reply = yield call(bus_name, path, PROPERTIES_IFACE, "GetAll", new Variant("(s)", iface), "(a{sv})");
            return reply.get_child_value(0);
        }

        // One property of an interface
        protected async Variant read_property(string bus_name, string path, string iface, string name) throws GLib.Error {
            var reply = yield call(bus_name, path, PROPERTIES_IFACE, "Get", new Variant("(ss)", iface, name), "(v)");
            return reply.get_child_value(0).get_variant();
        }

        // Set a property as an action: an error or no reply within five seconds throws
        protected async void write_property(string bus_name, string path, string iface, string name, Variant value) throws GLib.Error {
            yield call(bus_name, path, PROPERTIES_IFACE, "Set", new Variant("(ssv)", iface, name, value), null, ACTION_TIMEOUT_MS);
        }
    }
}
