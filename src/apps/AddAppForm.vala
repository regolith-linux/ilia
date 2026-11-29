using Gtk;

namespace Ilia {
    /**
     * The form that adds an application: a new desktop entry in the user's applications directory
     *
     * It is shown inside ilia's window, over the application list, rather than as a
     * dialog window of its own: ilia's window takes the keyboard (a grab on X11, an overlay
     * layer surface on Wayland), and a separate window would end up behind it. For the same
     * reason the file chooser and the icon picker are views that take the form's place, and
     * the program suggestions are drawn over the form rather than in a popup. While the form
     * is shown, the window hands every key to handle_key().
     *
     * Each field has a line under it with a hint, or what is wrong with it. Add stays
     * insensitive until the program is found, there is a name and the icon is usable.
     */
    public class AddAppForm : Gtk.Box {
        // Program suggestions shown at once; the count of the others is shown below them
        private const int MAX_SUGGESTIONS = 6;
        private const int ICON_PREVIEW_SIZE = 32;

        private enum NoteKind {
            HELP,
            OK,
            WARNING,
            ERROR
        }

        // The line under a field: a hint, or a verdict with an icon
        private class FieldNote : Gtk.Box {
            private Gtk.Image image;
            private Gtk.Label label;

            public FieldNote(Gtk.Widget field) {
                Object(orientation: Gtk.Orientation.HORIZONTAL, spacing: 4);
                get_style_context().add_class("add_app_note");
                image = new Gtk.Image();
                image.no_show_all = true;
                label = new Gtk.Label(null);
                label.xalign = 0;
                label.hexpand = true;
                label.ellipsize = Pango.EllipsizeMode.END;
                pack_start(image, false, false, 0);
                pack_start(label, true, true, 0);
                field.get_accessible().add_relationship(Atk.RelationType.DESCRIBED_BY, label.get_accessible());
                // The whole text as a tooltip when it does not fit
                label.size_allocate.connect(() => {
                    label.has_tooltip = label.get_layout().is_ellipsized();
                });
            }

            public string text {
                get { return label.label; }
            }

            public void set_note(NoteKind kind, string text) {
                label.label = text;
                label.tooltip_text = text;
                label.has_tooltip = label.get_layout().is_ellipsized();
                var style = get_style_context();
                foreach (unowned string name in new string[] { "dim-label", "success", "warning", "error" })
                    style.remove_class(name);
                string ? icon_name = null;
                switch (kind) {
                    case NoteKind.HELP:
                        style.add_class("dim-label");
                        break;
                    case NoteKind.OK:
                        style.add_class("success");
                        icon_name = "emblem-ok-symbolic";
                        break;
                    case NoteKind.WARNING:
                        style.add_class("warning");
                        icon_name = "dialog-warning-symbolic";
                        break;
                    case NoteKind.ERROR:
                        style.add_class("error");
                        icon_name = "dialog-error-symbolic";
                        break;
                }
                if (icon_name != null) {
                    image.set_from_icon_name(icon_name, Gtk.IconSize.MENU);
                    image.show();
                } else {
                    image.hide();
                }
            }
        }

        private Gtk.Stack views;

        // The form view
        private Gtk.Box form_view;
        private Gtk.Overlay form_overlay;
        private Gtk.Entry program_entry;
        private Gtk.Button browse_button;
        private FieldNote program_note;
        private Gtk.Entry name_entry;
        private FieldNote name_note;
        private Gtk.Image icon_preview;
        private Gtk.Entry icon_entry;
        private Gtk.Button icon_button;
        private FieldNote icon_note;
        private Gtk.Entry comment_entry;
        private Gtk.Entry keywords_entry;
        private Gtk.CheckButton terminal_check;
        private Gtk.Label error_label;
        private Gtk.Button cancel_button;
        private Gtk.Button add_button;

        // Suggestions for the program, drawn over the form under the Program field
        private Gtk.Frame suggestions;
        private Gtk.ListBox suggestion_list;
        private Gtk.Label suggestions_more;
        // Escape hid them; they come back with the next change to the program
        private bool suggestions_dismissed = false;

        // The file chooser view
        private Gtk.Box file_view;
        private Gtk.FileChooserWidget file_chooser;
        private Gtk.Button file_choose_button;

        // The icon picker view
        private IconPicker icon_picker;

        private ProgramCompletion completion = new ProgramCompletion();
        private ProgramCheck program_check = ProgramCheck.check("");
        private bool icon_usable = true;
        // Built when the icon picker is first opened
        private IconSearch ? icon_search = null;
        // The apps listed on the page, by lower-case name, and their desktop files
        private HashTable<string, string> listed_names = new HashTable<string, string>(str_hash, str_equal);
        private DesktopAppInfo[] listed_apps = {};
        // The desktop file ids in use, for the file name the new entry will get
        private GenericSet<string> taken_ids = new GenericSet<string>(str_hash, str_equal);
        // The name and icon the form filled in from the program; they follow the program until changed
        private string auto_name = "";
        private string auto_icon = "";
        // Add was tried: the fields still missing are marked as errors
        private bool show_errors = false;

        // The form was closed without adding anything
        public signal void cancelled();

        // A new desktop entry was written to path
        public signal void added(string path);

        public AddAppForm() {
            Object(orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            get_style_context().add_class("add_app_form");

            views = new Gtk.Stack();
            views.homogeneous = false;
            views.transition_type = Gtk.StackTransitionType.NONE;
            views.add_named(build_form_view(), "form");
            views.add_named(build_file_view(), "file");
            icon_picker = new IconPicker();
            icon_picker.margin = 6;
            icon_picker.picked.connect(on_icon_picked);
            icon_picker.cancelled.connect(() => show_form(icon_button));
            views.add_named(icon_picker, "icon");
            pack_start(views, true, true, 0);

            // Keys the focused control does not use stop here, rather than reaching the page or the window
            key_press_event.connect(() => true);
        }

        private Gtk.Widget build_form_view() {
            var grid = new Gtk.Grid();
            grid.row_spacing = 2;
            grid.column_spacing = 8;

            program_entry = new Gtk.Entry();
            program_entry.placeholder_text = "gimp, or ~/bin/backup.sh --full";
            browse_button = new Gtk.Button.with_label("Browse…");
            browse_button.tooltip_text = "Choose the program file";
            browse_button.clicked.connect(show_file_chooser);
            program_note = add_field(grid, 0, "Program", program_entry, browse_button);
            program_entry.changed.connect(on_program_changed);
            program_entry.focus_in_event.connect(() => { update_suggestions(); return false; });
            program_entry.focus_out_event.connect(() => { suggestions.hide(); return false; });

            name_entry = new Gtk.Entry();
            name_entry.placeholder_text = "As it is shown in the list";
            name_note = add_field(grid, 2, "Name", name_entry, null);
            name_entry.changed.connect(() => { update_name_note(); update_add_button(); });

            icon_entry = new Gtk.Entry();
            icon_entry.placeholder_text = "Icon name or image file (optional)";
            icon_preview = new Gtk.Image();
            icon_preview.get_style_context().add_class("add_app_icon_preview");
            icon_preview.get_accessible().set_name("Icon preview");
            var icon_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
            icon_box.pack_start(icon_preview, false, false, 0);
            icon_box.pack_start(icon_entry, true, true, 0);
            icon_button = new Gtk.Button.with_label("Choose…");
            icon_button.tooltip_text = "Search icons by name or by what installed apps are for";
            icon_button.clicked.connect(show_icon_picker);
            icon_note = add_field(grid, 4, "Icon", icon_entry, icon_button, icon_box);
            icon_entry.changed.connect(() => { update_icon_note(); update_add_button(); });

            comment_entry = new Gtk.Entry();
            comment_entry.placeholder_text = "Take quick notes";
            add_field(grid, 6, "Comment", comment_entry, null)
             .set_note(NoteKind.HELP, "Optional. One line on what it does; the filter searches it too.");

            keywords_entry = new Gtk.Entry();
            keywords_entry.placeholder_text = "notes, journal, todo";
            add_field(grid, 8, "Keywords", keywords_entry, null)
             .set_note(NoteKind.HELP, "Optional. More words to find it by, separated by commas.");

            // The check box and its hint share a row
            terminal_check = new Gtk.CheckButton.with_label("Run in a terminal");
            var terminal_note = new FieldNote(terminal_check);
            terminal_note.set_note(NoteKind.HELP, "for programs without a window, like htop");
            var terminal_row = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 8);
            terminal_row.pack_start(terminal_check, false, false, 0);
            terminal_row.pack_start(terminal_note, true, true, 0);
            grid.attach(terminal_row, 1, 10, 2, 1);

            // The suggestions float over the fields below the Program field
            suggestion_list = new Gtk.ListBox();
            suggestion_list.selection_mode = Gtk.SelectionMode.SINGLE;
            suggestion_list.activate_on_single_click = true;
            suggestion_list.can_focus = false;
            suggestion_list.get_accessible().set_name("Program suggestions");
            suggestion_list.row_activated.connect((row) => accept_suggestion(((Gtk.Label) row.get_child()).label));
            suggestions_more = new Gtk.Label(null);
            suggestions_more.xalign = 0;
            suggestions_more.get_style_context().add_class("dim-label");
            suggestions_more.get_style_context().add_class("add_app_note");
            suggestions_more.no_show_all = true;
            var suggestion_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
            suggestion_box.pack_start(suggestion_list, false, false, 0);
            suggestion_box.pack_start(suggestions_more, false, false, 0);
            suggestions = new Gtk.Frame(null);
            suggestions.get_style_context().add_class("add_app_suggestions");
            suggestions.add(suggestion_box);
            // place_suggestions() sizes them; any other alignment would shrink them to their text
            suggestions.halign = Gtk.Align.FILL;
            suggestions.valign = Gtk.Align.FILL;
            suggestions.show_all();
            suggestions.no_show_all = true;
            suggestions.hide();

            form_overlay = new Gtk.Overlay();
            form_overlay.add(grid);
            form_overlay.add_overlay(suggestions);
            form_overlay.get_child_position.connect(place_suggestions);

            var scrolled = new Gtk.ScrolledWindow(null, null);
            scrolled.hscrollbar_policy = Gtk.PolicyType.NEVER;
            scrolled.propagate_natural_height = true;
            scrolled.add(form_overlay);

            var title = new Gtk.Label("Add an application");
            title.xalign = 0;
            title.get_style_context().add_class("add_app_title");

            error_label = new Gtk.Label(null);
            error_label.get_style_context().add_class("error");
            error_label.get_accessible().set_name("Error");
            error_label.hexpand = true;
            error_label.xalign = 0;
            error_label.wrap = true;
            error_label.wrap_mode = Pango.WrapMode.WORD_CHAR;
            error_label.max_width_chars = 30;

            cancel_button = new Gtk.Button.with_label("Cancel");
            cancel_button.clicked.connect(() => cancelled());
            add_button = new Gtk.Button.with_label("Add");
            add_button.get_style_context().add_class("suggested-action");
            add_button.clicked.connect(submit);

            var button_row = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
            button_row.pack_start(error_label, true, true, 0);
            button_row.pack_end(add_button, false, false, 0);
            button_row.pack_end(cancel_button, false, false, 0);

            form_view = new Gtk.Box(Gtk.Orientation.VERTICAL, 6);
            form_view.margin = 6;
            form_view.pack_start(title, false, false, 0);
            form_view.pack_start(scrolled, true, true, 0);
            form_view.pack_end(button_row, false, false, 0);
            return form_view;
        }

        /**
         * Keep an entry from opening its context menu, by the right button or the Menu key, as
         * ilia's filter does: the menu is a popup window that grabs the pointer and keyboard,
         * and on X11 releases them for ilia as well when it closes
         */
        public static void no_context_menu(Gtk.Entry entry) {
            entry.button_press_event.connect((event) => event.button == Gdk.BUTTON_SECONDARY);
            entry.popup_menu.connect(() => true);
        }

        // A labelled field at row, with an optional button after it, and its note on the row below
        private FieldNote add_field(Gtk.Grid grid, int row, string name, Gtk.Entry field, Gtk.Button ? button, Gtk.Widget ? content = null) {
            no_context_menu(field);
            var label = new Gtk.Label(name);
            label.xalign = 0;
            label.mnemonic_widget = field;
            field.hexpand = true;
            field.get_accessible().set_name(name);
            grid.attach(label, 0, row, 1, 1);
            grid.attach(content ?? field, 1, row, button != null ? 1 : 2, 1);
            if (button != null)
                grid.attach(button, 2, row, 1, 1);
            var note = new FieldNote(field);
            grid.attach(note, 1, row + 1, 2, 1);
            return note;
        }

        private Gtk.Widget build_file_view() {
            file_chooser = new Gtk.FileChooserWidget(Gtk.FileChooserAction.OPEN);
            file_chooser.expand = true;
            file_chooser.local_only = true;
            // Programs only (folders are always listed). A filter that is not in a list of filters
            // has no row of its own under the files, which the window has no room for.
            var programs = new Gtk.FileFilter();
            programs.set_filter_name("Programs");
            programs.add_custom(Gtk.FileFilterFlags.FILENAME, (info) => {
                return info.filename != null && ProgramCheck.is_executable_file(info.filename);
            });
            file_chooser.filter = programs;
            file_chooser.file_activated.connect(choose_file);
            // The window is too narrow for the places as well as the files; the path bar and a typed
            // path (~/ included) still go anywhere
            var places = find_descendant(file_chooser, typeof (Gtk.PlacesSidebar));
            if (places != null) {
                places.no_show_all = true;
                places.hide();
            }
            file_chooser.selection_changed.connect(() => {
                file_choose_button.sensitive = file_chooser.get_filename() != null;
            });

            var title = new Gtk.Label("Choose the program");
            title.xalign = 0;
            title.get_style_context().add_class("add_app_title");

            var hint = new Gtk.Label("Programs and folders. Type / or ~/ for a path.");
            hint.xalign = 0;
            hint.ellipsize = Pango.EllipsizeMode.END;
            hint.get_style_context().add_class("dim-label");
            hint.get_style_context().add_class("add_app_note");
            var back_button = new Gtk.Button.with_label("Back");
            back_button.clicked.connect(() => show_form(browse_button));
            file_choose_button = new Gtk.Button.with_label("Choose");
            file_choose_button.get_style_context().add_class("suggested-action");
            file_choose_button.clicked.connect(choose_file);

            var button_row = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
            button_row.pack_start(hint, true, true, 0);
            button_row.pack_end(file_choose_button, false, false, 0);
            button_row.pack_end(back_button, false, false, 0);

            file_view = new Gtk.Box(Gtk.Orientation.VERTICAL, 6);
            file_view.margin = 6;
            file_view.pack_start(title, false, false, 0);
            file_view.pack_start(file_chooser, true, true, 0);
            file_view.pack_end(button_row, false, false, 0);
            return file_view;
        }

        /**
         * Clear the form and give the keyboard focus to Program
         *
         * @param apps The apps listed on the page: their names are checked for duplicates, and
         *             their icons and descriptions are searched by the icon picker
         */
        public void reset(DesktopAppInfo[] apps) {
            listed_apps = apps;
            listed_names.remove_all();
            foreach (var app in apps)
                listed_names.insert(app.get_name().strip().down(), app.get_name());
            taken_ids = NewDesktopEntry.desktop_ids_in(NewDesktopEntry.applications_dirs());
            completion = new ProgramCompletion();
            icon_search = null;

            show_errors = false;
            auto_name = "";
            auto_icon = "";
            suggestions_dismissed = false;
            foreach (var field in new Gtk.Entry[] { program_entry, name_entry, icon_entry, comment_entry, keywords_entry })
                field.text = "";
            terminal_check.active = false;
            error_label.label = "";
            on_program_changed();
            update_name_note();
            update_icon_note();
            views.visible_child_name = "form";
            program_entry.grab_focus();
        }

        /**
         * Give the keyboard focus to the view shown, unless one of its controls has it
         */
        public void take_focus() {
            var window = get_toplevel() as Gtk.Window;
            var focus = window != null ? window.get_focus() : null;
            var view = views.visible_child;
            if (focus != null && focus.is_ancestor(view))
                return;
            focus_view_start();
        }

        private void focus_view_start() {
            switch (views.visible_child_name) {
                case "file":
                    var list = find_descendant(file_chooser, typeof (Gtk.TreeView));
                    if (list != null)
                        list.grab_focus();
                    else
                        file_chooser.child_focus(Gtk.DirectionType.TAB_FORWARD);
                    break;
                case "icon":
                    icon_picker.child_focus(Gtk.DirectionType.TAB_FORWARD);
                    break;
                default:
                    program_entry.grab_focus_without_selecting();
                    break;
            }
        }

        // The first widget of a type under widget, its internal children included
        private static Gtk.Widget ? find_descendant(Gtk.Widget widget, Type type) {
            if (widget.get_type().is_a(type))
                return widget;
            var container = widget as Gtk.Container;
            if (container == null)
                return null;
            Gtk.Widget ? found = null;
            container.forall((child) => {
                if (found == null)
                    found = find_descendant(child, type);
            });
            return found;
        }

        /**
         * Handle a key the window received while the form is shown
         *
         * @return true: every key belongs to the form
         */
        public bool handle_key(Gdk.EventKey key) {
            var window = get_toplevel() as Gtk.Window;
            if (window == null)
                return false;
            take_focus();
            var focus = window.get_focus();
            var view = views.visible_child_name;

            switch (key.keyval) {
                case Gdk.Key.Escape:
                    go_back();
                    return true;
                case Gdk.Key.Tab:
                case Gdk.Key.KP_Tab:
                case Gdk.Key.ISO_Left_Tab:
                    bool backwards = key.keyval == Gdk.Key.ISO_Left_Tab || (key.state & Gdk.ModifierType.SHIFT_MASK) != 0;
                    // Tab in Program completes it, when there is something to complete
                    if (!backwards && focus == program_entry && complete_program())
                        return true;
                    cycle_focus(window, backwards);
                    return true;
                case Gdk.Key.Up:
                case Gdk.Key.KP_Up:
                case Gdk.Key.Down:
                case Gdk.Key.KP_Down:
                    if (focus == program_entry && suggestions.visible) {
                        bool down = key.keyval == Gdk.Key.Down || key.keyval == Gdk.Key.KP_Down;
                        move_suggestion(down ? 1 : -1);
                        return true;
                    }
                    break;
                case Gdk.Key.Return:
                case Gdk.Key.KP_Enter:
                case Gdk.Key.ISO_Enter:
                    if (press_button(focus))
                        return true;
                    if (view == "form" && focus is Gtk.Entry) {
                        var row = suggestions.visible ? suggestion_list.get_selected_row() : null;
                        if (focus == program_entry && row != null)
                            accept_suggestion(((Gtk.Label) row.get_child()).label);
                        else
                            submit();
                        return true;
                    }
                    break;
                case Gdk.Key.space:
                case Gdk.Key.KP_Space:
                    if (press_button(focus))
                        return true;
                    break;
                default:
                    break;
            }

            if (view == "icon" && icon_picker.handle_key(key, focus))
                return true;

            window.propagate_key_event(key);
            // Typing a path in the file chooser opens its location entry, whose completion
            // would open a popup window: that takes the keys from the form, and on X11 the grab
            // from ilia when it closes. The completion stays in the entry instead.
            if (view == "file")
                keep_completions_inline(file_chooser);
            return true;
        }

        private static void keep_completions_inline(Gtk.Widget widget) {
            var entry = widget as Gtk.Entry;
            if (entry != null && entry.get_completion() != null && entry.get_completion().popup_completion)
                entry.get_completion().popup_completion = false;
            var container = widget as Gtk.Container;
            if (container != null)
                container.forall(keep_completions_inline);
        }

        // The window's key bindings would press the focused button, but the form keeps keys
        // from them. Gtk.Button.activate() grabs the keyboard, which would take it from ilia.
        private static bool press_button(Gtk.Widget ? focus) {
            var button = focus as Gtk.Button;
            if (button == null || !button.is_sensitive())
                return false;
            button.clicked();
            return true;
        }

        // Tab and Shift+Tab go round the controls of the view shown
        private void cycle_focus(Gtk.Window window, bool backwards) {
            var direction = backwards ? Gtk.DirectionType.TAB_BACKWARD : Gtk.DirectionType.TAB_FORWARD;
            var view = views.visible_child;
            if (!view.child_focus(direction)) {
                window.set_focus(null);
                view.child_focus(direction);
            }
        }

        // Escape: hide the suggestions, leave the file chooser or icon picker, or close the form
        private void go_back() {
            switch (views.visible_child_name) {
                case "file":
                    show_form(browse_button);
                    break;
                case "icon":
                    show_form(icon_button);
                    break;
                default:
                    if (suggestions.visible) {
                        suggestions_dismissed = true;
                        suggestions.hide();
                    } else {
                        cancelled();
                    }
                    break;
            }
        }

        private void show_form(Gtk.Widget focus) {
            views.visible_child_name = "form";
            if (focus is Gtk.Entry)
                ((Gtk.Entry) focus).grab_focus_without_selecting();
            else
                focus.grab_focus();
        }

        private void on_program_changed() {
            var text = program_entry.text;
            program_check = ProgramCheck.check(text);
            string ? word = ProgramCompletion.completable_word(text);
            string[] matches = word != null && word.length > 0 ? completion.complete(word) : new string[] {};
            bool completable = matches.length > 1 || (matches.length == 1 && matches[0] != word);
            switch (program_check.state) {
                case ProgramState.EMPTY:
                    program_note.set_note(show_errors ? NoteKind.ERROR : NoteKind.HELP,
                                          show_errors ? "Enter a program." : "A program on PATH or a path, then its arguments. Tab completes.");
                    break;
                case ProgramState.OK:
                    program_note.set_note(NoteKind.OK, program_check.message);
                    break;
                case ProgramState.INVALID:
                    // Part of a name or path that can still be completed
                    if (completable)
                        program_note.set_note(NoteKind.WARNING, completion_hint(word, matches));
                    else
                        program_note.set_note(NoteKind.ERROR, program_check.message);
                    break;
            }
            set_error_style(program_entry, program_check.state == ProgramState.INVALID && !completable);

            // The name and the icon follow the accepted program until they are changed
            var program = program_check.program;
            bool accepted = program_check.state == ProgramState.OK;
            var name = accepted ? ProgramCheck.name_from_program(program) : "";
            if (name_entry.text == auto_name)
                name_entry.text = name;
            auto_name = name;
            var icon = accepted ? icon_for_program(program) : "";
            if (icon_entry.text == auto_icon)
                icon_entry.text = icon;
            auto_icon = icon;

            suggestions_dismissed = false;
            update_suggestions();
            update_add_button();
        }

        // What the Program field says while the word typed is only the start of programs or paths
        private static string completion_hint(string word, string[] matches) {
            if (matches.length == 1)
                return "Not found yet; Tab completes it to %s".printf(matches[0]);
            return "Not found yet; %d matches. Tab completes, ↓ picks one.".printf(matches.length);
        }

        // A theme icon named after the program, or "": "gimp" for gimp, "note-taker" for Note Taker
        private static string icon_for_program(string program) {
            var theme = Gtk.IconTheme.get_default();
            var base_name = Path.get_basename(program);
            foreach (var candidate in new string[] { base_name, base_name.down(),
                                                     ProgramCheck.name_from_program(program).down().replace(" ", "-") }) {
                if (candidate.length > 0 && theme.has_icon(candidate))
                    return candidate;
            }
            return "";
        }

        private void update_name_note() {
            var name = name_entry.text.strip();
            if (name.length == 0) {
                bool required = show_errors || (auto_name.length > 0 && name_entry.text != auto_name);
                name_note.set_note(required ? NoteKind.ERROR : NoteKind.HELP,
                                   required ? "Enter a name." : "As shown in the list; filled in from the program.");
                set_error_style(name_entry, required);
                return;
            }
            set_error_style(name_entry, false);
            unowned string ? listed = listed_names.lookup(name.down());
            if (listed != null) {
                name_note.set_note(NoteKind.WARNING, "%s is listed already; both will be shown.".printf(listed));
                return;
            }
            var id = ProgramCheck.free_desktop_id(name, taken_ids);
            name_note.set_note(NoteKind.HELP, "Saved as %s in %s".printf(id, display_path(NewDesktopEntry.user_applications_dir())));
        }

        private void update_icon_note() {
            var text = icon_entry.text.strip();
            var theme = Gtk.IconTheme.get_default();
            icon_usable = true;
            if (text.length == 0) {
                IconPicker.set_icon_image(icon_preview, "", ICON_PREVIEW_SIZE, theme);
                icon_note.set_note(NoteKind.HELP, "Optional; a generic icon is shown without one. Choose… searches.");
                set_error_style(icon_entry, false);
                return;
            }

            string ? value;
            try {
                value = NewDesktopEntry.icon_key_value(text);
            } catch (NewDesktopEntryError e) {
                icon_usable = false;
                IconPicker.set_icon_image(icon_preview, "", ICON_PREVIEW_SIZE, theme);
                icon_note.set_note(NoteKind.ERROR, e.message);
                set_error_style(icon_entry, true);
                return;
            }
            set_error_style(icon_entry, false);
            bool found = IconPicker.set_icon_image(icon_preview, value, ICON_PREVIEW_SIZE, theme);
            if (Path.is_absolute(value))
                icon_note.set_note(found ? NoteKind.OK : NoteKind.WARNING,
                                   found ? "Uses the image %s".printf(display_path(value))
                                         : "%s is not an image ilia can show; a generic icon is shown.".printf(display_path(value)));
            else
                icon_note.set_note(found ? NoteKind.OK : NoteKind.WARNING,
                                   found ? "Found in the icon theme."
                                         : "The icon theme has no icon %s; a generic icon is shown.".printf(value));
        }

        private void update_add_button() {
            add_button.sensitive = program_check.state == ProgramState.OK && name_entry.text.strip().length > 0 && icon_usable;
        }

        private static void set_error_style(Gtk.Widget widget, bool error) {
            if (error)
                widget.get_style_context().add_class("error");
            else
                widget.get_style_context().remove_class("error");
        }

        // A path with the home directory as ~
        private static string display_path(string path) {
            var home = ProgramCheck.home_dir();
            if (home.length > 1 && (path == home || path.has_prefix(home + "/")))
                return "~" + path.substring(home.length);
            return path;
        }

        // Program suggestions

        private void update_suggestions() {
            foreach (var child in suggestion_list.get_children())
                child.destroy();

            string ? word = ProgramCompletion.completable_word(program_entry.text);
            if (!program_entry.has_focus || suggestions_dismissed || word == null || word.length == 0) {
                suggestions.hide();
                return;
            }
            var matches = completion.complete(word);
            if (matches.length == 0 || (matches.length == 1 && matches[0] == word)) {
                suggestions.hide();
                return;
            }

            for (int i = 0; i < matches.length && i < MAX_SUGGESTIONS; ++i) {
                var label = new Gtk.Label(matches[i]);
                label.xalign = 0;
                label.ellipsize = Pango.EllipsizeMode.START;
                var row = new Gtk.ListBoxRow();
                row.can_focus = false;
                row.add(label);
                suggestion_list.add(row);
            }
            suggestion_list.show_all();
            suggestion_list.unselect_all();
            if (matches.length > MAX_SUGGESTIONS) {
                suggestions_more.label = "%d more: type more of the name, or Tab".printf(matches.length - MAX_SUGGESTIONS);
                suggestions_more.show();
            } else {
                suggestions_more.hide();
            }
            suggestions.show();
            form_overlay.queue_resize();
        }

        // Under the line below the Program field, so that its verdict stays in sight, from the
        // field's left edge to the form's right edge
        private bool place_suggestions(Gtk.Widget widget, out Gdk.Rectangle allocation) {
            allocation = Gdk.Rectangle();
            if (widget != suggestions)
                return false;
            int x, y;
            if (!program_note.translate_coordinates(form_overlay, 0, program_note.get_allocated_height(), out x, out y))
                return false;
            int width = int.max(form_overlay.get_allocated_width() - x, 1);
            int minimum, natural;
            suggestions.get_preferred_height_for_width(width, out minimum, out natural);
            allocation.x = x;
            allocation.y = y;
            allocation.width = width;
            allocation.height = natural;
            return true;
        }

        private void move_suggestion(int step) {
            var rows = suggestion_list.get_children();
            int count = (int) rows.length();
            if (count == 0)
                return;
            var selected = suggestion_list.get_selected_row();
            int index = selected != null ? selected.get_index() + step : (step > 0 ? 0 : count - 1);
            if (index < 0 || index >= count)
                suggestion_list.unselect_all();
            else
                suggestion_list.select_row(suggestion_list.get_row_at_index(index));
        }

        private void accept_suggestion(string candidate) {
            program_entry.text = ProgramCompletion.escape_word(candidate);
            program_entry.grab_focus_without_selecting();
            program_entry.set_position(-1);
        }

        // Complete the program as far as it can be: the highlighted suggestion, the only
        // match, or the start the matches share. False when nothing was added.
        private bool complete_program() {
            string ? word = ProgramCompletion.completable_word(program_entry.text);
            if (word == null || word.length == 0)
                return false;
            var row = suggestions.visible ? suggestion_list.get_selected_row() : null;
            if (row != null) {
                accept_suggestion(((Gtk.Label) row.get_child()).label);
                return true;
            }
            var matches = completion.complete(word);
            var prefix = ProgramCompletion.common_prefix(matches);
            if (prefix.length <= word.length)
                return false;
            accept_suggestion(prefix);
            return true;
        }

        // The file chooser

        private void show_file_chooser() {
            var program = program_check.program;
            if (program.length == 0)
                program = ProgramCheck.expand_home(ProgramCompletion.completable_word(program_entry.text) ?? "");
            string folder = ProgramCheck.home_dir();
            if (Path.is_absolute(program)) {
                var dir = program.has_suffix("/") ? program : Path.get_dirname(program);
                if (FileUtils.test(dir, FileTest.IS_DIR))
                    folder = dir;
            }
            file_chooser.set_current_folder(folder);
            if (Path.is_absolute(program) && ProgramCheck.is_executable_file(program))
                file_chooser.select_filename(program);
            file_choose_button.sensitive = file_chooser.get_filename() != null;
            views.visible_child_name = "file";
            focus_view_start();
        }

        private void choose_file() {
            var path = file_chooser.get_filename();
            if (path == null)
                return;
            if (FileUtils.test(path, FileTest.IS_DIR)) {
                file_chooser.set_current_folder(path);
                return;
            }
            program_entry.text = ProgramCompletion.replace_program(program_entry.text, display_path(path));
            show_form(program_entry);
            program_entry.set_position(-1);
        }

        // The icon picker

        private void show_icon_picker() {
            if (icon_search == null)
                icon_search = build_icon_search();
            views.visible_child_name = "icon";
            icon_picker.start(icon_search, icon_entry.text.strip());
        }

        private IconSearch build_icon_search() {
            var search = new IconSearch();
            var theme = Gtk.IconTheme.get_default();
            search.add_theme_icons(strings(theme.list_icons("Applications")), true);
            search.add_theme_icons(strings(theme.list_icons(null)), false);
            foreach (var app in listed_apps) {
                var icon = app.get_icon();
                string ? icon_text = null;
                if (icon is ThemedIcon) {
                    var names = ((ThemedIcon) icon).get_names();
                    if (names.length > 0)
                        icon_text = names[0];
                } else if (icon is FileIcon) {
                    icon_text = ((FileIcon) icon).get_file().get_path();
                }
                if (icon_text != null)
                    search.add_app(icon_text, app.get_name(), app.get_generic_name(), desktop_app_keywords(app), app.get_description());
            }
            return search;
        }

        private static string[] strings(GLib.List<string> list) {
            string[] array = {};
            foreach (unowned string item in list)
                array += item;
            return array;
        }

        private void on_icon_picked(string icon) {
            icon_entry.text = icon;
            show_form(icon_entry);
            icon_entry.set_position(-1);
        }

        private void submit() {
            if (!add_button.sensitive) {
                // Mark what is missing, and go to the first field that needs work
                show_errors = true;
                on_program_changed();
                update_name_note();
                if (program_check.state != ProgramState.OK)
                    program_entry.grab_focus_without_selecting();
                else if (name_entry.text.strip().length == 0)
                    name_entry.grab_focus_without_selecting();
                else
                    icon_entry.grab_focus_without_selecting();
                return;
            }

            var entry = new NewDesktopEntry();
            entry.name = name_entry.text;
            entry.command = program_entry.text;
            entry.icon = icon_entry.text;
            entry.comment = comment_entry.text;
            entry.keywords = keywords_entry.text;
            entry.terminal = terminal_check.active;

            try {
                var path = entry.save();
                error_label.label = "";
                added(path);
            } catch (NewDesktopEntryError e) {
                error_label.label = e.message;
                if (e is NewDesktopEntryError.NAME)
                    name_entry.grab_focus();
                else if (e is NewDesktopEntryError.COMMAND)
                    program_entry.grab_focus();
                else if (e is NewDesktopEntryError.ICON)
                    icon_entry.grab_focus();
            }
        }
    }
}
