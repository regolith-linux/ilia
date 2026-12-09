using GLib;

// A container as i3 or sway reports it in GET_TREE
Ilia.TreeReply container(string json) {
    var parser = new Json.Parser();
    try {
        parser.load_from_data(json);
    } catch (GLib.Error e) {
        error("bad test JSON: %s", e.message);
    }
    return new Ilia.TreeReply(parser.get_root());
}

string i3_window(string window_type, string clazz) {
    return """{"id": 1, "type": "con", "urgent": false, "name": "Title", "layout": "splith",
        "window_type": "%s", "window_properties": {"class": "%s", "instance": "%s", "title": "Title"},
        "nodes": [], "floating_nodes": []}""".printf(window_type, clazz, clazz.down());
}

// i3 lists dialogs with the other windows, as sway does: a file chooser left on another workspace stays reachable
void test_i3_windows() {
    assert (Ilia.WindowPage.navigable_window(container(i3_window("normal", "XTerm")), false));
    assert (Ilia.WindowPage.navigable_window(container(i3_window("unknown", "Legacy")), false));
    assert (Ilia.WindowPage.navigable_window(container(i3_window("dialog", "Zenity")), false));
    assert (Ilia.WindowPage.navigable_window(container(i3_window("utility", "Gimp")), false));

    // Bars are not windows to switch to
    assert (!Ilia.WindowPage.navigable_window(container(i3_window("dock", "Polybar")), false));
    assert (!Ilia.WindowPage.navigable_window(container(i3_window("normal", "i3bar")), false));

    // Split containers and workspaces have no window
    assert (!Ilia.WindowPage.navigable_window(container("""{"id": 2, "type": "con", "urgent": false, "name": null,
        "layout": "splitv", "window_type": null, "nodes": [], "floating_nodes": []}"""), false));
    assert (!Ilia.WindowPage.navigable_window(container("""{"id": 3, "type": "workspace", "urgent": false, "name": "1",
        "layout": "splith", "nodes": [], "floating_nodes": []}"""), false));
}

void test_sway_windows() {
    // Native Wayland window: no window_type, no window_properties
    assert (Ilia.WindowPage.navigable_window(container("""{"id": 4, "type": "con", "urgent": false, "name": "foot",
        "layout": "none", "app_id": "foot", "nodes": [], "floating_nodes": []}"""), true));
    // Xwayland dialog, floating
    assert (Ilia.WindowPage.navigable_window(container("""{"id": 5, "type": "floating_con", "urgent": false,
        "name": "PickAFile", "layout": "none", "window_properties": {"class": "Zenity", "instance": "zenity"},
        "nodes": [], "floating_nodes": []}"""), true));
    // Split container
    assert (!Ilia.WindowPage.navigable_window(container("""{"id": 6, "type": "con", "urgent": false, "name": null,
        "layout": "splith", "nodes": [], "floating_nodes": []}"""), true));
}

// The icon is looked up by the X11 instance, or by the app id for a native Wayland window, which has no window_properties
void test_icon_app_name() {
    assert (Ilia.WindowPage.icon_app_name(container(i3_window("normal", "XTerm"))) == "xterm");
    assert (Ilia.WindowPage.icon_app_name(container("""{"id": 4, "type": "con", "urgent": false, "name": "foot",
        "layout": "none", "app_id": "foot", "nodes": [], "floating_nodes": []}""")) == "foot");
    assert (Ilia.WindowPage.icon_app_name(container("""{"id": 5, "type": "floating_con", "urgent": false,
        "name": "PickAFile", "layout": "none", "app_id": null, "window_properties": {"class": "Zenity", "instance": "zenity"},
        "nodes": [], "floating_nodes": []}""")) == "zenity");
}

// Desktop entries for test_window_app_matcher, the only ones GIO will see
void write_entries() {
    string[,] entries = {
        { "org.example.Calc", "" },
        { "zzfox", "StartupWMClass=firefox\n" },          // Firefox's X11 windows: instance Navigator, class firefox
        { "alpha", "" },
        { "beta-app", "StartupWMClass=Beta\n" },
        { "com.example.Electron", "StartupWMClass=zz-electron\n" },
        { "hidden-tool", "NoDisplay=true\n" }
    };
    try {
        var data = DirUtils.make_tmp("ilia-window-apps-XXXXXX");
        var applications = Path.build_filename(data, "applications");
        DirUtils.create(applications, 0700);
        for (int i = 0; i < entries.length[0]; i++) {
            FileUtils.set_contents(Path.build_filename(applications, entries[i, 0] + ".desktop"),
                                   "[Desktop Entry]\nType=Application\nName=%s\nExec=true\nIcon=icon-%s\n%s".printf(
                                       entries[i, 0], entries[i, 0], entries[i, 1]));
        }
        Environment.set_variable("XDG_DATA_HOME", data, true);
        Environment.set_variable("XDG_DATA_DIRS", data, true);
    } catch (GLib.Error e) {
        error("cannot write the desktop entries: %s", e.message);
    }
}

string ? matched_id(Ilia.WindowAppMatcher matcher, string ? app_id, string ? wm_class, string ? instance) {
    var app_info = matcher.find(app_id, wm_class, instance);
    return app_info != null ? app_info.get_id() : null;
}

// A window's entry: desktop id by app id or instance in any case, then StartupWMClass, else none
void test_window_app_matcher() {
    var matcher = new Ilia.WindowAppMatcher();

    // Native Wayland window, by its app id
    assert (matched_id(matcher, "org.example.Calc", null, null) == "org.example.Calc.desktop");
    // X11 window of a GTK app: the instance is the id, the class is capitalised
    assert (matched_id(matcher, null, "Org.example.Calc", "org.example.Calc") == "org.example.Calc.desktop");
    assert (matched_id(matcher, null, "ORG.EXAMPLE.CALC", "ORG.EXAMPLE.CALC") == "org.example.Calc.desktop");
    // Firefox under X11: neither name is a desktop id, the class is the entry's StartupWMClass
    assert (matched_id(matcher, null, "firefox", "Navigator") == "zzfox.desktop");
    // The desktop id comes first
    assert (matched_id(matcher, null, "Beta", "alpha") == "alpha.desktop");
    assert (matched_id(matcher, null, "Beta", "other") == "beta-app.desktop");
    // StartupWMClass is compared as it is written
    assert (matched_id(matcher, null, "beta", "other") == null);
    // A native Wayland app id that is an entry's StartupWMClass
    assert (matched_id(matcher, "zz-electron", null, null) == "com.example.Electron.desktop");
    // Entries hidden from menus still give their windows an icon
    assert (matched_id(matcher, null, "Hidden-tool", "HIDDEN-TOOL") == "hidden-tool.desktop");
    // Nothing matches: the caller falls back to the search
    assert (matched_id(matcher, null, "Nothing", "nothing") == null);
    assert (matched_id(matcher, null, null, null) == null);
    assert (matched_id(matcher, "", "", "") == null);
}

public int main(string[] args) {
    write_entries();
    Test.init(ref args);

    Test.add_func("/windows/i3_windows", test_i3_windows);
    Test.add_func("/windows/sway_windows", test_sway_windows);
    Test.add_func("/windows/icon_app_name", test_icon_app_name);
    Test.add_func("/windows/window_app_matcher", test_window_app_matcher);

    return Test.run();
}
