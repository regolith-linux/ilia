namespace Ilia {
    /**
     * Chooses the power profile through the power-profiles daemon on the system bus, at
     * its current name, or at its former name when only that one is owned.
     *
     * There are only a few profiles, so the page has no filter: the profiles are listed
     * in GNOME's order (see in_display_order()) with a radio button on the active one, and
     * choosing another moves it.
     */
    class PowerPage : QuickPanelPage {
        private const string NEW_NAME = "org.freedesktop.UPower.PowerProfiles";
        private const string NEW_PATH = "/org/freedesktop/UPower/PowerProfiles";
        private const string OLD_NAME = "net.hadess.PowerProfiles";
        private const string OLD_PATH = "/net/hadess/PowerProfiles";

        private const string NOT_AVAILABLE = "Power profiles are not available";
        // The profiles GNOME knows, in the order it shows them
        private const string[] GNOME_ORDER = { "performance", "balanced", "power-saver" };

        // The name, object and interface in use
        private string service_name;
        private string service_path;

        // The profiles and the one that is active, as of the last reading, and why performance is lowered
        private GenericArray<string> profiles = new GenericArray<string>();
        private string ? active_profile = null;
        private string degraded = "";

        public override string get_name() {
            return "<u>P</u>ower";
        }

        public override string get_icon_name() {
            return "power-profile-balanced-symbolic";
        }

        public override string get_help() {
            return "This page lists the power profiles in the order GNOME shows them, Performance, Balanced, Power Saver, with a radio button on the active one. Enter makes the highlighted profile the active one; the radio button moves once the change is made, and ilia stays open.";
        }


        public override bool has_filter() {
            return false;
        }

        protected override bool marks_with_radio() {
            return true;
        }

        public override char get_keybinding() {
            return 'p';
        }

        public override HashTable<string, string> ? get_keybindings() {
            var keybindings = new HashTable<string, string ?>(str_hash, str_equal);
            keybindings.set("enter", "Switch to Profile");
            return keybindings;
        }

        protected override async void start() {
            if (bus != null && yield has_owner(NEW_NAME)) {
                service_name = NEW_NAME;
                service_path = NEW_PATH;
            } else if (bus != null && yield has_owner(OLD_NAME)) {
                service_name = OLD_NAME;
                service_path = OLD_PATH;
            } else {
                set_status(NOT_AVAILABLE, "power-profile-balanced-symbolic", "power-profiles-daemon is not running");
                return;
            }
            follow_service(service_name);
            yield refresh();
        }

        protected override async GenericArray<PanelRow> ? read_rows() {
            Variant props;
            try {
                props = yield get_all(service_name, service_path, service_name);
            } catch (GLib.Error err) {
                return null;
            }

            var active = props.lookup_value("ActiveProfile", VariantType.STRING);
            active_profile = active != null ? active.get_string() : null;
            var degraded_value = props.lookup_value("PerformanceDegraded", VariantType.STRING);
            degraded = degraded_value != null ? degraded_value.get_string() : "";

            profiles = new GenericArray<string>();
            var listed = props.lookup_value("Profiles", null);
            if (listed != null && listed.get_type().is_array()) {
                var iter = listed.iterator();
                Variant ? entry;
                while ((entry = iter.next_value()) != null) {
                    if (entry.is_of_type(VariantType.VARIANT))
                        entry = entry.get_variant();
                    if (!entry.is_of_type(VariantType.VARDICT))
                        continue;
                    var profile = entry.lookup_value("Profile", VariantType.STRING);
                    if (profile != null)
                        profiles.add(profile.get_string());
                }
            }
            profiles = in_display_order(profiles);
            return profile_rows();
        }

        // A row for each profile, the active one marked
        private GenericArray<PanelRow> profile_rows() {
            var rows = new GenericArray<PanelRow>();
            foreach (var name in profiles.data) {
                string[] details = { profile_description(name) };
                if (name == "performance" && degraded != "")
                    details = { degraded_description(degraded) };
                if (name == active_profile)
                    details += "Active";
                rows.add(new PanelRow(name, profile_label(name), profile_icon(name), details, "", name == active_profile));
            }
            return rows;
        }

        protected override async void activate(string key) {
            if (!profiles.find_with_equal_func(key, str_equal))
                return; // The row that says the daemon is not there
            if (key == active_profile)
                return; // Already active, and marked so
            if (!begin_action(key, "Switching…"))
                return;
            try {
                yield write_property(service_name, service_path, service_name, "ActiveProfile", new Variant.string(key));
                // The daemon accepted it: move the mark now, its signal confirms it
                active_profile = key;
                set_rows(profile_rows());
                action_succeeded();
            } catch (GLib.Error err) {
                action_failed(key, panel_error_message(err));
            }
        }

        /**
         * The profiles in the order GNOME shows them, from the most power to the least:
         * Performance, Balanced, Power Saver (GNOME Shell's quick settings reverse the
         * daemon's list, which goes from power-saver up; GNOME Settings shows the same
         * order). Profiles ilia does not know follow, in the daemon's order.
         */
        public static GenericArray<string> in_display_order(GenericArray<string> listed) {
            var ordered = new GenericArray<string>();
            foreach (var known in GNOME_ORDER) {
                if (listed.find_with_equal_func(known, str_equal))
                    ordered.add(known);
            }
            foreach (var profile in listed.data) {
                if (!ordered.find_with_equal_func(profile, str_equal))
                    ordered.add(profile);
            }
            return ordered;
        }

        // How a profile is named in the list: the three standard ones by title, any other as it is
        public static string profile_label(string profile) {
            switch (profile) {
                case "power-saver":
                    return "Power Saver";
                case "balanced":
                    return "Balanced";
                case "performance":
                    return "Performance";
                default:
                    return profile;
            }
        }

        // What a profile does, as GNOME Settings says it
        public static string profile_description(string profile) {
            switch (profile) {
                case "power-saver":
                    return "Reduced performance and power usage";
                case "balanced":
                    return "Standard performance and power usage";
                case "performance":
                    return "High performance and power usage";
                default:
                    return "Profile";
            }
        }

        // Why the daemon lowered performance, from its PerformanceDegraded reason
        public static string degraded_description(string reason) {
            switch (reason) {
                case "lap-detected":
                    return "Lowered: the computer is on a lap";
                case "high-operating-temperature":
                    return "Lowered: the computer is hot";
                default:
                    return "Lowered: " + reason;
            }
        }

        public static string profile_icon(string profile) {
            switch (profile) {
                case "power-saver":
                case "balanced":
                case "performance":
                    return "power-profile-" + profile + "-symbolic";
                default:
                    return "power-profile-balanced-symbolic";
            }
        }
    }
}
