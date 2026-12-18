using GLib;

// Tests for what the add-application form shows while the program is typed: the verdict
// on the program and its reason, the completion of program names and paths, and the name
// and file name filled in from the program. PATH holds two fake program directories.

string fixture_dir;
string bin_dir;
string other_bin_dir;

void write_file(string path, string contents, int mode) {
    try {
        FileUtils.set_contents(path, contents);
    } catch (FileError e) {
        error("%s", e.message);
    }
    FileUtils.chmod(path, mode);
}

void setup_fixtures() {
    try {
        fixture_dir = DirUtils.make_tmp("ilia-add-app-test-XXXXXX");
    } catch (FileError e) {
        error("%s", e.message);
    }
    bin_dir = Path.build_filename(fixture_dir, "bin");
    other_bin_dir = Path.build_filename(fixture_dir, "other bin");
    DirUtils.create(bin_dir, 0755);
    DirUtils.create(other_bin_dir, 0755);
    write_file(Path.build_filename(bin_dir, "note-taker"), "#!/bin/sh\n", 0755);
    write_file(Path.build_filename(bin_dir, "notes"), "#!/bin/sh\n", 0755);
    write_file(Path.build_filename(bin_dir, "plain"), "data\n", 0644);
    DirUtils.create(Path.build_filename(bin_dir, "folder"), 0755);
    // A second copy of notes, and programs only found in the second directory
    write_file(Path.build_filename(other_bin_dir, "notes"), "#!/bin/sh\n", 0755);
    write_file(Path.build_filename(other_bin_dir, "notepad"), "#!/bin/sh\n", 0755);
    FileUtils.symlink(Path.build_filename(fixture_dir, "missing"), Path.build_filename(bin_dir, "dangling"));

    // In the home directory: a folder with a space, programs, hidden entries, a data file
    var tools = Path.build_filename(fixture_dir, "My Tools");
    DirUtils.create(tools, 0755);
    write_file(Path.build_filename(tools, "sync_photos.sh"), "#!/bin/sh\n", 0755);
    write_file(Path.build_filename(tools, "sync-music"), "#!/bin/sh\n", 0755);
    write_file(Path.build_filename(tools, "syncing.txt"), "notes\n", 0644);
    write_file(Path.build_filename(tools, ".sync-hidden"), "#!/bin/sh\n", 0755);
    DirUtils.create(Path.build_filename(tools, "sync-old"), 0755);

    Environment.set_variable("HOME", fixture_dir, true);
    Environment.set_variable("PATH", bin_dir + ":" + other_bin_dir + "::" + Path.build_filename(fixture_dir, "absent"), true);
}

void assert_check(string command, Ilia.ProgramState state, string message, string program, string ? resolved) {
    var check = Ilia.ProgramCheck.check(command);
    if (check.state != state || check.message != message || check.program != program || check.resolved_path != resolved)
        error("%s: got %d \"%s\" \"%s\" %s", command, (int) check.state, check.message, check.program, check.resolved_path ?? "(null)");
}

void assert_strings(string[] actual, string[] expected) {
    var joined_actual = string.joinv("|", actual);
    var joined_expected = string.joinv("|", expected);
    if (joined_actual != joined_expected || actual.length != expected.length)
        error("got \"%s\", expected \"%s\"", joined_actual, joined_expected);
}

public void test_check_program() {
    // Nothing typed is not an error yet
    assert_check("", Ilia.ProgramState.EMPTY, "", "", null);
    assert_check("  \t ", Ilia.ProgramState.EMPTY, "", "", null);

    // Found: on PATH (the first directory that has it), by absolute path, under ~/
    var note_taker = Path.build_filename(bin_dir, "note-taker");
    assert_check("note-taker --new", Ilia.ProgramState.OK, "Found on PATH: " + note_taker, "note-taker", note_taker);
    var notes = Path.build_filename(bin_dir, "notes");
    assert_check("notes", Ilia.ProgramState.OK, "Found on PATH: " + notes, "notes", notes);
    var notepad = Path.build_filename(other_bin_dir, "notepad");
    assert_check("  notepad", Ilia.ProgramState.OK, "Found on PATH: " + notepad, "notepad", notepad);
    assert_check(note_taker, Ilia.ProgramState.OK, "Runs " + note_taker, note_taker, note_taker);
    var sync = Path.build_filename(fixture_dir, "My Tools", "sync_photos.sh");
    assert_check("~/My\\ Tools/sync_photos.sh --all", Ilia.ProgramState.OK, "Runs " + sync, sync, sync);
    assert_check("\"~/My Tools/sync_photos.sh\"", Ilia.ProgramState.OK, "Runs " + sync, sync, sync);

    // Refused, with the reason
    assert_check("notetakr", Ilia.ProgramState.INVALID, "No program named notetakr was found on PATH.", "notetakr", null);
    var plain = Path.build_filename(bin_dir, "plain");
    assert_check("plain", Ilia.ProgramState.INVALID, plain + " is not executable (chmod +x makes it so).", "plain", null);
    assert_check(plain, Ilia.ProgramState.INVALID, plain + " is not executable (chmod +x makes it so).", plain, null);
    var folder = Path.build_filename(bin_dir, "folder");
    assert_check("folder", Ilia.ProgramState.INVALID, folder + " is a folder, not a program.", "folder", null);
    assert_check(bin_dir, Ilia.ProgramState.INVALID, bin_dir + " is a folder, not a program.", bin_dir, null);
    var dangling = Path.build_filename(bin_dir, "dangling");
    assert_check(dangling, Ilia.ProgramState.INVALID, dangling + " is a link to a file that does not exist.", dangling, null);
    assert_check("dangling", Ilia.ProgramState.INVALID, dangling + " is a link to a file that does not exist.", "dangling", null);
    assert_check("/nonexistent/tool", Ilia.ProgramState.INVALID, "There is no file /nonexistent/tool.", "/nonexistent/tool", null);
    assert_check("~/nothing", Ilia.ProgramState.INVALID, "There is no file ~/nothing.", Path.build_filename(fixture_dir, "nothing"), null);
    assert_check("bin/notes", Ilia.ProgramState.INVALID, "bin/notes is a relative path: start it with / or ~/.", "bin/notes", null);
    assert_check("/dev/null", Ilia.ProgramState.INVALID, "/dev/null is not a regular file.", "/dev/null", null);
    // The splitter's own message for a quote that is not closed
    assert_check("'notes", Ilia.ProgramState.INVALID, "The command has a single quote that is not closed.", "", null);
    assert_check("\"\" --x", Ilia.ProgramState.INVALID, "The command has no program.", "", null);

    // The verdict is always the one save() would give
    foreach (var command in new string[] { "notes", "notetakr", "plain", "folder", bin_dir, "~/My\\ Tools/sync-music",
                                           "~/My Tools/sync-music", "bin/notes", "/dev/null", "dangling" }) {
        bool accepted = true;
        try {
            var words = Ilia.NewDesktopEntry.split_command_line(command);
            Ilia.NewDesktopEntry.resolve_program(words[0]);
        } catch (Ilia.NewDesktopEntryError e) {
            accepted = false;
        }
        assert ((Ilia.ProgramCheck.check(command).state == Ilia.ProgramState.OK) == accepted);
    }
}

public void test_name_from_program() {
    assert (Ilia.ProgramCheck.name_from_program("note-taker") == "Note Taker");
    assert (Ilia.ProgramCheck.name_from_program("/opt/tools/sync_photos.sh") == "Sync Photos");
    assert (Ilia.ProgramCheck.name_from_program("gimp") == "Gimp");
    assert (Ilia.ProgramCheck.name_from_program("VSCode") == "VSCode");
    assert (Ilia.ProgramCheck.name_from_program("/apps/Obsidian.AppImage") == "Obsidian");
    assert (Ilia.ProgramCheck.name_from_program("my--tool_") == "My Tool");
    assert (Ilia.ProgramCheck.name_from_program("éditeur-de-texte") == "Éditeur De Texte");
    // An extension alone is the name
    assert (Ilia.ProgramCheck.name_from_program(".sh") == ".sh");
    assert (Ilia.ProgramCheck.name_from_program("") == "");
}

public void test_free_desktop_id() {
    var taken = new GenericSet<string>(str_hash, str_equal);
    assert (Ilia.ProgramCheck.free_desktop_id("Note Taker", taken) == "note-taker.desktop");
    taken.add("note-taker.desktop");
    taken.add("note-taker-2.desktop");
    assert (Ilia.ProgramCheck.free_desktop_id("  Note Taker ", taken) == "note-taker-3.desktop");
    assert (Ilia.ProgramCheck.free_desktop_id("!!!", taken) == "app.desktop");
}

public void test_completable_word() {
    assert (Ilia.ProgramCompletion.completable_word("") == "");
    assert (Ilia.ProgramCompletion.completable_word("not") == "not");
    assert (Ilia.ProgramCompletion.completable_word("  not") == "not");
    // Arguments are not completed
    assert (Ilia.ProgramCompletion.completable_word("notes ") == null);
    assert (Ilia.ProgramCompletion.completable_word("notes --new") == null);
    // Quoting and escapes are read as the splitter reads them, an open quote included
    assert (Ilia.ProgramCompletion.completable_word("~/My\\ To") == "~/My To");
    assert (Ilia.ProgramCompletion.completable_word("'~/My To") == "~/My To");
    assert (Ilia.ProgramCompletion.completable_word("\"/a \\\"b\\\\") == "/a \"b\\");
    assert (Ilia.ProgramCompletion.completable_word("a'b c'd") == "ab cd");
}

public void test_escape_and_replace() {
    assert (Ilia.ProgramCompletion.escape_word("notes") == "notes");
    assert (Ilia.ProgramCompletion.escape_word("~/My Tools/x") == "~/My\\ Tools/x");
    assert (Ilia.ProgramCompletion.escape_word("it's \"q\"\\") == "it\\'s\\ \\\"q\\\"\\\\");
    assert (Ilia.ProgramCompletion.escape_word("a\nb'c") == "'a\nb'\\''c'");
    assert (Ilia.ProgramCompletion.escape_word("café") == "café");
    // What escape_word() gives reads back as the same word
    foreach (var word in new string[] { "~/My Tools/x", "it's \"q\"\\", "a\nb'c", "tab\there" }) {
        try {
            var words = Ilia.NewDesktopEntry.split_command_line(Ilia.ProgramCompletion.escape_word(word));
            assert (words.length == 1 && words[0] == word);
        } catch (Ilia.NewDesktopEntryError e) {
            error("%s", e.message);
        }
    }

    assert (Ilia.ProgramCompletion.replace_program("", "/opt/x") == "/opt/x");
    assert (Ilia.ProgramCompletion.replace_program("old --new 'a b'", "/opt/My x") == "/opt/My\\ x --new 'a b'");
    assert (Ilia.ProgramCompletion.replace_program("  'old one' -v", "new") == "new -v");
    assert (Ilia.ProgramCompletion.replace_program("old\\ one\t-v", "new") == "new\t-v");
    assert (Ilia.ProgramCompletion.replace_program("\"a\\\"b\" c", "new") == "new c");
}

public void test_complete() {
    var completion = new Ilia.ProgramCompletion();
    // Names on PATH, each once, sorted; not the data file or the folder
    assert_strings(completion.complete("note"), { "note-taker", "notepad", "notes" });
    assert_strings(completion.complete("notes"), { "notes" });
    assert_strings(completion.complete("pl"), {});
    assert_strings(completion.complete("fol"), {});
    assert_strings(completion.complete(""), {});

    // Paths: folders get a /, executables are offered, ~/ stays as typed
    assert_strings(completion.complete("~"), { "~/" });
    assert_strings(completion.complete("~/My"), { "~/My Tools/" });
    assert_strings(completion.complete("~/My Tools/sync"), { "~/My Tools/sync-music", "~/My Tools/sync-old/", "~/My Tools/sync_photos.sh" });
    // Hidden entries only when asked for
    assert_strings(completion.complete("~/My Tools/.s"), { "~/My Tools/.sync-hidden" });
    var absolute = Path.build_filename(fixture_dir, "My Tools", "sync_");
    assert_strings(completion.complete(absolute), { absolute + "photos.sh" });
    // A relative path or a folder that cannot be read gives nothing
    assert_strings(completion.complete("My Tools/sync"), {});
    assert_strings(completion.complete("/nonexistent/x"), {});

    assert (Ilia.ProgramCompletion.common_prefix({ "note-taker", "notepad", "notes" }) == "note");
    assert (Ilia.ProgramCompletion.common_prefix({ "~/My Tools/sync-music", "~/My Tools/sync-old/" }) == "~/My Tools/sync-");
    assert (Ilia.ProgramCompletion.common_prefix({ "only" }) == "only");
    assert (Ilia.ProgramCompletion.common_prefix({}) == "");
    // Never half a character
    assert (Ilia.ProgramCompletion.common_prefix({ "café", "cafè" }) == "caf");
}

public void test_read_path_programs() {
    var programs = Ilia.ProgramCompletion.read_path_programs(bin_dir + ":" + other_bin_dir + ":" + bin_dir + "::/nonexistent");
    assert_strings(programs, { "note-taker", "notepad", "notes" });
    assert_strings(Ilia.ProgramCompletion.read_path_programs(""), {});
}

// Remove a fixture directory and everything in it; links are removed, not followed
void remove_tree(string path) {
    if (FileUtils.test(path, FileTest.IS_DIR) && !FileUtils.test(path, FileTest.IS_SYMLINK)) {
        try {
            var dir = Dir.open(path);
            unowned string ? entry;
            while ((entry = dir.read_name()) != null)
                remove_tree(Path.build_filename(path, entry));
        } catch (FileError e) {
            warning("%s", e.message);
        }
        DirUtils.remove(path);
    } else {
        FileUtils.unlink(path);
    }
}

public static int main(string[] args) {
    setup_fixtures();
    Test.init(ref args);

    Test.add_func("/add_app/check_program", test_check_program);
    Test.add_func("/add_app/name_from_program", test_name_from_program);
    Test.add_func("/add_app/free_desktop_id", test_free_desktop_id);
    Test.add_func("/add_app/completable_word", test_completable_word);
    Test.add_func("/add_app/escape_and_replace", test_escape_and_replace);
    Test.add_func("/add_app/complete", test_complete);
    Test.add_func("/add_app/read_path_programs", test_read_path_programs);

    int result = Test.run();
    remove_tree(fixture_dir);
    return result;
}
