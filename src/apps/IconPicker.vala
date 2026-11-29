using Gtk;

namespace Ilia {
    /**
     * The add-application form's icon picker: a search field over a grid of icon previews
     *
     * It is a view of the form, shown in its place inside ilia's window. The keyboard focus
     * stays in the search field while typing; the arrow keys move the highlight in the grid
     * from there, and Enter picks the highlighted icon.
     */
    public class IconPicker : Gtk.Box {
        // Most icons shown for one search
        private const int MAX_RESULTS = 120;
        private const int PREVIEW_SIZE = 48;
        // Time after the last key before the grid is filled again
        private const int SEARCH_DELAY_MS = 120;

        private Gtk.Entry search_entry;
        private Gtk.FlowBox grid;
        private Gtk.ScrolledWindow scrolled;
        private Gtk.Label status_label;
        private Gtk.Button back_button;
        private Gtk.Button use_button;
        private IconSearch ? search = null;
        private uint search_timeout = 0;

        // One icon of the grid
        private class Tile : Gtk.FlowBoxChild {
            public IconMatch match;

            public Tile(IconMatch match, Gtk.IconTheme theme) {
                this.match = match;
                var box = new Gtk.Box(Gtk.Orientation.VERTICAL, 2);
                var image = new Gtk.Image();
                image.pixel_size = PREVIEW_SIZE;
                set_icon_image(image, match.icon, PREVIEW_SIZE, theme);
                // An app's icon goes by the app's name; the icon name is in the tooltip and below the grid
                var label = new Gtk.Label(match.app_name ?? match.icon);
                label.ellipsize = match.app_name != null ? Pango.EllipsizeMode.END : Pango.EllipsizeMode.MIDDLE;
                label.max_width_chars = 10;
                label.width_chars = 10;
                label.get_style_context().add_class("add_app_icon_name");
                box.pack_start(image, false, false, 0);
                box.pack_start(label, false, false, 0);
                add(box);
                tooltip_text = describe(match);
                get_accessible().set_name(describe(match));
            }
        }

        // An icon picked: its name, or an image file path
        public signal void picked(string icon);

        // Back to the form without a new icon
        public signal void cancelled();

        public IconPicker() {
            Object(orientation: Gtk.Orientation.VERTICAL, spacing: 6);
            get_style_context().add_class("add_app_icon_picker");

            var title = new Gtk.Label("Choose an icon");
            title.xalign = 0;
            title.get_style_context().add_class("add_app_title");
            pack_start(title, false, false, 0);

            search_entry = new Gtk.Entry();
            search_entry.placeholder_text = "Icon name, or what the app is for: notes, music…";
            search_entry.primary_icon_name = "edit-find-symbolic";
            search_entry.get_accessible().set_name("Search icons");
            search_entry.changed.connect(queue_search);
            AddAppForm.no_context_menu(search_entry);
            pack_start(search_entry, false, false, 0);

            grid = new Gtk.FlowBox();
            grid.selection_mode = Gtk.SelectionMode.SINGLE;
            grid.homogeneous = true;
            grid.min_children_per_line = 3;
            grid.max_children_per_line = 12;
            grid.row_spacing = 2;
            grid.column_spacing = 2;
            grid.valign = Gtk.Align.START;
            grid.activate_on_single_click = true;
            grid.get_accessible().set_name("Icons");
            grid.child_activated.connect((child) => picked(((Tile) child).match.icon));
            grid.selected_children_changed.connect(on_selection_changed);

            scrolled = new Gtk.ScrolledWindow(null, null);
            scrolled.hscrollbar_policy = Gtk.PolicyType.NEVER;
            scrolled.shadow_type = Gtk.ShadowType.IN;
            scrolled.expand = true;
            scrolled.add(grid);
            pack_start(scrolled, true, true, 0);

            status_label = new Gtk.Label(null);
            status_label.xalign = 0;
            status_label.ellipsize = Pango.EllipsizeMode.END;
            status_label.get_style_context().add_class("dim-label");

            back_button = new Gtk.Button.with_label("Back");
            back_button.clicked.connect(() => cancelled());
            use_button = new Gtk.Button.with_label("Use Icon");
            use_button.get_style_context().add_class("suggested-action");
            use_button.clicked.connect(pick_selected);

            var button_row = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
            button_row.pack_start(status_label, true, true, 0);
            button_row.pack_end(use_button, false, false, 0);
            button_row.pack_end(back_button, false, false, 0);
            pack_end(button_row, false, false, 0);
        }

        /**
         * Show the icons for query, with the search field focused
         */
        public void start(IconSearch search, string query) {
            this.search = search;
            search_entry.text = query;
            run_search();
            search_entry.grab_focus_without_selecting();
            search_entry.set_position(-1);
        }

        /**
         * Handle a key while the picker is shown, before the focused control
         *
         * @return true if the key was used: the arrows and Enter in the search field
         */
        public bool handle_key(Gdk.EventKey key, Gtk.Widget ? focus) {
            if (focus != search_entry)
                return false;
            switch (key.keyval) {
                case Gdk.Key.Return:
                case Gdk.Key.KP_Enter:
                case Gdk.Key.ISO_Enter:
                    pick_selected();
                    return true;
                case Gdk.Key.Down:
                case Gdk.Key.KP_Down:
                    move_highlight(columns());
                    return true;
                case Gdk.Key.Up:
                case Gdk.Key.KP_Up:
                    move_highlight(-columns());
                    return true;
                case Gdk.Key.Page_Down:
                case Gdk.Key.KP_Page_Down:
                    move_highlight(columns() * 3);
                    return true;
                case Gdk.Key.Page_Up:
                case Gdk.Key.KP_Page_Up:
                    move_highlight(-columns() * 3);
                    return true;
                default:
                    return false;
            }
        }

        private void queue_search() {
            if (search_timeout != 0)
                Source.remove(search_timeout);
            search_timeout = Timeout.add(SEARCH_DELAY_MS, () => {
                search_timeout = 0;
                run_search();
                return false;
            });
        }

        private void run_search() {
            if (search_timeout != 0) {
                Source.remove(search_timeout);
                search_timeout = 0;
            }
            foreach (var child in grid.get_children())
                child.destroy();
            if (search == null)
                return;

            var query = search_entry.text.strip();
            IconMatch[] matches = {};
            // An image file given by its path
            if (Path.is_absolute(query) && FileUtils.test(query, FileTest.IS_REGULAR))
                matches += new IconMatch(query, null);
            foreach (var match in search.search(query, MAX_RESULTS))
                matches += match;

            var theme = Gtk.IconTheme.get_default();
            foreach (var match in matches)
                grid.add(new Tile(match, theme));
            grid.show_all();

            if (matches.length == 0)
                status_label.label = "No icon matches. Try another word.";
            var first = grid.get_child_at_index(0);
            if (first != null)
                grid.select_child(first);
            else
                on_selection_changed();
            scrolled.vadjustment.value = 0;
        }

        private void on_selection_changed() {
            var tile = selected_tile();
            use_button.sensitive = tile != null;
            if (tile != null)
                status_label.label = describe(tile.match);
            else if (grid.get_child_at_index(0) == null)
                status_label.label = "No icon matches. Try another word.";
        }

        private Tile ? selected_tile() {
            var selected = grid.get_selected_children();
            return selected.length() > 0 ? (Tile) selected.data : null;
        }

        private void pick_selected() {
            var tile = selected_tile();
            if (tile != null)
                picked(tile.match.icon);
        }

        // The number of icons in a row of the grid
        private int columns() {
            var first = grid.get_child_at_index(0);
            if (first == null)
                return 1;
            Gtk.Allocation first_allocation;
            first.get_allocation(out first_allocation);
            int count = 1;
            for (var child = grid.get_child_at_index(count); child != null; child = grid.get_child_at_index(++count)) {
                Gtk.Allocation allocation;
                child.get_allocation(out allocation);
                if (allocation.y != first_allocation.y)
                    break;
            }
            return count;
        }

        // Move the highlight by step icons, staying in the grid
        private void move_highlight(int step) {
            var tile = selected_tile();
            int index = tile != null ? tile.get_index() + step : 0;
            int last = (int) grid.get_children().length() - 1;
            if (last < 0)
                return;
            index = index.clamp(0, last);
            var child = grid.get_child_at_index(index);
            grid.select_child(child);
            scroll_to(child);
        }

        private void scroll_to(Gtk.Widget child) {
            Gtk.Allocation allocation;
            child.get_allocation(out allocation);
            var adjustment = scrolled.vadjustment;
            if (allocation.y < adjustment.value)
                adjustment.value = allocation.y;
            else if (allocation.y + allocation.height > adjustment.value + adjustment.page_size)
                adjustment.value = allocation.y + allocation.height - adjustment.page_size;
        }

        private static string describe(IconMatch match) {
            if (match.app_name != null)
                return "%s, used by %s".printf(match.icon, match.app_name);
            return match.icon;
        }

        /**
         * Show an icon in image: a theme icon by name, an image file by path, or the generic
         * application icon when there is no such icon
         *
         * @return whether the icon itself was found
         */
        public static bool set_icon_image(Gtk.Image image, string icon, int size, Gtk.IconTheme theme) {
            if (Path.is_absolute(icon)) {
                try {
                    image.pixbuf = new Gdk.Pixbuf.from_file_at_size(icon, size, size);
                    return true;
                } catch (GLib.Error e) {
                    image.set_from_icon_name(FALLBACK_ICON, Gtk.IconSize.DIALOG);
                    image.pixel_size = size;
                    return false;
                }
            }
            bool found = icon.length > 0 && theme.has_icon(icon);
            image.set_from_icon_name(found ? icon : FALLBACK_ICON, Gtk.IconSize.DIALOG);
            image.pixel_size = size;
            return found;
        }

        // Shown for an app without an icon of its own, as the launchers do
        public const string FALLBACK_ICON = "application-x-executable";
    }
}
