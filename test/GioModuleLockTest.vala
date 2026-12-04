// The app-prefetch thread and GTK's startup must not deadlock in GIO. GTK builds the default
// GSettings backend on the main thread while the thread reads the desktop files; GIO builds it
// while holding its module lock. The keyfile backend and dconf 51 create a GFile while they are
// built, and so does the thread for a desktop entry whose Icon is a path. If the thread is the
// first to need the VFS, it waits for the module lock while the main thread waits for the VFS:
// https://gitlab.gnome.org/GNOME/glib/-/issues/843
//
// GIO_EXTRA_MODULES (see meson.build) loads ModuleLockBackend.c, a backend that creates a GFile
// while it is built, like dconf 51, and that makes the bad order certain: it lets the thread
// reach the VFS first. Without the fix, the main thread never returns from building it and the
// watchdog fails the test.

const int WATCHDOG_SECONDS = 20;

string test_dir;
string fifo_path;
Mutex watchdog_mutex;
Cond watchdog_cond;
bool test_finished = false;

// The id of a thread of this process with this name, or null
string ? find_thread(string name) {
    try {
        var dir = Dir.open("/proc/self/task");
        string ? tid;
        while ((tid = dir.read_name()) != null) {
            string comm;
            try {
                FileUtils.get_contents(Path.build_filename("/proc/self/task", tid, "comm"), out comm);
            } catch (FileError e) {
                continue; // the thread has exited
            }
            if (comm.chomp() == name)
                return tid;
        }
    } catch (FileError e) {
        error("%s", e.message);
    }
    return null;
}

void wait_for_thread(string name, bool running, string what) {
    while ((find_thread(name) != null) != running)
        Thread.usleep(10000);
    Test.message("%s", what);
}

// Ends the process if the test hasn't finished in time: a deadlocked main thread can't
void start_watchdog() {
    new Thread<void *>("watchdog", () => {
        int64 end_time = get_monotonic_time() + WATCHDOG_SECONDS * TimeSpan.SECOND;
        watchdog_mutex.lock();
        while (!test_finished) {
            if (!watchdog_cond.wait_until(watchdog_mutex, end_time)) {
                stderr.printf("Not finished after %d s: the main thread, building the GSettings backend, and "
                              + "the app-prefetch thread are waiting for each other in GIO (module lock and VFS)\n",
                              WATCHDOG_SECONDS);
                Posix._exit(1);
            }
        }
        watchdog_mutex.unlock();
        return null;
    });
}

// Lets the thread, which waits to open the FIFO, go on
void release_thread() {
    var fd = Posix.open(fifo_path, Posix.O_WRONLY);
    assert (fd >= 0);
    Posix.close(fd);
}

void test_prefetch_while_settings_backend_is_built() {
    start_watchdog();

    Ilia.DesktopAppPage.prefetch_apps();
    wait_for_thread("ilia-apps", true, "prefetch thread started");

    // What GTK's startup does on Wayland (gdk_wayland_display_open() creates a GSettings)
    var backend = SettingsBackend.get_default();
    Test.message("settings backend built");
    assert (backend.get_type().name() == "IliaModuleLockTestBackend");

    // A fix that builds the backend before the thread starts leaves this to the test
    if (backend.get_data<string>("ilia-module-lock-test-released") == null)
        release_thread();
    wait_for_thread("ilia-apps", false, "prefetch thread finished");

    watchdog_mutex.lock();
    test_finished = true;
    watchdog_cond.signal();
    watchdog_mutex.unlock();
}

public int main(string[] args) {
    Test.init(ref args);

    // Nothing here may use GIO's VFS before prefetch_apps(): at ilia's start nothing has
    try {
        test_dir = DirUtils.make_tmp("ilia-gio-module-lock-XXXXXX");
    } catch (FileError e) {
        error("%s", e.message);
    }
    var config_home = Path.build_filename(test_dir, "config");
    var data_home = Path.build_filename(test_dir, "data");
    var apps_dir = Path.build_filename(data_home, "applications");
    var empty_dir = Path.build_filename(test_dir, "empty");
    DirUtils.create_with_parents(config_home, 0755);
    DirUtils.create_with_parents(apps_dir, 0755);
    DirUtils.create_with_parents(empty_dir, 0755);
    Environment.set_variable("HOME", test_dir, true);
    Environment.set_variable("XDG_CONFIG_HOME", config_home, true);
    Environment.set_variable("XDG_CONFIG_DIRS", empty_dir, true);
    Environment.set_variable("XDG_DATA_HOME", data_home, true);
    Environment.set_variable("XDG_DATA_DIRS", empty_dir, true);

    // The only desktop entry. Its Icon is a path, for which GLib creates a GFile
    var entry_path = Path.build_filename(apps_dir, "ilia-module-lock-test.desktop");
    try {
        FileUtils.set_contents(entry_path, "[Desktop Entry]\nType=Application\nName=Module lock test\nExec=true\n"
                               + "Icon=/usr/share/icons/hicolor/48x48/apps/ilia-module-lock-test.png\n");
    } catch (FileError e) {
        error("%s", e.message);
    }
    // GLib opens the user's mimeapps.list before it reads the desktop entries: as a FIFO, it
    // holds the thread there until the backend (or the test) opens the other end
    fifo_path = Path.build_filename(config_home, "mimeapps.list");
    assert (Posix.mkfifo(fifo_path, 0644) == 0);
    Environment.set_variable("ILIA_MODULE_LOCK_TEST_FIFO", fifo_path, true);

    Test.add_func("/gio_module_lock/prefetch_while_settings_backend_is_built",
                  test_prefetch_while_settings_backend_is_built);
    var result = Test.run();

    FileUtils.unlink(fifo_path);
    FileUtils.unlink(entry_path);
    foreach (var dir in new string[] { config_home, apps_dir, data_home, empty_dir, test_dir })
        DirUtils.remove(dir);
    return result;
}
