namespace Ilia {
    /**
     * What the add-application form says about the command typed so far
     */
    public enum ProgramState {
        // Nothing typed yet
        EMPTY,
        // The program is found: the entry can be added
        OK,
        // The command or its program is wrong; message says why
        INVALID
    }

    /**
     * The result of check_program(): whether the command's program is accepted, the reason
     * when it is not, and the file that would run when it is
     */
    public class ProgramCheck : GLib.Object {
        public ProgramState state { get; private set; }
        // One sentence for the form: the file that runs, or why the command is refused
        public string message { get; private set; }
        // The first word of the command, unquoted, with ~/ expanded; "" if there is none
        public string program { get; private set; }
        // The file that runs, for an accepted command
        public string ? resolved_path { get; private set; }

        private ProgramCheck(ProgramState state, string message, string program, string ? resolved_path) {
            this.state = state;
            this.message = message;
            this.program = program;
            this.resolved_path = resolved_path;
        }

        /**
         * Check a command as the form's Program field holds it
         *
         * The verdict is NewDesktopEntry's: a command is accepted exactly when
         * split_command_line() and resolve_program() accept it, so the form never offers to add
         * an entry that save() refuses. A refusal is then explained more closely than those
         * functions do: a missing file, a folder, a file that is not executable, a broken link.
         */
        public static ProgramCheck check(string command_line) {
            if (command_line.strip().length == 0)
                return new ProgramCheck(ProgramState.EMPTY, "", "", null);

            string[] words;
            try {
                words = NewDesktopEntry.split_command_line(command_line);
            } catch (NewDesktopEntryError e) {
                return new ProgramCheck(ProgramState.INVALID, e.message, "", null);
            }

            var word = words[0];
            var program = expand_home(word);
            try {
                var resolved = NewDesktopEntry.resolve_program(word);
                if (resolved.contains("/"))
                    return new ProgramCheck(ProgramState.OK, "Runs %s".printf(resolved), program, resolved);
                var found = find_in_path(resolved, true) ?? resolved;
                return new ProgramCheck(ProgramState.OK, "Found on PATH: %s".printf(found), program, found);
            } catch (NewDesktopEntryError e) {
                return new ProgramCheck(ProgramState.INVALID, refusal_reason(word, program), program, null);
            }
        }

        // Why resolve_program() refused word; program is the word with ~/ expanded
        private static string refusal_reason(string word, string program) {
            if (word.length == 0)
                return "The command has no program.";

            if (program.contains("/")) {
                if (!Path.is_absolute(program))
                    return "%s is a relative path: start it with / or ~/.".printf(word);
                return file_reason(word, program) ?? "%s is not an executable file.".printf(word);
            }

            // A file of that name in a PATH directory that is not a program
            var found = find_in_path(program, false);
            if (found != null) {
                var reason = file_reason(found, found);
                if (reason != null)
                    return reason;
            }
            return "No program named %s was found on PATH.".printf(word);
        }

        // Why the file at path cannot be run, shown as name; null if nothing is wrong with it
        private static string ? file_reason(string name, string path) {
            if (!FileUtils.test(path, FileTest.EXISTS)) {
                if (FileUtils.test(path, FileTest.IS_SYMLINK))
                    return "%s is a link to a file that does not exist.".printf(name);
                return "There is no file %s.".printf(name);
            }
            if (FileUtils.test(path, FileTest.IS_DIR))
                return "%s is a folder, not a program.".printf(name);
            if (!FileUtils.test(path, FileTest.IS_REGULAR))
                return "%s is not a regular file.".printf(name);
            if (!FileUtils.test(path, FileTest.IS_EXECUTABLE))
                return "%s is not executable (chmod +x makes it so).".printf(name);
            return null;
        }

        /**
         * The first path name in a $PATH directory: an executable regular file, or with
         * executable false, anything there at all
         */
        public static string ? find_in_path(string name, bool executable) {
            var path_var = Environment.get_variable("PATH") ?? "";
            foreach (unowned string dir in path_var.split(":")) {
                if (dir.length == 0)
                    continue;
                var path = Path.build_filename(dir, name);
                if (executable ? is_executable_file(path) : (FileUtils.test(path, FileTest.EXISTS) || FileUtils.test(path, FileTest.IS_SYMLINK)))
                    return path;
            }
            return null;
        }

        /**
         * A name for the program of a command: its file name without a script or package
         * extension, with - and _ as spaces, and the words that are all lower case capitalized
         *
         * "note-taker" gives "Note Taker", "~/bin/sync_photos.sh" "Sync Photos", "VSCode" itself.
         */
        public static string name_from_program(string program) {
            var base_name = program;
            var slash = base_name.last_index_of_char('/');
            if (slash >= 0)
                base_name = base_name.substring(slash + 1);

            foreach (unowned string extension in new string[] { ".sh", ".py", ".pl", ".rb", ".js", ".AppImage", ".appimage", ".run", ".bin" }) {
                if (base_name.has_suffix(extension) && base_name.length > extension.length) {
                    base_name = base_name.substring(0, base_name.length - extension.length);
                    break;
                }
            }

            string[] words = {};
            foreach (unowned string part in base_name.replace("_", " ").replace("-", " ").split(" ")) {
                if (part.length == 0)
                    continue;
                if (part == part.down())
                    words += part.substring(0, part.index_of_nth_char(1)).up() + part.substring(part.index_of_nth_char(1));
                else
                    words += part;
            }
            return string.joinv(" ", words);
        }

        /**
         * The desktop file id save() would give an entry of this name, when taken holds the
         * ids already in use: the stem of desktop_id_stem() with the first free -2, -3, ...
         */
        public static string free_desktop_id(string name, GenericSet<string> taken) {
            var stem = NewDesktopEntry.desktop_id_stem(name.strip());
            for (int n = 1;; ++n) {
                var id = n == 1 ? stem + ".desktop" : "%s-%d.desktop".printf(stem, n);
                if (!taken.contains(id))
                    return id;
            }
        }

        internal static string expand_home(string word) {
            if (word.has_prefix("~/"))
                return Path.build_filename(home_dir(), word.substring(2));
            return word;
        }

        internal static string home_dir() {
            return Environment.get_variable("HOME") ?? Environment.get_home_dir();
        }

        internal static bool is_executable_file(string path) {
            return FileUtils.test(path, FileTest.IS_REGULAR) && FileUtils.test(path, FileTest.IS_EXECUTABLE);
        }
    }

    /**
     * Completion for the program of the form's Program field: names of programs on $PATH,
     * and for a word with a / or starting with ~/, the folders and programs of its folder
     *
     * Only the program is completed, while it is the one word typed; the arguments are not.
     */
    public class ProgramCompletion : GLib.Object {
        // The programs of $PATH, sorted, read on first use
        private string[] ? path_programs = null;

        /**
         * The word to complete in the text of the Program field: its only word, unquoted,
         * or null when an unquoted blank follows the first word (arguments are being typed).
         * A quote that is not closed yet is allowed.
         */
        public static string ? completable_word(string text) {
            var word = new StringBuilder();
            unowned string chars = text;
            int i = 0;
            unichar c;

            // Blanks before the word
            int start = 0;
            while (chars.get_next_char(ref i, out c) && (c == ' ' || c == '\t'))
                start = i;
            i = start;

            while (chars.get_next_char(ref i, out c)) {
                switch (c) {
                    case ' ':
                    case '\t':
                    case '\n':
                        return null;
                    case '\\':
                        unichar escaped;
                        if (chars.get_next_char(ref i, out escaped))
                            word.append_unichar(escaped);
                        break;
                    case '\'':
                    case '"':
                        unichar quote = c;
                        while (chars.get_next_char(ref i, out c) && c != quote) {
                            if (quote == '"' && c == '\\') {
                                int next = i;
                                unichar escaped;
                                if (chars.get_next_char(ref next, out escaped) && "$`\"\\".index_of_char(escaped) >= 0) {
                                    i = next;
                                    c = escaped;
                                }
                            }
                            word.append_unichar(c);
                        }
                        break;
                    default:
                        word.append_unichar(c);
                        break;
                }
            }
            return word.str;
        }

        /**
         * The text of the Program field with its program replaced: the first word, quoted or
         * not, becomes program (escaped), and the arguments after it stay as they are
         */
        public static string replace_program(string text, string program) {
            unowned string chars = text;
            int i = 0;
            int end = 0;
            unichar c;
            bool in_word = false;
            while (chars.get_next_char(ref i, out c)) {
                if (c == ' ' || c == '\t' || c == '\n') {
                    if (in_word)
                        break;
                    end = i;
                    continue;
                }
                in_word = true;
                if (c == '\\') {
                    chars.get_next_char(ref i, out c);
                } else if (c == '\'' || c == '"') {
                    unichar quote = c;
                    while (chars.get_next_char(ref i, out c) && c != quote) {
                        if (quote == '"' && c == '\\')
                            chars.get_next_char(ref i, out c);
                    }
                }
                end = i;
            }
            return escape_word(program) + text.substring(end);
        }

        /**
         * The word as the Program field should hold it: blanks, quotes and backslashes escaped
         * with a backslash, the way split_command_line() reads them back. A word with a newline
         * is put in single quotes instead.
         */
        public static string escape_word(string word) {
            if (word.contains("\n"))
                return "'" + word.replace("'", "'\\''") + "'";

            var escaped = new StringBuilder();
            unowned string chars = word;
            int i = 0;
            unichar c;
            while (chars.get_next_char(ref i, out c)) {
                if (c < 0x80 && " \t'\"\\".index_of_char((char) c) >= 0)
                    escaped.append_c('\\');
                escaped.append_unichar(c);
            }
            return escaped.str;
        }

        /**
         * What word may be completed to, sorted. For a name, the programs on $PATH that start
         * with it. For a path (with a /, or starting with ~/), the entries of its folder that
         * start with its last part: folders, with a / added, and executable files, written the
         * way the word starts (~/ kept). Hidden entries are offered only when the last part
         * starts with a dot. A relative path is not completed.
         */
        public string[] complete(string word) {
            if (word == "~")
                return { "~/" };
            if (word.has_prefix("~/") || word.contains("/"))
                return complete_path(word);
            if (word.length == 0)
                return {};

            if (path_programs == null)
                path_programs = read_path_programs(Environment.get_variable("PATH") ?? "");
            string[] matches = {};
            foreach (unowned string program in path_programs) {
                if (program.has_prefix(word))
                    matches += program;
            }
            return matches;
        }

        private static string[] complete_path(string word) {
            var slash = word.last_index_of_char('/');
            var folder_part = word.substring(0, slash + 1);
            var prefix = word.substring(slash + 1);
            var folder = ProgramCheck.expand_home(folder_part);
            if (!Path.is_absolute(folder))
                return {};

            string[] matches = {};
            try {
                var dir = Dir.open(folder);
                unowned string ? entry;
                while ((entry = dir.read_name()) != null) {
                    if (!entry.has_prefix(prefix) || (entry.has_prefix(".") && !prefix.has_prefix(".")))
                        continue;
                    var path = Path.build_filename(folder, entry);
                    if (FileUtils.test(path, FileTest.IS_DIR))
                        matches += folder_part + entry + "/";
                    else if (ProgramCheck.is_executable_file(path))
                        matches += folder_part + entry;
                }
            } catch (FileError e) {
                return {};
            }
            sort_strings(ref matches);
            return matches;
        }

        /**
         * The names of the executable files in the directories of a $PATH value, sorted, each once
         */
        public static string[] read_path_programs(string path_var) {
            var seen = new GenericSet<string>(str_hash, str_equal);
            string[] programs = {};
            foreach (unowned string dir_name in path_var.split(":")) {
                if (dir_name.length == 0)
                    continue;
                try {
                    var dir = Dir.open(dir_name);
                    unowned string ? entry;
                    while ((entry = dir.read_name()) != null) {
                        if (seen.contains(entry) || !ProgramCheck.is_executable_file(Path.build_filename(dir_name, entry)))
                            continue;
                        seen.add(entry);
                        programs += entry;
                    }
                } catch (FileError e) {
                    continue;
                }
            }
            sort_strings(ref programs);
            return programs;
        }

        /**
         * The longest text every item starts with; "" for no items
         */
        public static string common_prefix(string[] items) {
            if (items.length == 0)
                return "";
            string prefix = items[0];
            foreach (unowned string item in items) {
                int length = 0;
                while (length < prefix.length && length < item.length && prefix[length] == item[length])
                    ++length;
                // Never end in the middle of a UTF-8 sequence
                while (length > 0 && length < prefix.length && ((uint8) prefix[length] & 0xC0) == 0x80)
                    --length;
                prefix = prefix.substring(0, length);
            }
            return prefix;
        }

        private static void sort_strings(ref string[] items) {
            var list = new GLib.List<string>();
            foreach (unowned string item in items)
                list.append(item);
            list.sort(strcmp);
            string[] sorted = {};
            foreach (unowned string item in list)
                sorted += item;
            items = sorted;
        }
    }
}
