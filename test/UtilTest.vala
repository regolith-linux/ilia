using GLib;


public void test_systemd_escape () {
    assert (Ilia.systemd_escape("asdf") == "asdf");

     // Taken from https://github.com/mk-pmb/systemd-escape-pmb-js/blob/master/test/01_basics.json
     assert (Ilia.systemd_escape("/dev/sda1") == "-dev-sda1");

     assert (Ilia.systemd_escape(
        "/dev/disk/by-uuid/c26af46b-d6dd-4614-b2d5-c7f4bf6291b9") == 
        "-dev-disk-by\\x2duuid-c26af46b\\x2dd6dd\\x2d4614\\x2db2d5\\x2dc7f4bf6291b9"
    );
     assert (Ilia.systemd_escape("/dev/disk/by-label/ab.cd-ef_gh=ij") == "-dev-disk-by\\x2dlabel-ab.cd\\x2def_gh\\x3dij");
     assert (Ilia.systemd_escape(".@/foo$bAR§qux/ab.çd-êf_gh=ij") == "\\x2e\\x40-foo\\x24bAR\\xc2\\xa7qux-ab.\\xc3\\xa7d\\x2d\\xc3\\xaaf_gh\\x3dij");
}

// The commands page lists each PATH directory once, and only commands in it
public void test_command_dirs() {
    string dir;
    try {
        dir = DirUtils.make_tmp("ilia-commands-test-XXXXXX");
    } catch (FileError e) {
        error("%s", e.message);
    }
    var usr_bin = Path.build_filename(dir, "usr-bin");
    var bin = Path.build_filename(dir, "bin");  // a link to usr-bin, as with merged /usr
    var local = Path.build_filename(dir, "local");
    DirUtils.create(usr_bin, 0755);
    DirUtils.create(local, 0755);
    FileUtils.symlink("usr-bin", bin);

    // The same directory once, at its first entry; missing directories and empty entries skipped
    var path = string.joinv(":", { local, bin, Path.build_filename(dir, "missing"), "", usr_bin, local });
    assert (string.joinv(":", Ilia.command_dirs(path)) == local + ":" + bin);
    assert (Ilia.command_dirs(null).length == 0);

    // Executable files are commands, also through links; other entries are not
    var tool = Path.build_filename(usr_bin, "tool");
    try {
        FileUtils.set_contents(tool, "#!/bin/sh\n");
        FileUtils.set_contents(Path.build_filename(usr_bin, "README"), "not a command\n");
    } catch (FileError e) {
        error("%s", e.message);
    }
    FileUtils.chmod(tool, 0755);
    FileUtils.symlink("tool", Path.build_filename(usr_bin, "tool-alias"));
    FileUtils.symlink("gone", Path.build_filename(usr_bin, "dangling"));
    DirUtils.create(Path.build_filename(usr_bin, "subdir"), 0755);

    var attributes = FileAttribute.STANDARD_TYPE + "," + FileAttribute.ACCESS_CAN_EXECUTE;
    string[] commands = {};
    try {
        foreach (var name in new string[] { "README", "dangling", "subdir", "tool", "tool-alias" }) {
            var info = File.new_for_path(Path.build_filename(usr_bin, name)).query_info(attributes, FileQueryInfoFlags.NONE);
            if (Ilia.is_command(info))
                commands += name;
        }
    } catch (GLib.Error e) {
        error("%s", e.message);
    }
    assert (string.joinv(" ", commands) == "tool tool-alias");

    foreach (var name in new string[] { "README", "dangling", "tool", "tool-alias" })
        FileUtils.unlink(Path.build_filename(usr_bin, name));
    DirUtils.remove(Path.build_filename(usr_bin, "subdir"));
    FileUtils.unlink(bin);
    DirUtils.remove(usr_bin);
    DirUtils.remove(local);
    DirUtils.remove(dir);
}

public void test_is_enter_key() {
    assert (Ilia.is_enter_key(Ilia.KEY_CODE_ENTER));
    assert (Ilia.is_enter_key(Ilia.KEY_CODE_KP_ENTER));
    assert (!Ilia.is_enter_key(Ilia.KEY_CODE_ESCAPE));
    assert (!Ilia.is_enter_key('\n'));
}

public void test_is_super_key() {
    assert (Ilia.is_super_key(Gdk.Key.Super_L));
    assert (Ilia.is_super_key(Gdk.Key.Super_R));
    assert (!Ilia.is_super_key(Gdk.Key.Alt_L));
    assert (!Ilia.is_super_key(Gdk.Key.Hyper_L));
}

public void test_is_sleep_or_lock_signal() {
    assert (Ilia.is_sleep_or_lock_signal("org.freedesktop.login1.Manager", "PrepareForSleep", new Variant("(b)", true)));
    assert (Ilia.is_sleep_or_lock_signal("org.gnome.ScreenSaver", "ActiveChanged", new Variant("(b)", true)));

    // Resume and unlock
    assert (!Ilia.is_sleep_or_lock_signal("org.freedesktop.login1.Manager", "PrepareForSleep", new Variant("(b)", false)));
    assert (!Ilia.is_sleep_or_lock_signal("org.gnome.ScreenSaver", "ActiveChanged", new Variant("(b)", false)));

    // Other signals, and unexpected arguments
    assert (!Ilia.is_sleep_or_lock_signal("org.freedesktop.login1.Manager", "PrepareForShutdown", new Variant("(b)", true)));
    assert (!Ilia.is_sleep_or_lock_signal("org.gnome.ScreenSaver", "WakeUpScreen", new Variant("()")));
    assert (!Ilia.is_sleep_or_lock_signal("org.freedesktop.login1.Manager", "PrepareForSleep", new Variant("(s)", "true")));
    assert (!Ilia.is_sleep_or_lock_signal("org.freedesktop.login1.Manager", "PrepareForSleep", new Variant("()")));
}

public void test_matches_all_words() {
    // Single word: substring, case-insensitive, as before
    assert (Ilia.matches_all_words("foo", { "foo bar baz" }));
    assert (Ilia.matches_all_words("BAR", { "foo bar baz" }));
    assert (!Ilia.matches_all_words("qux", { "foo bar baz" }));

    // Every word must match, in any order (ilia#77)
    assert (Ilia.matches_all_words("foo baz", { "foo bar baz" }));
    assert (Ilia.matches_all_words("baz foo", { "foo bar baz" }));
    assert (Ilia.matches_all_words("foo baz", { "foo --baz" }));
    assert (Ilia.matches_all_words("foo baz", { "foo-baz" }));
    assert (!Ilia.matches_all_words("foo baz", { "foo bar" }));
    assert (!Ilia.matches_all_words("foo baz", { "foo" }));

    // A contiguous query still matches as before
    assert (Ilia.matches_all_words("foo bar", { "foo bar baz" }));

    // Extra whitespace is ignored; a blank query matches everything
    assert (Ilia.matches_all_words("  foo \t  baz  ", { "foo bar baz" }));
    assert (Ilia.matches_all_words("", { "foo" }));
    assert (Ilia.matches_all_words("   ", { null }));

    // Non-ASCII text is matched case-insensitively
    assert (Ilia.matches_all_words("ÉCRAN capture", { "Capture d'écran" }));

    // Words may match different fields (e.g. app name and keywords); null fields are skipped
    assert (Ilia.matches_all_words("web firefox", { "Firefox", "Internet;WWW;Web;" }));
    assert (Ilia.matches_all_words("firefox", { null, "Firefox" }));
    assert (!Ilia.matches_all_words("firefox mail", { "Firefox", "Internet;WWW;Web;" }));
    assert (!Ilia.matches_all_words("foo", { null }));

    // A word does not match across the boundary of two fields
    assert (!Ilia.matches_all_words("foxinternet", { "Firefox", "Internet" }));
}

// Compatibility decomposition, combining marks dropped, then full case folding
public void test_fold_text() {
    assert (Ilia.fold_text("Plain ASCII") == "plain ascii");
    assert (Ilia.fold_text("Café") == "cafe");
    assert (Ilia.fold_text("CAFÉ") == "cafe");
    assert (Ilia.fold_text("Straße") == "strasse");
    assert (Ilia.fold_text("ﬁle") == "file");
    assert (Ilia.fold_text("Ｆｕｌｌ") == "full");
    // U+0345 is a mark, dropped before case folding would turn it into a letter
    assert (Ilia.fold_text("Alpha\u0345") == "alpha");
    assert (Ilia.fold_text("ΟΣ") == "οσ");

    assert (Ilia.matches_all_words("cafe", { "Café Racer" }));
    assert (Ilia.matches_all_words("CAFÉ", { "cafe" }));
    assert (Ilia.matches_all_words("strasse", { "Straße" }));
    assert (Ilia.matches_all_words("file", { "ﬁle Manager" }));
}

public void test_subsequence() {
    assert (Ilia.is_subsequence("ffx", "firefox"));
    assert (Ilia.is_subsequence("", "firefox"));
    assert (!Ilia.is_subsequence("xff", "firefox"));
    assert (!Ilia.is_subsequence("ccc", "cafe cafe"));
    assert (Ilia.is_subsequence("éx", "aébx"));

    assert (Ilia.subsequence_span("ffx", "firefox") == 7);
    assert (Ilia.subsequence_span("ffx", "ffax tool") == 4);
    assert (Ilia.subsequence_span("qx", "z qaaaaqzx") == 3);
    assert (Ilia.subsequence_span("q", "aqa") == 1);
    assert (Ilia.subsequence_span("qx", "xq") == -1);

    // Each word takes its shortest span in any field
    assert (Ilia.words_subsequence_span({ "brsr", "stss" }, { "probe - browser", "mod4+strasse" }) == 7 + 6);
    assert (Ilia.words_subsequence_span({ "ffx" }, { "firefox focus", "mod4+ffax" }) == 4);
    assert (Ilia.words_subsequence_span({ "ffx", "zz" }, { "firefox" }) == -1);

    int span;
    string[] words = { "ffx" };
    assert (Ilia.match_words(words, { "ffx window" }, { "ffx window" }, true, out span) == Ilia.MatchKind.WORDS && span == 0);
    assert (Ilia.match_words(words, { "firefox" }, { "firefox" }, true, out span) == Ilia.MatchKind.SUBSEQUENCE && span == 7);
    assert (Ilia.match_words(words, { "firefox" }, { "firefox" }, false, out span) == Ilia.MatchKind.NONE);

    // Word-rule rows first in title order, then subsequence-only rows by span, then title
    assert (Ilia.compare_matched_rows(Ilia.MatchKind.WORDS, 0, "Z", Ilia.MatchKind.SUBSEQUENCE, 3, "A") < 0);
    assert (Ilia.compare_matched_rows(Ilia.MatchKind.WORDS, 0, "Z", Ilia.MatchKind.WORDS, 0, "A") > 0);
    assert (Ilia.compare_matched_rows(Ilia.MatchKind.SUBSEQUENCE, 5, "A Qaaax", Ilia.MatchKind.SUBSEQUENCE, 3, "Z Qzx") > 0);
    assert (Ilia.compare_matched_rows(Ilia.MatchKind.SUBSEQUENCE, 3, "A", Ilia.MatchKind.SUBSEQUENCE, 3, "B") < 0);
}

Ilia.AppMatch ranked_app(string id, string name, string ? generic, string keywords, string query, bool fuzzy = false,
                         string ? comment = null, Ilia.AppField fields = Ilia.AppField.ALL) {
    var app = new Ilia.AppMatch(id, name, generic, keywords, comment, fields);
    app.rank(Ilia.query_words(query), fuzzy);
    return app;
}

public void test_app_fields() {
    assert (Ilia.AppField.from_names({ "name", "generic-name", "keywords", "comment" }) == Ilia.AppField.ALL);
    assert (Ilia.AppField.from_names({ "bogus", "comment" }) == Ilia.AppField.COMMENT);
    assert (Ilia.AppField.from_names({}) == 0);

    var keywords_only = Ilia.AppField.from_names({ "name", "keywords" });
    assert (ranked_app("a", "Firefox", null, "browser", "browser", false, null, keywords_only).tier == Ilia.AppTier.IN_OTHER_FIELDS);
    assert (ranked_app("a", "Firefox", null, "browser", "web", false, "web browser", keywords_only).tier == Ilia.AppTier.NONE);
    assert (ranked_app("a", "Editor", "Code", "", "code", false, null, keywords_only).tier == Ilia.AppTier.NONE);
    var name_only = Ilia.AppField.from_names({ "name" });
    assert (ranked_app("a", "Code", "Editor", "", "code", false, null, name_only).tier == Ilia.AppTier.EXACT);
    assert (ranked_app("a", "Code", "Editor", "", "editor", false, null, name_only).tier == Ilia.AppTier.NONE);
    // Subsequence matching uses the name whatever the fields
    assert (ranked_app("a", "Firefox", null, "", "ffx", true, null, 0).tier == Ilia.AppTier.SUBSEQUENCE);
}

public void test_app_tiers() {
    assert (ranked_app("a", "Code", null, "", "code").tier == Ilia.AppTier.EXACT);
    assert (ranked_app("a", "Codec Tool", null, "", "code").tier == Ilia.AppTier.PREFIX);
    assert (ranked_app("a", "Visual Studio Code", null, "", "code").tier == Ilia.AppTier.WORD_STARTS);
    assert (ranked_app("a", "Barcode Reader", null, "", "code").tier == Ilia.AppTier.IN_NAME);
    assert (ranked_app("a", "Text Editor", "Source code editor", "", "code").tier == Ilia.AppTier.IN_GENERIC_NAME);
    assert (ranked_app("a", "Firefox", null, "code browser", "code").tier == Ilia.AppTier.IN_OTHER_FIELDS);
    assert (ranked_app("a", "Firefox", null, "code browser", "ffx").tier == Ilia.AppTier.NONE);
    assert (ranked_app("a", "Café", null, "", "CAFE").tier == Ilia.AppTier.EXACT);
    assert (ranked_app("a", "Zeta Dock", null, "", "  zeta\t dock ").tier == Ilia.AppTier.EXACT);
    assert (ranked_app("a", "Dock-Zeta", null, "", "zeta dock").tier == Ilia.AppTier.WORD_STARTS);
    assert (ranked_app("a", "Tool_λ7", null, "", "λ7").tier == Ilia.AppTier.WORD_STARTS);
    assert (ranked_app("a", "Tool9λ7", null, "", "λ7").tier == Ilia.AppTier.IN_NAME);

    var fuzzy = ranked_app("a", "Z Qzx Vyz", null, "", "qx vz", true);
    assert (fuzzy.tier == Ilia.AppTier.SUBSEQUENCE && fuzzy.span == 6);
    // Subsequence matching looks at the name only
    assert (ranked_app("a", "Plain App", null, "fancy fox", "ffx", true).tier == Ilia.AppTier.NONE);

    var counts = new GLib.HashTable<string, int>(GLib.str_hash, GLib.str_equal);
    counts.insert("firefox.desktop", 10);
    var firefox = ranked_app("firefox.desktop", "Firefox", null, "code", "code");
    var barcode = ranked_app("barcode.desktop", "Barcode Reader", null, "", "code");
    assert (Ilia.compare_app_matches(barcode, firefox, counts) < 0);
    // Inside a tier: launches, then the folded name, then the id
    var codec = ranked_app("codec.desktop", "Codec Tool", null, "", "co");
    var code = ranked_app("code.desktop", "Code", null, "", "co");
    assert (Ilia.compare_app_matches(code, codec, counts) < 0);
    counts.insert("codec.desktop", 1);
    assert (Ilia.compare_app_matches(code, codec, counts) > 0);
    var tie_a = ranked_app("a.desktop", "Qz Café", null, "", "qz");
    var tie_z = ranked_app("z.desktop", "Qz Cafe", null, "", "qz");
    assert (Ilia.compare_app_matches(tie_a, tie_z, counts) < 0);
    // Subsequence matches go by span before launches
    var short_span = ranked_app("short.desktop", "Ffax Tool", null, "", "ffx", true);
    var long_span = ranked_app("firefox.desktop", "Firefox", null, "", "ffx", true);
    assert (Ilia.compare_app_matches(short_span, long_span, counts) < 0);
}

public void test_is_hidden_app() {
    string[] hidden = { "org.example.Hidden.desktop", "snap-*.desktop", "a?.desktop" };
    assert (Ilia.is_hidden_app("org.example.Hidden.desktop", hidden));
    assert (Ilia.is_hidden_app("snap-one.desktop", hidden));
    assert (Ilia.is_hidden_app("a1.desktop", hidden));
    assert (Ilia.is_hidden_app("aé.desktop", hidden));
    assert (!Ilia.is_hidden_app("abc.desktop", hidden));
    assert (!Ilia.is_hidden_app("org.example.hidden.desktop", hidden));
    assert (!Ilia.is_hidden_app("xsnap-one.desktop", hidden));
    assert (!Ilia.is_hidden_app("signal.desktop", {}));
}

public void test_compare_desktop_apps() {
    // Create a mock launch counts table
    var launch_counts = new GLib.HashTable<string, int>(GLib.str_hash, GLib.str_equal);
    launch_counts.insert("app1.desktop", 5);
    launch_counts.insert("app2.desktop", 10);
    launch_counts.insert("app3.desktop", 5);

    // Test: Prefix matching (query string "fi")
    // app1 = "firefox", app2 = "files"
    // Both have prefix "fi", so should fall back to launch counts
    assert(Ilia.compare_desktop_apps(
        "firefox", "files",
        "app1.desktop", "app2.desktop",
        "fi", launch_counts) == 1); // app2 has higher launch count

    // Test: No query string, different launch counts
    assert(Ilia.compare_desktop_apps(
        "app1", "app2",
        "app1.desktop", "app2.desktop",
        "", launch_counts) == 1); // app2 has higher launch count

    // Test: No query string, no launch counts
    assert(Ilia.compare_desktop_apps(
        "app4", "app5",
        "app4.desktop", "app5.desktop",
        "", new GLib.HashTable<string, int>(GLib.str_hash, GLib.str_equal)) == -1); // alphabetical order

    // Test: One app has prefix, other doesn't
    assert(Ilia.compare_desktop_apps(
        "firefox", "chrome",
        "app1.desktop", "app3.desktop",
        "fi", launch_counts) == -1); // firefox has prefix "fi"

    // Test: Equal launch counts, fall back to alphabetical
    assert(Ilia.compare_desktop_apps(
        "chrome", "firefox",
        "app1.desktop", "app3.desktop",
        "", launch_counts) == -1); // "chrome" comes before "firefox" alphabetically
}

DesktopAppInfo desktop_app(string dir, string name, string contents) {
    var filename = Path.build_filename(dir, name + ".desktop");
    try {
        FileUtils.set_contents(filename, "[Desktop Entry]\nType=Application\nExec=true\n" + contents);
    } catch (FileError e) {
        error("cannot write %s: %s", filename, e.message);
    }
    var app_info = new DesktopAppInfo.from_filename(filename);
    assert (app_info != null);
    return app_info;
}

// The apps page searches the generic name, keywords and comment, each on its own
public void test_desktop_app_search_text() {
    string dir;
    try {
        dir = DirUtils.make_tmp("ilia-apps-test-XXXXXX");
    } catch (FileError e) {
        error("%s", e.message);
    }

    // Keywords without a comment, as GNOME Settings has (they were lost before)
    var settings_app = desktop_app(dir, "settings", "Name=Settings\nKeywords=Preferences;Settings;\n");
    assert (Ilia.matches_all_words("preferences", { settings_app.get_name(), Ilia.desktop_app_search_text(settings_app) }));

    // The generic name
    var viewer = desktop_app(dir, "viewer", "Name=Gn Only\nGenericName=Quuxviewer\n");
    assert (Ilia.matches_all_words("quuxviewer", { viewer.get_name(), Ilia.desktop_app_search_text(viewer) }));

    // All of them, with words kept apart: the last keyword and the comment do not run together
    var all = desktop_app(dir, "all", "Name=All\nGenericName=Generic\nKeywords=zebra;yak;\nComment=Does things\n");
    assert (Ilia.desktop_app_search_text(all) == "Generic zebra yak Does things");
    assert (!Ilia.matches_all_words("yakdoes", { all.get_name(), Ilia.desktop_app_search_text(all) }));

    // The value for the current locale (here the untranslated one), as for the name
    var localized = desktop_app(dir, "localized", "Name=Loc\nKeywords=plain;\nKeywords[xx]=localword;\n");
    assert (Ilia.desktop_app_search_text(localized) == "plain");

    // A keyword holding an escaped ";" stays whole, untranslated and translated alike
    // (an app reads its keywords when loaded, so it is loaded again in the language)
    var escaped_contents = "Name=Esc\nKeywords=a\\;b;c;\nKeywords[xx]=x\\;y;z;\n";
    assert (Ilia.desktop_app_search_text(desktop_app(dir, "escaped", escaped_contents)) == "a;b c");
    // The Applications page's filter reads the keywords the same way
    var escaped_match = Ilia.desktop_app_match(desktop_app(dir, "escaped", escaped_contents), Ilia.AppField.NAME | Ilia.AppField.KEYWORDS);
    escaped_match.rank(Ilia.query_words("a;b"), false);
    assert (escaped_match.tier != Ilia.AppTier.NONE);
    Environment.set_variable("LANGUAGE", "xx", true);
    assert (Ilia.desktop_app_search_text(desktop_app(dir, "localized", "Name=Loc\nKeywords=plain;\nKeywords[xx]=localword;\n")) == "localword");
    assert (Ilia.desktop_app_search_text(desktop_app(dir, "escaped", escaped_contents)) == "x;y z");
    Environment.unset_variable("LANGUAGE");

    // None of them
    var bare = desktop_app(dir, "bare", "Name=Bare\n");
    assert (Ilia.desktop_app_search_text(bare) == "");

    foreach (var name in new string[] { "settings", "viewer", "all", "localized", "escaped", "bare" })
        FileUtils.unlink(Path.build_filename(dir, name + ".desktop"));
    DirUtils.remove(dir);
}

string parsed_command_line(string command, string[] ? terminal, bool hold = false) {
    string[] argv;
    try {
        Shell.parse_argv(Ilia.build_command_line(command, terminal, hold), out argv);
    } catch (ShellError e) {
        assert_not_reached ();
    }
    return string.joinv("|", argv);
}

public void test_build_command_line() {
    // A path selected from the list, quoted as one argument, after the terminal and its -e
    assert (parsed_command_line(Shell.quote("/usr/bin/flameshot"), { "x-terminal-emulator", "-e" })
            == "x-terminal-emulator|-e|/usr/bin/flameshot");
    assert (Ilia.build_command_line(Shell.quote("/usr/bin/flameshot"), null) == "'/usr/bin/flameshot'");

    // Typed text keeps its arguments, which follow the program after the terminal (ilia#3)
    assert (parsed_command_line("flameshot gui", { "xdg-terminal-exec" }) == "xdg-terminal-exec|flameshot|gui");
    assert (Ilia.build_command_line("xdg-open .", null) == "xdg-open .");

    // A terminal path is one argument, whatever characters it holds
    assert (parsed_command_line("htop", { "/opt/my term's/bin/term", "-e" }) == "/opt/my term's/bin/term|-e|htop");

    // Literal % signs survive AppInfo's field code expansion
    assert (Ilia.build_command_line("date +%F", null) == "date +%%F");
    assert (parsed_command_line("date +%F", { "/opt/100%/term", "-e" }) == "/opt/100%%/term|-e|date|+%%F");

    // The result parses into the expected arguments
    assert (parsed_command_line("npm docs 'some library'", { "x-terminal-emulator", "-e" })
            == "x-terminal-emulator|-e|npm|docs|some library");

    // Held open: a shell runs the program and its arguments as words, then waits
    string held = "/bin/sh|-c|" + Ilia.HOLD_TERMINAL_ARGV[2] + "|sh|";
    assert (parsed_command_line("date +%F '$HOME'", { "zzterm", "-e" }, true) == "zzterm|-e|" + held + "date|+%%F|$HOME");
    assert (parsed_command_line("htop", { "xdg-terminal-exec" }, true) == "xdg-terminal-exec|" + held + "htop");
    // Not without a terminal
    assert (Ilia.build_command_line("date +%F", null, true) == "date +%%F");
}

// The held shell runs exactly the words it is given, which no shell expands
public void test_hold_terminal_runs_words() {
    string[] argv = Ilia.HOLD_TERMINAL_ARGV;
    // Without the wait at the end, which lasts until the terminal is closed
    argv[2] = argv[2].substring(0, argv[2].index_of(";"));
    foreach (var arg in new string[] { "/bin/echo", "$HOME", "a b", "100%", "`id`", "*" })
        argv += arg;
    string output;
    try {
        Process.spawn_sync("/", argv, { "PATH=/usr/bin:/bin" }, 0, null, out output);
    } catch (SpawnError e) {
        assert_not_reached ();
    }
    assert (output == "$HOME a b 100% `id` *\n");
}

// X resources, looked up by name as i3 reads set_from_resource values
public void test_x_resource() {
    string home;
    try {
        home = DirUtils.make_tmp("ilia-xrm-XXXXXX");
    } catch (FileError e) {
        assert_not_reached ();
    }
    string ? old_home = Environment.get_variable("HOME");
    Environment.set_variable("HOME", home, true);
    Environment.unset_variable("XENVIRONMENT");

    assert (Ilia.get_x_resource("wm.program.terminal: /usr/bin/zzterm\n", "wm.program.terminal") == "/usr/bin/zzterm");
    assert (Ilia.get_x_resource("i3-wm.bar.font: x\nwm.program.terminal:\tzzterm\n", "wm.program.terminal") == "zzterm");
    assert (Ilia.get_x_resource("*terminal: zzterm\n", "wm.program.terminal") == "zzterm");
    assert (Ilia.get_x_resource("wm.program.terminal: zz term\n", "wm.program.terminal") == "zz term");
    assert (Ilia.get_x_resource("wm.program.browser: zzweb\n", "wm.program.terminal") == null);
    assert (Ilia.get_x_resource("", "wm.program.terminal") == null);
    assert (Ilia.get_x_resource(null, "wm.program.terminal") == null);

    // Without the property, ~/.Xresources
    string xresources = Path.build_filename(home, ".Xresources");
    try {
        FileUtils.set_contents(xresources, "wm.program.terminal: zzfile\n");
    } catch (FileError e) {
        assert_not_reached ();
    }
    assert (Ilia.get_x_resource(null, "wm.program.terminal") == "zzfile");
    assert (Ilia.get_x_resource("wm.program.browser: zzweb\n", "wm.program.terminal") == null);
    FileUtils.remove(xresources);
    DirUtils.remove(home);
    if (old_home != null)
        Environment.set_variable("HOME", old_home, true);
    else
        Environment.unset_variable("HOME");
}

// The resources in a reply from trawl, by name; nothing from a reply of another type
public void test_trawl_resources_from_reply() {
    var builder = new VariantBuilder(new VariantType("a{ss}"));
    builder.add("{ss}", "wm.program.terminal", "zzterm");
    builder.add("{ss}", " wm.font ", "Sans 9");
    var resources = Ilia.trawl_resources_from_reply(new Variant("(v)", builder.end()));
    assert (resources.lookup("wm.program.terminal") == "zzterm");
    assert (resources.lookup("wm.font") == "Sans 9");
    assert (resources.size() == 2);

    assert (Ilia.trawl_resources_from_reply(new Variant("(v)", new Variant.string("x"))).size() == 0);
}

// The program a command line runs, which names its scope: the base name of the first word
public void test_command_program() {
    try {
        assert (Ilia.get_command_program("htop -d 5") == "htop");
        assert (Ilia.get_command_program(Shell.quote("/usr/local/bin/zz'q x") + " a") == "zz'q x");
        assert (Ilia.get_command_program("  'two words' $HOME") == "two words");
    } catch (ShellError e) {
        assert_not_reached ();
    }
    try {
        Ilia.get_command_program("   ");
        assert_not_reached ();
    } catch (ShellError e) {
    }
}

// Ctrl+w, Ctrl+b, Ctrl+C and Ctrl+X work in characters, as the entry does, also after non-ASCII text
public void test_word_motion() {
    // Before: "café bar" Ctrl+0 Ctrl+w went to byte 5, inside "bar"
    assert (Ilia.next_word_start("café bar", 0) == 5);
    assert (Ilia.next_word_start("ab cd", 0) == 3);
    assert (Ilia.next_word_start("ab cd", 3) == 5);
    assert (Ilia.next_word_start("ab, cd", 1) == 4);
    assert (Ilia.next_word_start("日本語 テスト", 0) == 4);
    assert (Ilia.next_word_start("", 0) == 0);

    // Back to the start of the previous word
    assert (Ilia.previous_word_start("über café bar", 13) == 5);
    assert (Ilia.previous_word_start("ab cd ef", 8) == 3);
    assert (Ilia.previous_word_start("ab cd ef", 6) == 3);
    assert (Ilia.previous_word_start("ab cd", 2) == 0);
    assert (Ilia.previous_word_start("日本語 テスト 終わり", 11) == 4);
    assert (Ilia.previous_word_start("", 0) == 0);

    // Selected text by character positions
    assert (Ilia.substring_chars("café bar", 3, 6) == "é b");
    assert (Ilia.substring_chars("café bar", 5, 8) == "bar");
    assert (Ilia.substring_chars("café", 0, 4) == "café");
}

public void test_move_path_to() {
    var path = new Gtk.TreePath.first();

    // Forward and back among the rows of a list
    Ilia.move_path_to(path, new Gtk.TreePath.from_string("2"));
    assert (path.to_string() == "2");
    Ilia.move_path_to(path, new Gtk.TreePath.from_string("1"));
    assert (path.to_string() == "1");
    Ilia.move_path_to(path, new Gtk.TreePath.first());
    assert (path.to_string() == "0");

    // Already there
    Ilia.move_path_to(path, new Gtk.TreePath.first());
    assert (path.to_string() == "0");

    // Into the children of a row and out again
    Ilia.move_path_to(path, new Gtk.TreePath.from_string("2:1"));
    assert (path.to_string() == "2:1");
    Ilia.move_path_to(path, new Gtk.TreePath.from_string("3"));
    assert (path.to_string() == "3");
}

// The row next to row in direction, as adjacent_row() finds it, or "none"
private string adjacent_row_name(Gtk.TreeModel model, string row, int direction, Ilia.RowExpanded is_expanded) {
    var next = Ilia.adjacent_row(model, new Gtk.TreePath.from_string(row), direction, is_expanded);
    return next != null ? next.to_string() : "none";
}

// The rows of a tree as a view lists them, with the children of the expanded rows under them
public void test_adjacent_row() {
    var model = new Gtk.TreeStore(1, typeof (string));
    Gtk.TreeIter app, child;
    model.insert_with_values(out app, null, -1, 0, "0");
    model.insert_with_values(out app, null, -1, 0, "1");
    model.insert_with_values(out child, app, -1, 0, "1:0");
    model.insert_with_values(out child, app, -1, 0, "1:1");
    model.insert_with_values(out app, null, -1, 0, "2");
    model.insert_with_values(out child, app, -1, 0, "2:0");

    string ? expanded = null;
    Ilia.RowExpanded is_expanded = (row) => row.to_string() == expanded;

    // Nothing expanded: the rows of a list, and the children are skipped
    assert (adjacent_row_name(model, "0", 1, is_expanded) == "1");
    assert (adjacent_row_name(model, "1", 1, is_expanded) == "2");
    assert (adjacent_row_name(model, "2", 1, is_expanded) == "none");
    assert (adjacent_row_name(model, "2", -1, is_expanded) == "1");
    assert (adjacent_row_name(model, "0", -1, is_expanded) == "none");

    // Into the children of the expanded row, through them and out at either end
    expanded = "1";
    assert (adjacent_row_name(model, "0", 1, is_expanded) == "1");
    assert (adjacent_row_name(model, "1", 1, is_expanded) == "1:0");
    assert (adjacent_row_name(model, "1:0", 1, is_expanded) == "1:1");
    assert (adjacent_row_name(model, "1:1", 1, is_expanded) == "2");
    assert (adjacent_row_name(model, "2", -1, is_expanded) == "1:1");
    assert (adjacent_row_name(model, "1:0", -1, is_expanded) == "1");
    assert (adjacent_row_name(model, "1", -1, is_expanded) == "0");

    // The last row may be expanded too
    expanded = "2";
    assert (adjacent_row_name(model, "2", 1, is_expanded) == "2:0");
    assert (adjacent_row_name(model, "2:0", 1, is_expanded) == "none");
}

// After the last row is removed, the path moves to the new last row
public void test_clamp_path_to_rows() {
    var model = new Gtk.ListStore(1, typeof (string));
    Gtk.TreeIter iter;
    var path = new Gtk.TreePath.first();

    // Empty model: nothing to move to
    Ilia.clamp_path_to_rows(path, model);
    assert (path.to_string() == "0");

    model.insert_with_values(null, -1, 0, "first");
    model.insert_with_values(null, -1, 0, "second");
    model.insert_with_values(out iter, -1, 0, "last");

    // Inside the model: unchanged
    Ilia.move_path_to(path, new Gtk.TreePath.from_string("2"));
    Ilia.clamp_path_to_rows(path, model);
    assert (path.to_string() == "2");

    // The last row was removed
    model.remove(ref iter);
    Ilia.clamp_path_to_rows(path, model);
    assert (path.to_string() == "1");
}

// A desktop file belongs to the data directory whose applications folder holds it
public void test_desktop_file_data_dir() {
    string[] dirs = { "/home/u/.local/share", "/home/u/.local/share/flatpak/exports/share", "/usr/local/share/",
                      "/usr/share", "", "/var/lib/flatpak/exports/share" };

    assert (Ilia.desktop_file_data_dir("/usr/share/applications/firefox.desktop", dirs) == "/usr/share");
    // In a subfolder, and with a separator at the end of the listed directory
    assert (Ilia.desktop_file_data_dir("/usr/share/applications/kde4/kate.desktop", dirs) == "/usr/share");
    assert (Ilia.desktop_file_data_dir("/usr/local/share/applications/tool.desktop", dirs) == "/usr/local/share");
    // Nested data directories: the longest one whose applications folder holds the file
    assert (Ilia.desktop_file_data_dir("/home/u/.local/share/applications/a.desktop", dirs) == "/home/u/.local/share");
    assert (Ilia.desktop_file_data_dir("/home/u/.local/share/flatpak/exports/share/applications/org.a.A.desktop", dirs)
            == "/home/u/.local/share/flatpak/exports/share");
    // Not in an applications folder of any of them
    assert (Ilia.desktop_file_data_dir("/usr/share/applications-old/a.desktop", dirs) == null);
    assert (Ilia.desktop_file_data_dir("/opt/app/a.desktop", dirs) == null);
    assert (Ilia.desktop_file_data_dir("/usr/share/applications/a.desktop", new string[] {}) == null);
}

// Places have short names; other directories are shown, with the home folder as ~
public void test_data_dir_label() {
    string user = "/home/u/.local/share";
    string home = "/home/u";

    assert (Ilia.data_dir_label("/usr/share", user, home) == "System");
    assert (Ilia.data_dir_label("/usr/share/", user, home) == "System");
    assert (Ilia.data_dir_label("/usr/local/share", user, home) == "/usr/local");
    assert (Ilia.data_dir_label("/home/u/.local/share", user, home) == "~/.local");
    assert (Ilia.data_dir_label("/var/lib/flatpak/exports/share", user, home) == "Flatpak");
    assert (Ilia.data_dir_label("/home/u/.local/share/flatpak/exports/share", user, home) == "Flatpak (user)");
    assert (Ilia.data_dir_label("/var/lib/snapd/desktop", user, home) == "Snap");
    assert (Ilia.data_dir_label("/opt/suite/share", user, home) == "/opt/suite/share");
    assert (Ilia.data_dir_label("/home/u/.nix-profile/share", user, home) == "~/.nix-profile/share");
    // A user data directory elsewhere is shown as it is
    assert (Ilia.data_dir_label("/home/u/data", "/home/u/data", home) == "~/data");
    assert (Ilia.data_dir_label("/srv/u-data", "/srv/u-data", home) == "/srv/u-data");
    // The user's Flatpak installation follows the user data directory
    assert (Ilia.data_dir_label("/srv/u-data/flatpak/exports/share", "/srv/u-data", home) == "Flatpak (user)");
    assert (Ilia.data_dir_label("/srv/other/flatpak/exports/share", "/srv/u-data", home) == "Flatpak");
    // A home folder that is a prefix of another folder's name does not count
    assert (Ilia.data_dir_label("/home/u2/share", user, home) == "/home/u2/share");
}

// Only apps that share their name with an app from another place show where they come from
public void test_apps_needing_origin() {
    // Unique names: nothing is marked, wherever the apps come from
    var none = Ilia.apps_needing_origin({ "Firefox", "Files", "Terminal" }, { "/usr/share", "/var/lib/flatpak/exports/share", "/usr/share" });
    assert (!none[0] && !none[1] && !none[2]);

    // The same name from two places: both are marked, the others not
    var two = Ilia.apps_needing_origin({ "Firefox", "Files", "Firefox" }, { "/usr/share", "/usr/share", "/var/lib/flatpak/exports/share" });
    assert (two[0] && !two[1] && two[2]);

    // The same name from the same place: a note would not tell them apart
    var same = Ilia.apps_needing_origin({ "Settings", "Settings" }, { "/usr/share", "/usr/share" });
    assert (!same[0] && !same[1]);

    // Three apps of a name, two from one place: all three are marked
    var three = Ilia.apps_needing_origin({ "Editor", "Editor", "Editor" }, { "/usr/share", "/usr/share", "/home/u/.local/share" });
    assert (three[0] && three[1] && three[2]);

    // Names compare as filtering folds them, without the spaces around them
    var folded = Ilia.apps_needing_origin({ "Café", "cafe ", "CAFÉ" }, { "/usr/share", "/var/lib/snapd/desktop", "/usr/share" });
    assert (folded[0] && folded[1] && folded[2]);

    // An app whose origin is not known is never marked, and does not mark the others
    var unknown = Ilia.apps_needing_origin({ "Tool", "Tool", "Kit", "Kit" }, { null, "/usr/share", null, "/usr/share" });
    assert (!unknown[0] && !unknown[1] && !unknown[2] && !unknown[3]);

    assert (Ilia.apps_needing_origin({}, {}).length == 0);
}

// The row shows the name alone, or with the origin in dimmed, smaller text after it
public void test_app_row_markup() {
    assert (Ilia.app_row_markup("Firefox", null) == "Firefox");
    // Names are not markup
    assert (Ilia.app_row_markup("R&D <beta>", null) == "R&amp;D &lt;beta&gt;");
    // The origin is an em space (U+2003) after the name
    assert (Ilia.app_row_markup("Firefox", "Flatpak") == "Firefox <span size=\"smaller\" alpha=\"55%\">Flatpak</span>");
    assert (Ilia.app_row_markup("A&B", "~/<odd>") == "A&amp;B <span size=\"smaller\" alpha=\"55%\">~/&lt;odd&gt;</span>");

    // What Pango shows: the name, and the origin after it
    string text;
    Pango.AttrList attrs;
    try {
        Pango.parse_markup(Ilia.app_row_markup("A&B", "Flatpak (user)"), -1, 0, out attrs, out text, null);
    } catch (GLib.Error e) {
        error("%s", e.message);
    }
    assert (text == "A&B Flatpak (user)");
    try {
        Pango.parse_markup(Ilia.app_row_markup("R&D <beta>", null), -1, 0, out attrs, out text, null);
    } catch (GLib.Error e) {
        error("%s", e.message);
    }
    assert (text == "R&D <beta>");
}

// The history keeps the newest launches: once it is full, the oldest one goes
public void test_append_launch_history() {
    assert (string.joinv(",", Ilia.append_launch_history(null, "a.desktop", 3)) == "a.desktop");
    assert (string.joinv(",", Ilia.append_launch_history({ "a", "b" }, "c", 3)) == "a,b,c");
    assert (string.joinv(",", Ilia.append_launch_history({ "a", "b", "c" }, "d", 3)) == "b,c,d");

    // A stored history longer than the limit is cut to the newest launches (before, it kept its length)
    assert (string.joinv(",", Ilia.append_launch_history({ "a", "b", "c", "d" }, "e", 2)) == "d,e");
    assert (string.joinv(",", Ilia.append_launch_history({ "a", "b", "c", "d", "e" }, "f", 3)) == "d,e,f");

    // As GSettings stores it: a NULL-terminated list
    var newest = Ilia.append_launch_history({ "a", "b", "c" }, "d", 2);
    assert (newest.length == 2 && strv_length(newest) == 2);
}

Ilia.AppMatch ranked_action(string app_id, string app_name, string action_id, string action_name, string ? generic,
                            string keywords, string query, bool fuzzy = false) {
    var app = new Ilia.AppMatch(app_id, app_name, generic, keywords, null);
    var action = new Ilia.AppMatch.for_action(app, action_id, action_name);
    action.rank(Ilia.query_words(query), fuzzy);
    return action;
}

public void test_action_tiers() {
    // One word must occur in the action name and not in the app name, ignoring case and accents
    assert (ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "zzact").tier == Ilia.AppTier.NONE);
    assert (ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "zzact window").tier == Ilia.AppTier.WORD_STARTS);
    assert (ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "WIN").tier == Ilia.AppTier.WORD_STARTS);
    assert (ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "indow").tier == Ilia.AppTier.IN_NAME);
    assert (ranked_action("zz.desktop", "Zzact FR", "new", "Nouvelle fenêtre", null, "", "fenetre").tier == Ilia.AppTier.WORD_STARTS);
    // ilia#173: Debian's rxvt-unicode names its action after the app; words of the app's name alone do not list it
    assert (ranked_action("rxvt-unicode.desktop", "Rxvt Unicode Terminal", "New", "New Rxvt Unicode Terminal", null, "", "term").tier == Ilia.AppTier.NONE);
    assert (ranked_action("rxvt-unicode.desktop", "Rxvt Unicode Terminal", "New", "New Rxvt Unicode Terminal", null, "", "rxvt unicode").tier == Ilia.AppTier.NONE);
    assert (ranked_action("rxvt-unicode.desktop", "Rxvt Unicode Terminal", "New", "New Rxvt Unicode Terminal", null, "", "rxvt new").tier == Ilia.AppTier.WORD_STARTS);
    assert (ranked_action("c.desktop", "Café", "new", "New Café", null, "", "CAFE").tier == Ilia.AppTier.NONE);
    // The text matched is "App: Action", though the row shows only the action, under its
    // app: the app part and the action part both count
    assert (ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "zzact app: new").tier == Ilia.AppTier.PREFIX);
    // The row text without its colon, or the action name alone, is equal; the row text without its colon is a prefix
    assert (ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "zzact app new window").tier == Ilia.AppTier.EXACT);
    assert (ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "new WINDOW").tier == Ilia.AppTier.EXACT);
    assert (ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "zzact app new").tier == Ilia.AppTier.PREFIX);
    assert (ranked_action("zz.desktop", "Zzact App", "priv", "New Private Window", null, "", "zzact app new window").tier == Ilia.AppTier.WORD_STARTS);
    assert (ranked_action("zz.desktop", "Zzact App", "priv", "New Private Window", null, "", "new window").tier == Ilia.AppTier.WORD_STARTS);
    // Not for the app's own row
    assert (ranked_app("zz.desktop", "Zzact: App", null, "", "zzact app").tier == Ilia.AppTier.WORD_STARTS);
    // The app's fields count for the other words
    assert (ranked_action("q.desktop", "Quux", "priv", "New Private Window", "Web Browser", "", "browser private").tier == Ilia.AppTier.IN_GENERIC_NAME);
    assert (ranked_action("s.desktop", "Surf", "priv", "New Private Window", null, "web", "web private").tier == Ilia.AppTier.IN_OTHER_FIELDS);
    // Not through the app's fields alone, and not by subsequence of the action name alone
    assert (ranked_action("q.desktop", "Quux", "priv", "New Private Window", "Web Browser", "", "browser").tier == Ilia.AppTier.NONE);
    assert (ranked_action("z.desktop", "Zzact App", "new", "New Window", null, "", "nwn", true).tier == Ilia.AppTier.NONE);
    // With subsequence matching on, a word that names the action lets the others match by subsequence
    var fuzzy = ranked_action("f.desktop", "Firefox", "priv", "New Private Window", null, "", "ffx private", true);
    assert (fuzzy.tier == Ilia.AppTier.SUBSEQUENCE);
    // Nothing typed: not ranked
    assert (ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "  ").tier == Ilia.AppTier.NONE);
    assert (ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "x").is_action);
    assert (!ranked_app("zz.desktop", "Zzact App", null, "", "x").is_action);
    assert (ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "x").app.id == "zz.desktop");

    // Each action has its own launch count, under <desktop id>#<action id>
    var counts = new GLib.HashTable<string, int>(GLib.str_hash, GLib.str_equal);
    counts.insert("zz.desktop", 9);
    counts.insert("zz.desktop#private", 2);
    var new_window = ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "zzact window");
    var private_window = ranked_action("zz.desktop", "Zzact App", "private", "New Private Window", null, "", "zzact window");
    assert (new_window.id == "zz.desktop#new");
    assert (Ilia.compare_app_matches(private_window, new_window, counts) < 0);
    // Ranked in the same tiers as the apps
    var app = ranked_app("zz.desktop", "Zzact App", null, "", "zzact window");
    assert (app.tier == Ilia.AppTier.NONE);
    var windows_app = ranked_app("w.desktop", "Windows Tool", null, "", "window");
    var action = ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "window");
    assert (Ilia.compare_app_matches(windows_app, action, counts) < 0);
}

// After a colon every word must occur in the action name: not in the app's fields, and not by subsequence
public void test_names_action_with() {
    var action = ranked_action("f.desktop", "Firefox", "priv", "New Private Window", "Web Browser", "private", "");
    assert (action.names_action_with(Ilia.query_words("")));
    assert (action.names_action_with(Ilia.query_words("private")));
    assert (action.names_action_with(Ilia.query_words("WINDOW new  window")));
    assert (!action.names_action_with(Ilia.query_words("private absent")));
    assert (!action.names_action_with(Ilia.query_words("firefox")));
    assert (!action.names_action_with(Ilia.query_words("browser")));
    assert (!action.names_action_with(Ilia.query_words("prvt")));
    assert (ranked_action("c.desktop", "Café", "resume", "Résumé", null, "", "").names_action_with(Ilia.query_words("RESUME")));
    assert (ranked_action("n.desktop", "Notes", "recent", "Open: Recent", null, "", "").names_action_with(Ilia.query_words("open:")));
    // Not for the row of an app
    assert (!ranked_app("f.desktop", "Firefox", null, "", "").names_action_with(Ilia.query_words("")));
}

public void test_split_action_query() {
    string[] program_words, action_words;
    assert (!Ilia.split_action_query("firefox private", out program_words, out action_words));
    assert (program_words.length == 0 && action_words.length == 0);

    assert (Ilia.split_action_query("  Term  :  New  ", out program_words, out action_words));
    assert (string.joinv(",", program_words) == "term");
    assert (string.joinv(",", action_words) == "new");

    // Further colons belong to the action part, as typed
    assert (Ilia.split_action_query("notes:open: recent", out program_words, out action_words));
    assert (string.joinv(",", program_words) == "notes");
    assert (string.joinv(",", action_words) == "open:,recent");
    assert (Ilia.split_action_query("term::", out program_words, out action_words));
    assert (string.joinv(",", action_words) == ":");

    // Either part may be empty
    assert (Ilia.split_action_query(":", out program_words, out action_words));
    assert (program_words.length == 0 && action_words.length == 0);
    assert (Ilia.split_action_query("web browser:", out program_words, out action_words));
    assert (string.joinv(",", program_words) == "web,browser");
    assert (action_words.length == 0);
}

// ilia#179: every action row shows the same symbolic icon instead of its app's icon
// True if a file of the icon, in any size or format, is in dir or under it
private bool has_icon_file(string dir, string icon_name) {
    try {
        var listing = Dir.open(dir);
        unowned string ? name;
        while ((name = listing.read_name()) != null) {
            string child = Path.build_filename(dir, name);
            if (FileUtils.test(child, FileTest.IS_DIR) && !FileUtils.test(child, FileTest.IS_SYMLINK)) {
                if (has_icon_file(child, icon_name))
                    return true;
            } else if (name.has_prefix(icon_name + ".")) {
                return true;
            }
        }
    } catch (FileError e) {
    }
    return false;
}

public void test_desktop_action_icon() {
    var icon = Ilia.desktop_action_icon() as ThemedIcon;
    assert (icon != null);
    // The names in order, then the non-symbolic forms GIO adds (get_names() would warn in the
    // generated C: the binding drops the const)
    assert (icon.to_string().has_prefix(". GThemedIcon media-playback-start-symbolic system-run-symbolic"));

    // Adwaita, which GTK falls back to from any theme, ships the first: an SVG, or in older
    // releases also .symbolic.png files
    string adwaita = "/usr/share/icons/Adwaita";
    if (!FileUtils.test(adwaita + "/index.theme", FileTest.EXISTS)) {
        Test.skip("Adwaita is not installed");
        return;
    }
    assert (has_icon_file(adwaita, "media-playback-start-symbolic"));

    // GTK finds it there as a symbolic icon. A build environment without an SVG pixbuf
    // loader, where GTK skips SVG icons, may find none.
    var theme = new Gtk.IconTheme();
    theme.prepend_search_path("/usr/share/icons");
    theme.set_custom_theme("Adwaita");
    var info = theme.lookup_by_gicon(icon, 16, 0);
    if (info != null) {
        assert (info.get_filename().has_prefix(adwaita + "/"));
        assert (Path.get_basename(info.get_filename()).has_prefix("media-playback-start-symbolic."));
        assert (info.is_symbolic());
    }
}

public void test_launch_history_key() {
    assert (Ilia.launch_history_key("org.example.App.desktop", null) == "org.example.App.desktop");
    assert (Ilia.launch_history_key("org.example.App.desktop", "new-window") == "org.example.App.desktop#new-window");
}

public void test_favorite_lists() {
    string[] stored = { "b.desktop", "gone.desktop", "a.desktop", "b.desktop", "c.desktop" };

    // Each id once, at its first place; ids of apps that are not shown stay
    assert (string.joinv(",", Ilia.unique_favorites(stored)) == "b.desktop,gone.desktop,a.desktop,c.desktop");
    var ranks = Ilia.rank_favorites(stored);
    assert (ranks.get("b.desktop") == 0 && ranks.get("a.desktop") == 2 && ranks.get("c.desktop") == 4);
    assert (!ranks.contains("d.desktop"));

    // Pinning adds the id at the end; unpinning takes out every entry of it
    assert (string.joinv(",", Ilia.toggle_favorite(stored, "d.desktop")) == "b.desktop,gone.desktop,a.desktop,c.desktop,d.desktop");
    assert (string.joinv(",", Ilia.toggle_favorite(stored, "b.desktop")) == "gone.desktop,a.desktop,c.desktop");
    assert (string.joinv(",", Ilia.toggle_favorite(new string[] {}, "a.desktop")) == "a.desktop");
    assert (Ilia.toggle_favorite({ "a.desktop", "a.desktop" }, "a.desktop").length == 0);
}

public void test_compare_favorites() {
    // Stored as z, code, firefox: favourites go by name all the same
    var ranks = Ilia.rank_favorites({ "z.desktop", "code.desktop", "firefox.desktop" });
    assert (Ilia.compare_favorites("code.desktop", "code editor", "other.desktop", "a tool", ranks) < 0);
    assert (Ilia.compare_favorites("other.desktop", "a tool", "code.desktop", "code editor", ranks) > 0);
    assert (Ilia.compare_favorites("z.desktop", "zone", "code.desktop", "code editor", ranks) > 0);
    assert (Ilia.compare_favorites("code.desktop", "code editor", "z.desktop", "zone", ranks) < 0);
    // The same name: by desktop id
    assert (Ilia.compare_favorites("z.desktop", "firefox", "firefox.desktop", "firefox", ranks) > 0);
    assert (Ilia.compare_favorites("code.desktop", "code editor", "code.desktop", "code editor", ranks) == 0);
    assert (Ilia.compare_favorites("a.desktop", "a", "b.desktop", "b", ranks) == 0);

    var counts = new GLib.HashTable<string, int>(GLib.str_hash, GLib.str_equal);
    counts.insert("codec.desktop", 5);
    var code = ranked_app("code.desktop", "Code Editor", null, "", "co");
    var codec = ranked_app("codec.desktop", "Codec Tool", null, "", "co");
    var z = ranked_app("z.desktop", "Copy Zone", null, "", "co");
    // Inside a tier favourites come first, by name, whatever the launches and the stored order
    assert (Ilia.compare_app_matches(code, codec, counts) > 0);
    assert (Ilia.compare_app_matches(code, codec, counts, ranks) < 0);
    assert (Ilia.compare_app_matches(code, z, counts, ranks) < 0);
    assert (Ilia.compare_app_matches(z, codec, counts, ranks) < 0);
    // The tiers come first: a favourite matched through a keyword stays after a name match
    var firefox = ranked_app("firefox.desktop", "Firefox", null, "code", "code");
    var barcode = ranked_app("barcode.desktop", "Barcode Reader", null, "", "code");
    assert (Ilia.compare_app_matches(firefox, barcode, counts, ranks) > 0);
    // Subsequence matches too: a favourite before a shorter span
    var short_span = ranked_app("short.desktop", "Ffax Tool", null, "", "ffx", true);
    var long_span = ranked_app("firefox.desktop", "Firefox", null, "", "ffx", true);
    assert (Ilia.compare_app_matches(long_span, short_span, counts, ranks) < 0);
    // An action listed for the filter ranks as a favourite when its app is one
    var fav_ranks = Ilia.rank_favorites({ "zz.desktop" });
    counts.insert("w.desktop", 5);
    var action = ranked_action("zz.desktop", "Zzact App", "new", "New Window", null, "", "window");
    var big_window = ranked_app("w.desktop", "Big Window", null, "", "window");
    assert (action.tier == big_window.tier);
    assert (Ilia.compare_app_matches(action, big_window, counts) > 0);
    assert (Ilia.compare_app_matches(action, big_window, counts, fav_ranks) < 0);
}

public void test_next_free_workspace_number() {
    assert (Ilia.next_free_workspace_number(new int[] {}) == 1);
    // Workspaces whose names start with no number have -1
    assert (Ilia.next_free_workspace_number({ 1, 2, -1 }) == 3);
    assert (Ilia.next_free_workspace_number({ 2, 2, 3 }) == 1);
    assert (Ilia.next_free_workspace_number({ 3, 1 }) == 2);
    assert (Ilia.next_free_workspace_number({ 1, 2, 3, 4, 5, 6, 7, 8, 9 }) == 10);
}

public void test_workspace_names() {
    assert (Ilia.workspace_name_resource(3) == "wm.workspace.03.name");
    assert (Ilia.workspace_name_resource(10) == "wm.workspace.10.name");
    assert (Ilia.workspace_name_resource(123) == "wm.workspace.123.name");

    // i3 takes escapes inside double quotes; sway keeps them, so it gets single quotes
    assert (Ilia.quote_workspace_name("3: web", "i3") == "\"3: web\"");
    assert (Ilia.quote_workspace_name("3: say \"hi\"", "i3") == "\"3: say \\\"hi\\\"\"");
    assert (Ilia.quote_workspace_name("3: a\\b", "i3") == "\"3: a\\\\b\"");
    assert (Ilia.quote_workspace_name("3: it's", "sway") == "\"3: it's\"");
    assert (Ilia.quote_workspace_name("3: say \"hi\"", "sway") == "'3: say \"hi\"'");
}

public void test_lookup_x_resource() {
    string database = "wm.workspace.03.name:\t3: Web \"main\"\n*workspace.04.name:\t4\\\\x\nwm.workspace.05.name:\n";
    assert (Ilia.lookup_x_resource(database, "wm.workspace.03.name") == "3: Web \"main\"");
    // Loose bindings and escapes work as Xlib reads them
    assert (Ilia.lookup_x_resource(database, "wm.workspace.04.name") == "4\\x");
    assert (Ilia.lookup_x_resource(database, "wm.workspace.05.name") == "");
    assert (Ilia.lookup_x_resource(database, "wm.workspace.06.name") == null);
    assert (Ilia.lookup_x_resource(null, "wm.workspace.03.name") == null);
}

public int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/test_systemd_escape", test_systemd_escape);
    Test.add_func ("/test_is_enter_key", test_is_enter_key);
    Test.add_func ("/test_is_super_key", test_is_super_key);
    Test.add_func ("/test_is_sleep_or_lock_signal", test_is_sleep_or_lock_signal);
    Test.add_func ("/test_matches_all_words", test_matches_all_words);
    Test.add_func ("/test_fold_text", test_fold_text);
    Test.add_func ("/test_subsequence", test_subsequence);
    Test.add_func ("/test_app_tiers", test_app_tiers);
    Test.add_func ("/test_app_fields", test_app_fields);
    Test.add_func ("/test_is_hidden_app", test_is_hidden_app);
    Test.add_func ("/test_word_motion", test_word_motion);
    Test.add_func ("/test_compare_desktop_apps", test_compare_desktop_apps);
    Test.add_func ("/test_desktop_app_search_text", test_desktop_app_search_text);
    Test.add_func ("/test_build_command_line", test_build_command_line);
    Test.add_func ("/test_command_program", test_command_program);
    Test.add_func ("/test_trawl_resources_from_reply", test_trawl_resources_from_reply);
    Test.add_func ("/test_hold_terminal_runs_words", test_hold_terminal_runs_words);
    Test.add_func ("/test_x_resource", test_x_resource);
    Test.add_func ("/test_command_dirs", test_command_dirs);
    Test.add_func ("/test_move_path_to", test_move_path_to);
    Test.add_func ("/test_adjacent_row", test_adjacent_row);
    Test.add_func ("/test_clamp_path_to_rows", test_clamp_path_to_rows);
    Test.add_func ("/test_desktop_file_data_dir", test_desktop_file_data_dir);
    Test.add_func ("/test_data_dir_label", test_data_dir_label);
    Test.add_func ("/test_apps_needing_origin", test_apps_needing_origin);
    Test.add_func ("/test_app_row_markup", test_app_row_markup);
    Test.add_func ("/test_append_launch_history", test_append_launch_history);
    Test.add_func ("/test_action_tiers", test_action_tiers);
    Test.add_func ("/test_names_action_with", test_names_action_with);
    Test.add_func ("/test_split_action_query", test_split_action_query);
    Test.add_func ("/test_desktop_action_icon", test_desktop_action_icon);
    Test.add_func ("/test_launch_history_key", test_launch_history_key);
    Test.add_func ("/test_favorite_lists", test_favorite_lists);
    Test.add_func ("/test_compare_favorites", test_compare_favorites);
    Test.add_func ("/test_next_free_workspace_number", test_next_free_workspace_number);
    Test.add_func ("/test_workspace_names", test_workspace_names);
    Test.add_func ("/test_lookup_x_resource", test_lookup_x_resource);

    return Test.run ();
}