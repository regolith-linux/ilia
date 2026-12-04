namespace Ilia {
    /**
     * Takes the keyboard and the pointer for ilia's window on X11, before the window is shown.
     *
     * Another program can hold either of them for a moment: a menu, a drag in progress, or the
     * desktop still settling after login. take() then keeps trying, with nothing of ilia on
     * screen, until both are free or the time is up.
     *
     * X only grabs on a viewable window, and Gdk.Seat.grab() does not take the root window. So
     * both devices are first grabbed on a 1x1 popup placed off the screen: it is mapped at once,
     * the window manager leaves it alone, and it is never seen. Once the window manager has
     * mapped ilia's window, move_to() moves the grab onto it. A client that grabs again replaces
     * its own grab, so the devices are not let go in between.
     */
    public class InputGrab : Object {
        // How often take() tries again while another program holds the keyboard or the pointer
        public const uint RETRY_INTERVAL_MS = 50;
        // How long the window manager gets to map ilia's window, and how often move_to() checks
        const int64 MAP_LIMIT = TimeSpan.SECOND;
        const uint MAP_RETRY_INTERVAL_MS = 5;

        private delegate bool Attempt();

        public Gdk.Seat seat { get; private set; }

        private Gtk.Window ? grab_window = null;
        // Set when the pointer was the busy device last time, so that it is tried first. While
        // another program holds only one device (a menu the keyboard, a drag the pointer), ilia
        // then does not take the free one away from it for a moment on every attempt.
        private bool pointer_first = false;

        public InputGrab (Gdk.Display display) {
            seat = display.get_default_seat();
        }

        /**
         * Takes both devices, trying again every RETRY_INTERVAL_MS until the monotonic time
         * deadline. Returns true holding both, or false holding neither once the time is up or
         * the cancellable is cancelled.
         */
        public async bool take(int64 deadline, Cancellable ? cancellable = null) {
            if (yield retry(try_take, RETRY_INTERVAL_MS, deadline, cancellable))
                return true;
            release();
            return false;
        }

        /**
         * Moves the grab onto the window once the window manager has mapped it, within
         * MAP_LIMIT. Returns false, still holding both devices, if that does not happen or the
         * cancellable is cancelled; hide the window, then release().
         */
        public async bool move_to(Gtk.Window window, Cancellable ? cancellable = null) {
            var all = Gdk.SeatCapabilities.KEYBOARD | Gdk.SeatCapabilities.POINTER;
            // Until the window manager has mapped it, X answers that the window is not viewable
            bool moved = yield retry(() => window.get_window() != null && grab(window.get_window(), all),
                                     MAP_RETRY_INTERVAL_MS, GLib.get_monotonic_time() + MAP_LIMIT, cancellable);

            if (moved)
                destroy_grab_window();
            return moved;
        }

        /**
         * Lets go of both devices, and waits until the X server has done so.
         */
        public void release() {
            seat.ungrab();
            destroy_grab_window();
            seat.get_display().sync();
        }

        // Takes both devices on the off-screen popup, or neither
        private bool try_take() {
            if (grab_window == null) {
                grab_window = new Gtk.Window(Gtk.WindowType.POPUP);
                grab_window.set_default_size(1, 1);
                grab_window.move(-100, -100);
                grab_window.show();
            }

            var first = pointer_first ? Gdk.SeatCapabilities.POINTER : Gdk.SeatCapabilities.KEYBOARD;
            var second = pointer_first ? Gdk.SeatCapabilities.KEYBOARD : Gdk.SeatCapabilities.POINTER;
            if (!grab(grab_window.get_window(), first))
                return false;
            if (!grab(grab_window.get_window(), second)) {
                seat.ungrab();
                seat.get_display().sync();
                pointer_first = !pointer_first;
                return false;
            }
            return true;
        }

        private bool grab(Gdk.Window window, Gdk.SeatCapabilities capabilities) {
            return seat.grab(window, capabilities, true, null, null, null) == Gdk.GrabStatus.SUCCESS;
        }

        private void destroy_grab_window() {
            if (grab_window != null) {
                grab_window.destroy();
                grab_window = null;
            }
        }

        // Calls attempt until it succeeds, every interval_ms, until the deadline
        private static async bool retry(owned Attempt attempt, uint interval_ms, int64 deadline,
                                        Cancellable ? cancellable) {
            while (cancellable == null || !cancellable.is_cancelled()) {
                if (attempt())
                    return true;
                if (GLib.get_monotonic_time() >= deadline)
                    break;
                Timeout.add(interval_ms, retry.callback);
                yield;
            }
            return false;
        }
    }
}
