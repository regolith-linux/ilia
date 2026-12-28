using GLib;

// Tests for pages defined in key files: names, parsing, rows, Exec and which file wins.
// The page directories are private: XDG_CONFIG_HOME and XDG_CONFIG_DIRS are set before
// GLib first reads them.

string config_root;

string page_dir(string name) {
    return Path.build_filename(config_root, name, "ilia", "pages");
}

void write_page(string dir, string file_name, string contents) {
    DirUtils.create_with_parents(dir, 0755);
    try {
        FileUtils.set_contents(Path.build_filename(dir, file_name), contents);
    } catch (FileError e) {
        error("%s", e.message);
    }
}

Ilia.PageFile ? read_page(string contents) throws GLib.Error {
    string dir = Path.build_filename(config_root, "single");
    write_page(dir, "test.page", contents);
    return new Ilia.PageFile.from_file(Path.build_filename(dir, "test.page"), "test");
}

// Reading a page that is expected to be usable
Ilia.PageFile read_usable(string contents) {
    try {
        return read_page(contents);
    } catch (GLib.Error e) {
        error("unexpected: %s", e.message);
    }
}

bool is_unusable(string contents) {
    try {
        read_page(contents);
        return false;
    } catch (GLib.Error e) {
        return true;
    }
}

void test_ids() {
    assert (Ilia.PageFile.is_valid_id("hosts"));
    assert (Ilia.PageFile.is_valid_id("My-Hosts_2"));
    assert (!Ilia.PageFile.is_valid_id(""));
    assert (!Ilia.PageFile.is_valid_id("my hosts"));
    assert (!Ilia.PageFile.is_valid_id("hosts.old"));
    assert (!Ilia.PageFile.is_valid_id("café"));

    foreach (unowned string id in new string[] { "apps", "terminal", "notifications", "keybindings", "textlist", "windows", "tracker", "wifi", "bluetooth", "power" }) {
        assert (Ilia.PageFile.is_builtin_page(id));
        assert (Ilia.PageFile.is_builtin_page(id.ascii_up()));
    }
    assert (!Ilia.PageFile.is_builtin_page("hosts"));
}

void test_parse() {
    var page = read_usable("[Ilia Page]\nName=Hosts & <more>\nKey=H\nItems=x; alpha ;beta;;beta;\nOnlyShowIn= I3 ;sway\nUnknown=1\n[Other]\nName=x\n");
    assert (page.name == "Hosts & <more>");
    assert (page.icon == Ilia.PageFile.DEFAULT_ICON);
    assert (page.key == 'h');
    assert (page.source == Ilia.PageSource.ITEMS);
    // Entries as written, empty ones dropped, repeats kept
    assert (string.joinv("|", page.items) == "x| alpha |beta|beta");
    assert (page.exec_argv == null && !page.exec_invalid && !page.sort_by_frequency);
    assert (page.is_shown_under("i3") && page.is_shown_under("sway") && !page.is_shown_under("other"));

    page = read_usable("[Ilia Page]\nName=Run\nIcon=utilities-terminal\nItemsCommand=printf 'a\\n'\nNotShowIn=other\nExec=run --flag %s\nSort= Frequency \n");
    assert (page.source == Ilia.PageSource.COMMAND);
    // Key file escapes are decoded: \n is a newline
    assert (page.command == "printf 'a\n'");
    assert (page.icon == "utilities-terminal");
    assert (string.joinv("|", page.exec_argv) == "run|--flag|%s");
    assert (page.sort_by_frequency);
    assert (page.is_shown_under("i3") && !page.is_shown_under("other"));

    page = read_usable("[Ilia Page]\nName=Fav\nApps=b.desktop;a.desktop\nExec=ignored %s\nSort=frequency\n");
    assert (page.source == Ilia.PageSource.APPS);
    assert (string.joinv("|", page.apps) == "b.desktop|a.desktop");
    // Rows of desktop entries always launch the app, in the order listed
    assert (page.exec_argv == null && !page.sort_by_frequency);

    // Problems that leave the page usable: an unknown Sort, a Key that is not one letter, an Exec that cannot be split
    page = read_usable("[Ilia Page]\nName=X\nItems=a\nSort=random\nKey=ab\nExec=run 'unterminated\n");
    assert (!page.sort_by_frequency);
    assert (page.key == 0);
    assert (page.exec_argv == null && page.exec_invalid);
    assert (read_usable("[Ilia Page]\nName=X\nItems=a\nKey=1\n").key == 0);
}

void test_unusable() {
    assert (is_unusable("not a key file"));
    assert (is_unusable("[Other]\nName=X\nItems=a\n"));
    assert (is_unusable("[Ilia Page]\nItems=a\n"));
    assert (is_unusable("[Ilia Page]\nName=  \nItems=a\n"));
    assert (is_unusable("[Ilia Page]\nName=X\n"));
    assert (is_unusable("[Ilia Page]\nName=X\nItems=;;\nApps=;\nItemsCommand=  \n"));
    assert (is_unusable("[Ilia Page]\nName=X\nItems=a\nApps=a.desktop\n"));
    assert (is_unusable("[Ilia Page]\nName=X\nItems=a\nItemsCommand=echo b\n"));
    // An empty source counts as not given
    assert (!is_unusable("[Ilia Page]\nName=X\nItems=a\nApps=;\nItemsCommand= \n"));
}

// The ids of a menu level, with each submenu's ids in parentheses
string menu_ids(Ilia.MenuEntry[] entries) {
    string[] ids = {};
    foreach (var entry in entries)
        ids += entry.children.length > 0 ? entry.id + "(" + menu_ids(entry.children) + ")" : entry.id;
    return string.joinv(" ", ids);
}

void test_menu() {
    var page = read_usable("[Ilia Page]\nName=Actions\nIcon=page-icon\nEntries=capture;run;\nSort=frequency\nExec=wrong %s\n"
                           + "[Entry capture]\nName=<b>Capture</b>\nEntries=area;\nState=probe on\nNotShowIn=Other\n"
                           + "[Entry area]\nName=Area\nIcon=area-icon\nBinding= Session // Screenshot Selection \nWhen=test -e '/a b'\n"
                           + "[Entry run]\nName=Run\nExec=probe 'two words' 100%% %s %f\n"
                           + "[Entry unlisted]\nEntries=missing;\n");
    assert (page.source == Ilia.PageSource.ENTRIES);
    // Exec and Sort of the page have no effect on a menu
    assert (page.exec_argv == null && !page.exec_invalid && !page.sort_by_frequency);
    assert (menu_ids(page.entries) == "capture(area) run");

    var capture = page.entries[0];
    assert (capture.kind == Ilia.MenuEntryKind.SUBMENU);
    assert (capture.name == "<b>Capture</b>" && capture.icon == null);
    assert (string.joinv("|", capture.state_argv) == "probe|on" && !capture.has_condition);
    assert (capture.is_shown_under("i3") && !capture.is_shown_under("other"));

    var area = capture.children[0];
    assert (area.kind == Ilia.MenuEntryKind.BINDING && area.icon == "area-icon");
    assert (area.binding.strip() == "Session // Screenshot Selection");
    assert (area.has_condition && string.joinv("|", area.when_argv) == "test|-e|/a b");

    var run = page.entries[1];
    assert (run.kind == Ilia.MenuEntryKind.EXEC);
    // %% is a literal %, nothing else is replaced
    assert (string.joinv("|", run.exec_argv) == "probe|two words|100%|%s|%f");

    // Entries that cannot be used are left out on their own
    page = read_usable("[Ilia Page]\nName=X\nEntries=a;missing;both;none;noname;bad id;b;\n"
                       + "[Entry a]\nName=A\nExec=a\n"
                       + "[Entry both]\nName=Both\nExec=b\nBinding=b\n"
                       + "[Entry none]\nName=None\n"
                       + "[Entry noname]\nExec=n\n"
                       + "[Entry bad id]\nName=Bad\nExec=bad\n"
                       + "[Entry b]\nName=B\nEntries=\n");
    assert (menu_ids(page.entries) == "a b");
    assert (page.entries[1].kind == Ilia.MenuEntryKind.SUBMENU && page.entries[1].children.length == 0);

    // An id listed twice, or a submenu that contains itself, makes the file unusable
    assert (is_unusable("[Ilia Page]\nName=X\nEntries=a;a;\n[Entry a]\nName=A\nExec=a\n"));
    assert (is_unusable("[Ilia Page]\nName=X\nEntries=s;t;\n[Entry s]\nName=S\nEntries=a;\n[Entry t]\nName=T\nEntries=a;\n[Entry a]\nName=A\nExec=a\n"));
    assert (is_unusable("[Ilia Page]\nName=X\nEntries=loop;\n[Entry loop]\nName=L\nEntries=loop;\n"));
    assert (is_unusable("[Ilia Page]\nName=X\nEntries=a;\n[Entry a]\nName=A\nEntries=b;\n[Entry b]\nName=B\nEntries=a;\n"));
    // Entries is a source like the others
    assert (is_unusable("[Ilia Page]\nName=X\nEntries=a;\nItems=x\n[Entry a]\nName=A\nExec=a\n"));
    assert (is_unusable("[Ilia Page]\nName=X\nEntries=;\n"));
}

void test_find_menu() {
    var page = read_usable("[Ilia Page]\nName=X\nEntries=outer;leaf;sway;\n"
                           + "[Entry outer]\nName=Outer\nEntries=inner;\nWhen=false\n"
                           + "[Entry inner]\nName=Inner\nEntries=\n"
                           + "[Entry leaf]\nName=Leaf\nExec=leaf\n"
                           + "[Entry sway]\nName=Sway\nOnlyShowIn=sway\nEntries=leaf2;\n"
                           + "[Entry leaf2]\nName=Leaf 2\nExec=leaf\n");
    var path = page.find_menu({ "outer", "inner" }, "i3");
    assert (path != null && path.length == 2 && path[1].id == "inner");
    assert (page.find_menu({ "Outer" }, "i3") == null);
    assert (page.find_menu({ "inner" }, "i3") == null);
    assert (page.find_menu({ "leaf" }, "i3") == null);
    assert (page.find_menu({ "sway" }, "i3") == null);
    assert (page.find_menu({ "sway" }, "sway") != null);
}

void test_menu_values() {
    assert (Ilia.MenuEntry.state_text("  TrUe ") == "On");
    assert (Ilia.MenuEntry.state_text("1") == "On");
    assert (Ilia.MenuEntry.state_text(" off\t") == "Off");
    assert (Ilia.MenuEntry.state_text("0") == "Off");
    assert (Ilia.MenuEntry.state_text("") == null);
    assert (Ilia.MenuEntry.state_text("trueish") == null);
    assert (Ilia.MenuEntry.state_text(null) == null);

    assert (Ilia.MenuEntry.binding_matches("  tIe aCtIoN ", "Session", "Tie Action"));
    assert (Ilia.MenuEntry.binding_matches(" sEsSiOn  //  Tie Action", "Session", "Tie Action"));
    assert (!Ilia.MenuEntry.binding_matches("Capture // Tie Action", "Session", "Tie Action"));
    assert (!Ilia.MenuEntry.binding_matches("Tie", "Session", "Tie Action"));
    assert (!Ilia.MenuEntry.binding_matches("a // b // c", "a", "b"));
}

void test_split_row() {
    string label, value;
    assert (Ilia.PageFile.split_row("plain text", out label, out value));
    assert (label == "plain text" && value == "plain text");

    assert (Ilia.PageFile.split_row("Gamma\tgamma.example", out label, out value));
    assert (label == "Gamma" && value == "gamma.example");

    assert (Ilia.PageFile.split_row("a\tb\tc", out label, out value));
    assert (label == "a" && value == "b\tc");

    assert (Ilia.PageFile.split_row("\tonly value", out label, out value));
    assert (label == "only value" && value == "only value");

    assert (Ilia.PageFile.split_row("only label\t", out label, out value));
    assert (label == "only label" && value == "only label");

    assert (!Ilia.PageFile.split_row("\t", out label, out value));
    assert (!Ilia.PageFile.split_row("", out label, out value));

    // Blank space counts as nothing; text inside the row keeps its spaces
    assert (!Ilia.PageFile.split_row("   ", out label, out value));
    assert (!Ilia.PageFile.split_row(" \t  ", out label, out value));
    assert (Ilia.PageFile.split_row("  \tvalue", out label, out value));
    assert (label == "value" && value == "value");
    assert (Ilia.PageFile.split_row("Label\t  ", out label, out value));
    assert (label == "Label" && value == "Label");
    assert (Ilia.PageFile.split_row("  spaced  ", out label, out value));
    assert (label == "  spaced  " && value == "  spaced  ");
}

// A string of the bytes, which need not be UTF-8
string from_bytes(uint8[] bytes) {
    var text = new StringBuilder();
    foreach (uint8 b in bytes)
        text.append_c((char) b);
    return text.str;
}

// Rows as a page shows them: blank and repeated rows left out, labels made valid UTF-8, values kept
void test_read_row() {
    var seen = new GenericSet<string>(str_hash, str_equal);
    string[] shown = {};
    string[] lines = { "alpha", "beta", "alpha", "", "  ", "Label\tv1", "Label\tv2", "Other\tv1", "Label\tv1",
                       // the same text, split in different places, is not a repeat
                       "b\tc\td", "b\tc\td", "\tb\tc\td" };
    foreach (unowned string line in lines) {
        string label, value;
        if (Ilia.PageFile.read_row(line, seen, out label, out value))
            shown += label + "=" + value;
    }
    assert (string.joinv("|", shown) == "alpha=alpha|beta=beta|Label=v1|Label=v2|Other=v1|b=c\td|b\tc\td=b\tc\td");

    // Without a set (the Items of a file) repeats stay; blank rows are still left out
    shown = {};
    foreach (unowned string line in new string[] { "dup", "dup", "  ", " spaced ", "dup" }) {
        string label, value;
        if (Ilia.PageFile.read_row(line, null, out label, out value))
            shown += label;
    }
    assert (string.joinv("|", shown) == "dup|dup| spaced |dup");

    // Bytes that are not UTF-8 (Latin-1 é, a stray 0xff): the label is valid, the value is as printed
    seen = new GenericSet<string>(str_hash, str_equal);
    string latin1 = from_bytes({ 'c', 'a', 'f', 0xe9 });
    string label, value;
    assert (Ilia.PageFile.read_row(latin1, seen, out label, out value));
    assert (label.validate() && label == "caf�");
    assert (value == latin1 && !value.validate());
    assert (!Ilia.PageFile.read_row(latin1, seen, out label, out value));
    // Shown alike, but other values: both are rows
    string other = from_bytes({ 'c', 'a', 'f', 0xff });
    assert (Ilia.PageFile.read_row(other, seen, out label, out value));
    assert (label == "caf�" && value == other);
    // Folding for the filter reads the label as it is shown
    assert (Ilia.fold_text(label) == "caf�");
}

// The launch history stores UTF-8 only: a value that is not UTF-8 is recorded with U+FFFD
void test_history_key() {
    assert (Ilia.PageFile.history_key("Hosts", "gamma.example") == "hosts#gamma.example");
    string latin1 = from_bytes({ 'c', 'a', 'f', 0xe9 });
    string key = Ilia.PageFile.history_key("Bytes", latin1);
    assert (key.validate() && key == "bytes#caf�");
    // GSettings takes it (an invalid string here made set_strv() crash ilia)
    var history = Ilia.append_launch_history({ "a.desktop" }, key, Ilia.LAUNCH_HISTORY_MAX_LEN);
    assert (new Variant.strv(history).is_normal_form());
}

string[] split_words(string command_line) {
    try {
        string[] argv;
        Shell.parse_argv(command_line, out argv);
        return argv;
    } catch (ShellError e) {
        error("%s", e.message);
    }
}

void test_expand_exec() {
    string[] argv = split_words("ssh -t %s 'echo %s done' 100%% %d --x=%s%%");
    string value = "a b; $(rm -rf ~) `x` \"q\" 'r'";
    var expanded = Ilia.PageFile.expand_exec(argv, value);
    assert (expanded.length == 7);
    assert (expanded[0] == "ssh" && expanded[1] == "-t");
    assert (expanded[2] == value);
    assert (expanded[3] == "echo " + value + " done");
    assert (expanded[4] == "100%");
    assert (expanded[5] == "%d");
    assert (expanded[6] == "--x=" + value + "%");

    // Without %s the value is the last argument; %%s is a literal %s, a trailing % stays
    argv = split_words("notify-send %%s 50%");
    expanded = Ilia.PageFile.expand_exec(argv, "v");
    assert (string.joinv("|", expanded) == "notify-send|%s|50%|v");
}

void test_load_all() {
    string user = page_dir("home");
    string first = page_dir("first");
    string second = page_dir("second");

    // The user's file wins over shared ones, whatever the letter case
    write_page(user, "Hosts.page", "[Ilia Page]\nName=User hosts\nItems=u\n");
    write_page(first, "hosts.page", "[Ilia Page]\nName=First hosts\nItems=f\n");
    // Among shared files the first directory wins, also when its file is unusable
    write_page(first, "broken.page", "[Ilia Page]\nItems=no name\n");
    write_page(second, "broken.page", "[Ilia Page]\nName=Second broken\nItems=s\n");
    write_page(second, "zeta.page", "[Ilia Page]\nName=Zeta\nItems=z\n");
    // In one directory, the name first in byte order wins
    write_page(second, "Dup.page", "[Ilia Page]\nName=Dup upper\nItems=d\n");
    write_page(second, "dup.page", "[Ilia Page]\nName=Dup lower\nItems=d\n");
    // Not page files, or names that cannot be used
    write_page(second, "upper.PAGE", "[Ilia Page]\nName=Upper\nItems=x\n");
    write_page(Path.build_filename(second, "sub"), "nested.page", "[Ilia Page]\nName=Nested\nItems=x\n");
    write_page(second, "my hosts.page", "[Ilia Page]\nName=Space\nItems=x\n");
    write_page(second, "Apps.page", "[Ilia Page]\nName=Apps\nItems=x\n");
    write_page(second, "Alpha.page", "[Ilia Page]\nName=Alpha\nItems=x\n");

    string[] names = {};
    foreach (var page in Ilia.PageFile.load_all())
        names += page.id + "=" + page.name;
    // By file name, in byte order
    assert (string.joinv("|", names) == "Alpha=Alpha|Dup=Dup upper|Hosts=User hosts|zeta=Zeta");
}

// The tabs of -a: built-in pages and pages from files in one alphabetical order
void test_tab_order() {
    string[] names = { "Applications", "Commands", "Notifications", "Keybindings", "Windows", "Files",
                       "Hosts", "favourites", "Zeta", "Commands", "hosts" };
    bool[] builtin = { true, true, true, true, true, true, false, false, false, false, false };

    string[] ordered = {};
    foreach (int index in Ilia.PageFile.tab_order(names, builtin))
        ordered += names[index] + (builtin[index] ? "" : "*");
    // Case is ignored; with the same name the built-in page comes first, then the pages in the order given
    assert (string.joinv("|", ordered) == "Applications|Commands|Commands*|favourites*|Files|Hosts*|hosts*|Keybindings|Notifications|Windows|Zeta*");

    // Only built-in pages: their tabs are in alphabetical order too
    ordered = {};
    string[] builtin_names = names[0 : 6];
    foreach (int index in Ilia.PageFile.tab_order(builtin_names, builtin[0 : 6]))
        ordered += builtin_names[index];
    assert (string.joinv("|", ordered) == "Applications|Commands|Files|Keybindings|Notifications|Windows");

    assert (Ilia.PageFile.tab_order({}, {}).length == 0);
}

public int main(string[] args) {
    try {
        config_root = DirUtils.make_tmp("ilia-page-file-test-XXXXXX");
    } catch (FileError e) {
        error("%s", e.message);
    }
    Environment.set_variable("XDG_CONFIG_HOME", Path.build_filename(config_root, "home"), true);
    Environment.set_variable("XDG_CONFIG_DIRS", Path.build_filename(config_root, "first") + ":"
                             + Path.build_filename(config_root, "missing") + ":"
                             + Path.build_filename(config_root, "second"), true);

    Test.init(ref args);

    Test.add_func("/pagefile/ids", test_ids);
    Test.add_func("/pagefile/parse", test_parse);
    Test.add_func("/pagefile/unusable", test_unusable);
    Test.add_func("/pagefile/menu", test_menu);
    Test.add_func("/pagefile/find_menu", test_find_menu);
    Test.add_func("/pagefile/menu_values", test_menu_values);
    Test.add_func("/pagefile/split_row", test_split_row);
    Test.add_func("/pagefile/read_row", test_read_row);
    Test.add_func("/pagefile/history_key", test_history_key);
    Test.add_func("/pagefile/expand_exec", test_expand_exec);
    Test.add_func("/pagefile/load_all", test_load_all);
    Test.add_func("/pagefile/tab_order", test_tab_order);

    return Test.run();
}
