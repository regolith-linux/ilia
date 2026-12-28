using GLib;

// Tests for the icon picker's search: icon names and what the installed apps are for,
// in the order the picker shows them

Ilia.IconSearch make_search() {
    var search = new Ilia.IconSearch();
    search.add_theme_icons({ "accessories-text-editor", "utilities-terminal", "multimedia-audio-player" }, true);
    search.add_theme_icons({ "text-x-generic", "text-editor-symbolic", "accessories-text-editor", "audio-x-generic",
                             "note", "x-office-document", "terminal-old" }, false);
    search.add_app("accessories-text-editor", "Text Editor", "Editor", { "notes", "plain-text" }, "Edit text files");
    search.add_app("utilities-terminal", "Terminal", null, { "shell", "prompt" }, "Use the command line");
    search.add_app("multimedia-audio-player", "Rhythm", "Music Player", { "song" }, "Play and organize your music");
    search.add_app("/opt/zapp/zapp.png", "Zapp", null, {}, "Zap things");
    search.add_app("note", "Note-Taker", null, {}, null);
    // An app without an icon is not searched
    search.add_app("", "Iconless", null, { "notes" }, null);
    return search;
}

string describe(Ilia.IconMatch[] matches) {
    string[] parts = {};
    foreach (var match in matches)
        parts += match.app_name != null ? "%s(%s)".printf(match.icon, match.app_name) : match.icon;
    return string.joinv(" ", parts);
}

void assert_search(Ilia.IconSearch search, string query, string expected, int limit = 50) {
    var actual = describe(search.search(query, limit));
    if (actual != expected)
        error("%s: got \"%s\", expected \"%s\"", query, actual, expected);
}

public void test_search_order() {
    var search = make_search();

    // Nothing typed: the apps' icons, by app name
    assert_search(search, "", "note(Note-Taker) multimedia-audio-player(Rhythm) utilities-terminal(Terminal) "
                  + "accessories-text-editor(Text Editor) /opt/zapp/zapp.png(Zapp)");
    assert_search(search, "  ", "note(Note-Taker) multimedia-audio-player(Rhythm) utilities-terminal(Terminal) "
                  + "accessories-text-editor(Text Editor) /opt/zapp/zapp.png(Zapp)");

    // What an app is for finds its icon: keywords, generic name, comment
    assert_search(search, "notes", "accessories-text-editor(Text Editor)");
    assert_search(search, "music", "multimedia-audio-player(Rhythm)");
    assert_search(search, "COMMAND line", "utilities-terminal(Terminal)");
    // Words start words of the text: "usic" is not "music"
    assert_search(search, "usic", "");

    // The exact name first, then app names, then names starting with the word, then app
    // texts, then names holding the word; the Applications context first within a step
    assert_search(search, "note", "note(Note-Taker) accessories-text-editor(Text Editor)");
    assert_search(search, "text", "accessories-text-editor(Text Editor) text-x-generic");
    assert_search(search, "terminal", "utilities-terminal(Terminal) terminal-old");
    assert_search(search, "editor", "accessories-text-editor(Text Editor)");
    assert_search(search, "audio", "audio-x-generic multimedia-audio-player(Rhythm)");
    assert_search(search, "generic", "text-x-generic audio-x-generic");
    // Words joined by - in an app name are words of their own
    assert_search(search, "taker", "note(Note-Taker)");

    // Every word must match, in any of the places
    assert_search(search, "text editor", "accessories-text-editor(Text Editor)");
    assert_search(search, "text music", "");

    // Symbolic icons are left out; a file icon is found through its app
    assert_search(search, "symbolic", "");
    assert_search(search, "zap", "/opt/zapp/zapp.png(Zapp)");

    // The limit
    assert_search(search, "", "note(Note-Taker) multimedia-audio-player(Rhythm)", 2);
}

public void test_has_icon_and_words() {
    var search = make_search();
    assert (search.has_icon("text-x-generic"));
    assert (search.has_icon("accessories-text-editor"));
    assert (!search.has_icon("text-editor-symbolic"));
    assert (!search.has_icon("missing"));

    var words = Ilia.IconSearch.query_words("  Text,  EDITOR!  x-office ");
    assert (string.joinv("|", words) == "text|editor|x-office");
    assert (Ilia.IconSearch.query_words(" ,; ").length == 0);
}

public static int main(string[] args) {
    Test.init(ref args);

    Test.add_func("/icon_search/order", test_search_order);
    Test.add_func("/icon_search/has_icon_and_words", test_has_icon_and_words);

    return Test.run();
}
