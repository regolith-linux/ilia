// InputGrab against another X client that holds the keyboard, the pointer or both: the wait,
// its time limit, cancelling it, and moving the grab onto a window. Needs an X display;
// skipped without one.

[CCode (cname = "XGrabKeyboard", cheader_filename = "X11/Xlib.h")]
extern int x_grab_keyboard(X.Display display, X.Window window, bool owner_events, int pointer_mode,
                           int keyboard_mode, ulong time);
[CCode (cname = "XUngrabKeyboard", cheader_filename = "X11/Xlib.h")]
extern int x_ungrab_keyboard(X.Display display, ulong time);
[CCode (cname = "XSync", cheader_filename = "X11/Xlib.h")]
extern int x_sync(X.Display display, bool discard);

const int GRAB_SUCCESS = 0;
const int64 MS = 1000;

// The other client
X.Display other;

bool other_grab_keyboard() {
    var status = x_grab_keyboard(other, other.default_root_window(), false, X.GrabMode.Async,
                                 X.GrabMode.Async, X.CURRENT_TIME);
    x_sync(other, false);
    return status == GRAB_SUCCESS;
}

bool other_grab_pointer() {
    var status = other.grab_pointer(other.default_root_window(), false, 0, X.GrabMode.Async,
                                    X.GrabMode.Async, 0, 0, 0);
    x_sync(other, false);
    return status == GRAB_SUCCESS;
}

void other_ungrab() {
    x_ungrab_keyboard(other, X.CURRENT_TIME);
    other.ungrab_pointer(0);
    x_sync(other, false);
}

// True if the other client can take both devices, that is if nobody else holds them
bool both_free() {
    bool free = other_grab_keyboard() && other_grab_pointer();
    other_ungrab();
    return free;
}

// True if the other client can take neither device
bool both_held() {
    bool held = !other_grab_keyboard() && !other_grab_pointer();
    other_ungrab();
    return held;
}

bool take(Ilia.InputGrab grab, int64 limit, Cancellable ? cancellable = null) {
    var loop = new MainLoop();
    bool result = false;
    grab.take.begin(GLib.get_monotonic_time() + limit, cancellable, (obj, res) => {
        result = grab.take.end(res);
        loop.quit();
    });
    loop.run();
    return result;
}

void test_take_when_free() {
    var grab = new Ilia.InputGrab(Gdk.Display.get_default());
    var start = GLib.get_monotonic_time();
    assert (take(grab, 1000 * MS));
    assert (GLib.get_monotonic_time() - start < 200 * MS);
    assert (both_held());
    grab.release();
    assert (both_free());
}

// Another client holds the devices that hold_keyboard / hold_pointer name and lets go after
// 300 ms: take() gets both soon after, never before
void check_waits_for(bool hold_keyboard, bool hold_pointer) {
    if (hold_keyboard)
        assert (other_grab_keyboard());
    if (hold_pointer)
        assert (other_grab_pointer());

    var grab = new Ilia.InputGrab(Gdk.Display.get_default());
    var start = GLib.get_monotonic_time();
    int64 let_go = 0;
    Timeout.add(300, () => {
        other_ungrab();
        let_go = GLib.get_monotonic_time();
        return Source.REMOVE;
    });
    assert (take(grab, 5000 * MS));
    assert (let_go != 0);
    assert (GLib.get_monotonic_time() - let_go < Ilia.InputGrab.RETRY_INTERVAL_MS * MS + 200 * MS);
    assert (both_held());
    grab.release();
    assert (both_free());
    assert (GLib.get_monotonic_time() - start >= 300 * MS);
}

void test_waits_for_keyboard() {
    check_waits_for(true, false);
}

void test_waits_for_pointer() {
    check_waits_for(false, true);
}

void test_waits_for_both() {
    check_waits_for(true, true);
}

// Another client holds the keyboard all along: take() gives up after its limit and holds
// nothing, not even the free pointer
void test_gives_up() {
    assert (other_grab_keyboard());
    var grab = new Ilia.InputGrab(Gdk.Display.get_default());
    var start = GLib.get_monotonic_time();
    assert (!take(grab, 400 * MS));
    var waited = GLib.get_monotonic_time() - start;
    assert (waited >= 400 * MS && waited < 400 * MS + 300 * MS);
    assert (other_grab_pointer());
    other_ungrab();
    assert (both_free());
}

void test_cancel() {
    assert (other_grab_pointer());
    var grab = new Ilia.InputGrab(Gdk.Display.get_default());
    var cancellable = new Cancellable();
    Timeout.add(200, () => {
        cancellable.cancel();
        return Source.REMOVE;
    });
    var start = GLib.get_monotonic_time();
    assert (!take(grab, 5000 * MS, cancellable));
    assert (GLib.get_monotonic_time() - start < 200 * MS + 200 * MS);
    other_ungrab();
    // It takes nothing once cancelled
    assert (both_free());
}

// The grab moves onto a window once it is mapped, and stays there
void test_move_to_window() {
    var grab = new Ilia.InputGrab(Gdk.Display.get_default());
    assert (take(grab, 1000 * MS));
    var window = new Gtk.Window();
    window.set_default_size(100, 100);
    window.show_all();

    var loop = new MainLoop();
    bool moved = false;
    grab.move_to.begin(window, null, (obj, res) => {
        moved = grab.move_to.end(res);
        loop.quit();
    });
    loop.run();
    assert (moved);
    var display = window.get_display();
    assert (display.device_is_grabbed(grab.seat.get_keyboard()));
    assert (display.device_is_grabbed(grab.seat.get_pointer()));
    assert (both_held());

    window.hide();
    grab.release();
    assert (both_free());
    window.destroy();
}

public int main(string[] args) {
    Test.init(ref args);
    Environment.set_variable("NO_AT_BRIDGE", "1", true);
    if (!Gtk.init_check(ref args)) {
        Test.message("no display: skipped");
        return 77;
    }
    other = new X.Display();

    Test.add_func("/inputgrab/take_when_free", test_take_when_free);
    Test.add_func("/inputgrab/waits_for_keyboard", test_waits_for_keyboard);
    Test.add_func("/inputgrab/waits_for_pointer", test_waits_for_pointer);
    Test.add_func("/inputgrab/waits_for_both", test_waits_for_both);
    Test.add_func("/inputgrab/gives_up", test_gives_up);
    Test.add_func("/inputgrab/cancel", test_cancel);
    Test.add_func("/inputgrab/move_to_window", test_move_to_window);

    return Test.run();
}
