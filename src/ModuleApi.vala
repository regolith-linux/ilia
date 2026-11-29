/**
 * Ilia module contracts
 */
namespace Ilia {
    /**
     * Represents actions and state that DialogPage types may access from the active session.
     */
    public interface SessionContoller : GLib.Object {

        // Exit the app
        public abstract void quit();
    }

    /**
     * A DialogPage represents a filtered, sorted view for the global search entry upon some domain.
     */
    interface DialogPage : GLib.Object {
        /**
         * Initialize the page. Create widgets, load model data, etc.
         */
        public async abstract void initialize(GLib.Settings settings, HashTable<string, string ?> arg_map, Gtk.Entry entry, SessionContoller sessionController, string wm_name, bool is_wayland) throws GLib.Error;

        /**
         * Return the root widget of the page
         */
        public abstract Gtk.Widget get_root();

        /**
         * Event is called on page when contents of Entry has changed
         */
        public abstract void on_entry_changed();

        /**
         * Called on page when the Entry widget is selected
         */
        public abstract void on_entry_activated();

        /**
         * Name of page
         */
        public abstract string get_name();

        /**
         * Name of icon to render with page title
         */
        public abstract string get_icon_name();

        /**
         * Provides some details for how the page is used
         */
        public abstract string get_help();

        /**
         * Provides all keybindings tha the page implements
         */
        public abstract HashTable<string, string> ? get_keybindings();

        /**
         * Pass key event to a page.  Page returns true if key was handled.
         */
        public abstract bool key_event(Gdk.EventKey event_key);

        /**
         * Offer a key event to the page before the window's own key bindings. A page that shows
         * content of its own over its list, such as a form, returns true for the keys it takes.
         */
        public virtual bool capture_key_event(Gdk.EventKey event_key) {
            return false;
        }

        /**
         * A small widget the window shows at the end of the tab row while the page is shown,
         * such as a button for an action of the page; null for none
         */
        public virtual Gtk.Widget ? get_action_widget() {
            return null;
        }

        /**
         * Page returns character that should cause the page to be selected if pressed
         */
        public abstract char get_keybinding();

        /**
         * Called after initialize completes. Used for final UI state setup post model load.
         */
        public abstract void show();
    }
}
