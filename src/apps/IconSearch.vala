namespace Ilia {
    /**
     * An icon found by IconSearch: its name (or a file path) and the installed app that uses
     * it, if any
     */
    public class IconMatch : GLib.Object {
        public string icon { get; construct; }
        public string ? app_name { get; construct; }

        public IconMatch(string icon, string ? app_name) {
            Object(icon: icon, app_name: app_name);
        }
    }

    /**
     * The search behind the add-application form's icon picker
     *
     * It looks for the typed words in the names of the theme's icons and in what the installed
     * apps say they are for (name, generic name, keywords, comment), so "notes" finds the icon of
     * an editor whose keywords say notes. Every word must match, as a part of an icon name or as
     * the start of a word of the app's text, ignoring case. Matches come in this order:
     *
     *  1. the icon named exactly as typed
     *  2. icons of apps whose name matches
     *  3. icons whose name starts with the first word
     *  4. icons of apps whose generic name, keywords or comment match
     *  5. other icons whose name holds the words
     *
     * Within one step, icons of the theme's Applications context go first, then shorter
     * names, then by name. Each icon is listed once, at its first step. With nothing typed, the
     * icons of the installed apps are listed, by app name. Symbolic icons are left out.
     */
    public class IconSearch : GLib.Object {
        private class App {
            public string icon;
            public string name;
            public string name_words;
            public string other_words;
        }

        private App[] apps = {};
        private string[] theme_icons = {};
        private GenericSet<string> application_icons = new GenericSet<string>(str_hash, str_equal);
        private GenericSet<string> known_icons = new GenericSet<string>(str_hash, str_equal);

        /**
         * Add an installed app; icon is its Icon value, a name or a path
         */
        public void add_app(string icon, string name, string ? generic_name, string[] keywords, string ? comment) {
            if (icon.length == 0)
                return;
            var app = new App();
            app.icon = icon;
            app.name = name;
            app.name_words = searchable(name);
            var other = new StringBuilder();
            foreach (unowned string ? part in new string ? [] { generic_name, string.joinv(" ", keywords), comment }) {
                if (part != null)
                    other.append(searchable(part));
            }
            app.other_words = other.str;
            apps += app;
        }

        /**
         * Add icon names of the theme; application_context marks those of its Applications context
         */
        public void add_theme_icons(string[] names, bool application_context) {
            foreach (unowned string name in names) {
                if (name.has_suffix("-symbolic"))
                    continue;
                if (application_context)
                    application_icons.add(name);
                if (known_icons.contains(name))
                    continue;
                known_icons.add(name);
                theme_icons += name;
            }
        }

        /**
         * Whether the theme has an icon of this name
         */
        public bool has_icon(string name) {
            return known_icons.contains(name);
        }

        /**
         * The icons for a query, at most limit of them
         */
        public IconMatch[] search(string query, int limit) {
            var words = query_words(query);
            var results = new Results(limit);

            if (words.length == 0) {
                var sorted = sorted_apps();
                foreach (var app in sorted)
                    results.add(app.icon, app.name);
                return results.matches;
            }

            var typed = query.strip();
            if (!known_icons.contains(typed))
                typed = typed.down();
            if (known_icons.contains(typed))
                results.add(typed, app_using(typed));

            var sorted = sorted_apps();
            foreach (var app in sorted) {
                if (all_words_start(app.name_words, words))
                    results.add(app.icon, app.name);
            }

            string[] starting = {};
            string[] holding = {};
            foreach (unowned string icon in theme_icons) {
                var name = icon.down();
                if (!all_words_within(name, words))
                    continue;
                if (name.has_prefix(words[0]))
                    starting += icon;
                else
                    holding += icon;
            }
            foreach (unowned string icon in sorted_icons(starting))
                results.add(icon, app_using(icon));

            foreach (var app in sorted) {
                if (all_words_start(app.name_words + app.other_words, words))
                    results.add(app.icon, app.name);
            }

            foreach (unowned string icon in sorted_icons(holding))
                results.add(icon, app_using(icon));

            return results.matches;
        }

        // Collects matches, each icon once, up to a limit
        private class Results {
            public IconMatch[] matches = {};
            private GenericSet<string> seen = new GenericSet<string>(str_hash, str_equal);
            private int limit;

            public Results(int limit) {
                this.limit = limit;
            }

            public void add(string icon, string ? app_name) {
                if (matches.length >= limit || seen.contains(icon))
                    return;
                seen.add(icon);
                matches += new IconMatch(icon, app_name);
            }
        }

        // The name of an app that uses icon, the first by name
        private string ? app_using(string icon) {
            string ? found = null;
            foreach (var app in apps) {
                if (app.icon == icon && (found == null || app.name.collate(found) < 0))
                    found = app.name;
            }
            return found;
        }

        private App[] sorted_apps() {
            var list = new GLib.List<App>();
            foreach (var app in apps)
                list.append(app);
            list.sort((a, b) => {
                int by_name = a.name.down().collate(b.name.down());
                return by_name != 0 ? by_name : strcmp(a.icon, b.icon);
            });
            App[] sorted = {};
            foreach (var app in list)
                sorted += app;
            return sorted;
        }

        private string[] sorted_icons(string[] icons) {
            var list = new GLib.List<string>();
            foreach (unowned string icon in icons)
                list.append(icon);
            list.sort_with_data((a, b) => {
                bool a_app = application_icons.contains(a);
                bool b_app = application_icons.contains(b);
                if (a_app != b_app)
                    return a_app ? -1 : 1;
                if (a.length != b.length)
                    return a.length - b.length;
                return strcmp(a, b);
            });
            string[] sorted = {};
            foreach (unowned string icon in list)
                sorted += icon;
            return sorted;
        }

        /**
         * The words of a query, lower case
         */
        public static string[] query_words(string query) {
            string[] words = {};
            foreach (unowned string word in normalized(query).split(" ")) {
                if (word.length > 0)
                    words += word;
            }
            return words;
        }

        // Lower case, with blanks, punctuation and separators as single spaces
        private static string normalized(string text) {
            var result = new StringBuilder();
            unowned string chars = text;
            int i = 0;
            unichar c;
            bool space = false;
            while (chars.get_next_char(ref i, out c)) {
                if (c.isalnum() || c == '-' || c == '_' || c == '.') {
                    if (space && result.len > 0)
                        result.append_c(' ');
                    space = false;
                    result.append_unichar(c.tolower());
                } else {
                    space = true;
                }
            }
            return result.str;
        }

        // The words of an app's text, each word starting after a space; words joined by - or _
        // are also there apart, so that "taker" starts a word of "note-taker"
        private static string searchable(string text) {
            var words = normalized(text);
            var apart = words.replace("-", " ").replace("_", " ");
            return apart == words ? " " + words : " " + words + " " + apart;
        }

        // Every word is a part of text
        private static bool all_words_within(string text, string[] words) {
            foreach (unowned string word in words) {
                if (!text.contains(word))
                    return false;
            }
            return true;
        }

        // Every word starts a word of text, which begins with a space
        private static bool all_words_start(string text, string[] words) {
            foreach (unowned string word in words) {
                if (!text.contains(" " + word))
                    return false;
            }
            return true;
        }
    }
}
