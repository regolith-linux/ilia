using Gtk;

namespace Ilia {

    /**
     * Finds the desktop entry a window belongs to, in this order:
     *  1. the entry whose desktop id is the window's app id or X11 instance, in any letter case
     *     ("org.gnome.Calculator" names org.gnome.Calculator.desktop);
     *  2. the entry whose StartupWMClass is the window's X11 class or instance, or its app id
     *     (Firefox's X11 windows are "Navigator"/"firefox", and firefox.desktop has
     *     StartupWMClass=firefox).
     * The installed entries are read once, by the first window that has no exact desktop id.
     */
    public class WindowAppMatcher {
        // Desktop ids in lower case, without ".desktop"; the first entry read keeps a name
        private HashTable<string, DesktopAppInfo> ? by_id = null;
        private HashTable<string, DesktopAppInfo> ? by_startup_wm_class = null;

        // The entry of a window, or null when neither its names nor its class name one
        public DesktopAppInfo ? find(string ? app_id, string ? wm_class, string ? instance) {
            string ?[] id_names = { app_id, instance };
            foreach (unowned string ? name in id_names) {
                if (name != null && name != "") {
                    DesktopAppInfo ? exact = new DesktopAppInfo(name + ".desktop");
                    if (exact != null)
                        return exact;
                }
            }

            read_entries();
            foreach (unowned string ? name in id_names) {
                if (name != null && name != "" && by_id.contains(name.down()))
                    return by_id.get(name.down());
            }
            string ?[] class_names = { wm_class, instance, app_id };
            foreach (unowned string ? name in class_names) {
                if (name != null && name != "" && by_startup_wm_class.contains(name))
                    return by_startup_wm_class.get(name);
            }
            return null;
        }

        private void read_entries() {
            if (by_id != null)
                return;
            by_id = new HashTable<string, DesktopAppInfo>(str_hash, str_equal);
            by_startup_wm_class = new HashTable<string, DesktopAppInfo>(str_hash, str_equal);
            // Entries with NoDisplay=true are included: their windows have an icon too
            foreach (var app_info in AppInfo.get_all()) {
                var desktop_app_info = app_info as DesktopAppInfo;
                if (desktop_app_info == null)
                    continue;
                string ? id = desktop_app_info.get_id();
                if (id != null && id.has_suffix(".desktop")) {
                    string key = id.substring(0, id.length - ".desktop".length).down();
                    if (!by_id.contains(key))
                        by_id.insert(key, desktop_app_info);
                }
                string ? startup_wm_class = desktop_app_info.get_startup_wm_class();
                if (startup_wm_class != null && startup_wm_class != "" && !by_startup_wm_class.contains(startup_wm_class))
                    by_startup_wm_class.insert(startup_wm_class, desktop_app_info);
            }
        }
    }

    public Gdk.Pixbuf ? load_icon_from_app_name(IconTheme icon_theme, string app_name, int size) {
        // Skip icon loading if size is 0 (user preference to disable icons)
        if (size == 0) return null;

        if (app_name != null) {
            string * *[] desktopApps = GLib.DesktopAppInfo.search(app_name);

            if (desktopApps.length > 0) {
                DesktopAppInfo app_info = new DesktopAppInfo(*desktopApps[0]);

                return load_icon_from_info(icon_theme, app_info, size);
            }
        }

        return load_icon_from_name(icon_theme, app_name, size);
    }

    public Gdk.Pixbuf ? load_icon_from_info(IconTheme icon_theme, DesktopAppInfo ? app_info, int size) {
        if (app_info == null) return null;

        // Skip icon loading if size is 0 (user preference to disable icons)
        if (size == 0) return null;

        try {
            var icon = app_info.get_icon();
            string icon_name = null;
            if (icon != null) {
                icon_name = icon.to_string();

                var icon_info = icon_theme.lookup_icon(icon_name, size, Gtk.IconLookupFlags.FORCE_SIZE);  // from icon theme
                if (icon_info != null)
                    return icon_info.load_icon();

                if (GLib.File.new_for_path(icon_name).query_exists()) {
                    try {
                        return new Gdk.Pixbuf.from_file_at_size(icon_name, size, size);
                    } catch (Error e) {
                        stderr.printf("Error loading icon: %s\n", e.message);
                    }
                }
            }
        } catch (GLib.Error err) {
            stderr.printf("Error: load_icon failed: %s\n", err.message);
        }

        return null;
    }

    public Gdk.Pixbuf ? load_icon_from_name(IconTheme icon_theme, string name, int size) {
        // Skip icon loading if size is 0 (user preference to disable icons)
        if (size == 0) return null;

        try {
            if (name != null && name.length > 0) {
                if (GLib.File.new_for_path(name).query_exists()) {
                    try {
                        return new Gdk.Pixbuf.from_file_at_size(name, size, size);
                    } catch (Error e) {
                        stderr.printf("Error loading icon: %s\n", e.message);
                    }
                }

                var icon_info = icon_theme.lookup_icon(name, size, Gtk.IconLookupFlags.FORCE_SIZE);  // from icon theme
                if (icon_info != null)
                    return icon_info.load_icon();
            }

            var icon_info = icon_theme.lookup_icon("emblem-generic", size, Gtk.IconLookupFlags.FORCE_SIZE);
            if (icon_info != null)
                return icon_info.load_icon();
        } catch (GLib.Error err) {
            stderr.printf("Error: load_icon failed: %s\n", err.message);
        }

        return null;
    }
}