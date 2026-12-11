namespace Ilia {
    // The errors a NetworkManager secret agent answers with (NMSecretAgentError)
    [DBus (name = "org.freedesktop.NetworkManager.SecretAgent")]
    public errordomain SecretAgentError {
        [DBus (name = "Failed")]
        FAILED,
        [DBus (name = "UserCanceled")]
        USER_CANCELED,
        [DBus (name = "AgentCanceled")]
        AGENT_CANCELED,
        [DBus (name = "NoSecrets")]
        NO_SECRETS
    }

    /**
     * The Wi-Fi page as a NetworkManager secret agent, while it is open. NetworkManager
     * asks the agent of the process that started a connection before any other, so a
     * password it needs for a connection ilia started is asked on ilia's password page,
     * instead of in the system's prompt, which would take the focus and so close ilia.
     */
    [DBus (name = "org.freedesktop.NetworkManager.SecretAgent")]
    class WifiSecretAgent : GLib.Object {
        private unowned WifiPage page;

        public WifiSecretAgent (WifiPage page) {
            this.page = page;
        }

        public async HashTable<string, HashTable<string, Variant> > get_secrets(HashTable<string, HashTable<string, Variant> > connection,
                                                                                ObjectPath connection_path, string setting_name,
                                                                                string[] hints, uint32 flags) throws SecretAgentError, DBusError, IOError {
            return yield page.provide_secrets(connection, connection_path, setting_name, flags);
        }

        public void cancel_get_secrets(ObjectPath connection_path, string setting_name) throws SecretAgentError, DBusError, IOError {
            page.withdraw_secrets(connection_path, setting_name);
        }

        // ilia keeps no secrets: NetworkManager goes on to the next agent, which may
        public void save_secrets(HashTable<string, HashTable<string, Variant> > connection, ObjectPath connection_path) throws SecretAgentError, DBusError, IOError {
            throw new SecretAgentError.FAILED("ilia does not keep secrets");
        }

        public void delete_secrets(HashTable<string, HashTable<string, Variant> > connection, ObjectPath connection_path) throws SecretAgentError, DBusError, IOError {
            throw new SecretAgentError.FAILED("ilia does not keep secrets");
        }
    }

    /**
     * Joins and leaves wireless networks through NetworkManager on the system bus.
     *
     * There is a row for each network name (SSID, compared byte for byte) that the access
     * points of the Wi-Fi devices offer. The access point with the strongest signal stands
     * for the network (on a tie the first one listed, devices in NetworkManager's order),
     * and its device is the network's device.
     *
     * A secured network's password is typed on a page of its own, nested under the list:
     * it has a back button and hides the filter entry, and it is used from the keyboard
     * alone (see take_key()). While the page is open it is also NetworkManager's secret
     * agent for the connections it starts (see provide_secrets()): a saved password that
     * is refused is asked for again there, and ilia never makes way for the system's
     * password prompt. Joining follows the new connection until
     * NetworkManager reports it connected or failed; a wrong password brings that view
     * back with the error.
     */
    class WifiPage : QuickPanelPage {
        private const string NM = "org.freedesktop.NetworkManager";
        private const string NM_PATH = "/org/freedesktop/NetworkManager";
        private const string NM_IFACE = "org.freedesktop.NetworkManager";
        private const string SETTINGS_PATH = "/org/freedesktop/NetworkManager/Settings";
        private const string SETTINGS_IFACE = "org.freedesktop.NetworkManager.Settings";
        private const string CONNECTION_IFACE = "org.freedesktop.NetworkManager.Settings.Connection";
        private const string DEVICE_IFACE = "org.freedesktop.NetworkManager.Device";
        private const string WIRELESS_IFACE = "org.freedesktop.NetworkManager.Device.Wireless";
        private const string AP_IFACE = "org.freedesktop.NetworkManager.AccessPoint";
        private const string ACTIVE_IFACE = "org.freedesktop.NetworkManager.Connection.Active";

        private const uint DEVICE_TYPE_WIFI = 2;
        public const uint ACTIVE_STATE_ACTIVATING = 1;
        public const uint ACTIVE_STATE_ACTIVATED = 2;
        public const uint ACTIVE_STATE_DEACTIVATED = 4;
        // How long joining a network may take before ilia stops waiting for NetworkManager
        private const uint ACTIVATION_TIMEOUT_S = 90;

        public const uint AP_FLAGS_PRIVACY = 0x1;
        public const uint AP_SEC_KEY_MGMT_PSK = 0x100;
        public const uint AP_SEC_KEY_MGMT_802_1X = 0x200;
        public const uint AP_SEC_KEY_MGMT_SAE = 0x400;

        public const string STATE_CONNECTED = "Connected";
        public const string STATE_CONNECTING = "Connecting";
        public const string STATE_SAVED = "Saved";
        public const string STATE_OPEN = "Open";
        public const string STATE_ENTERPRISE = "Enterprise";
        public const string STATE_SECURED = "Secured";

        public const string WRONG_PASSWORD = "Wrong password";
        public const string SAVED_PASSWORD_REFUSED = "The saved password was not accepted";

        private const string AGENT_MANAGER_PATH = "/org/freedesktop/NetworkManager/AgentManager";
        private const string AGENT_MANAGER_IFACE = "org.freedesktop.NetworkManager.AgentManager";
        // NetworkManager calls every agent at this path
        private const string AGENT_PATH = "/org/freedesktop/NetworkManager/SecretAgent";
        private const string AGENT_IDENTIFIER = "org.regolith-linux.ilia";
        private const string WIRELESS_SECURITY = "802-11-wireless-security";
        // NMSecretAgentGetSecretsFlags
        public const uint SECRETS_ALLOW_INTERACTION = 0x1;
        public const uint SECRETS_REQUEST_NEW = 0x2;

        private const string NOT_AVAILABLE = "Wi-Fi is not available";
        private const string NO_ADAPTER = "No Wi-Fi adapter";
        // With the radio off the only row is the action that turns it on, which says why it is there
        private const string RADIO_OFF = "Turn Wi-Fi on";
        private const string RADIO_OFF_KEY = "status:" + RADIO_OFF;

        private class AccessPoint {
            public string path;
            public string device;
            public Bytes ssid;
            public uint strength;
            public uint flags;
            public uint wpa_flags;
            public uint rsn_flags;
        }

        private class Network {
            public string key;
            public string name;
            public Bytes ssid;
            // The access point that stands for the network, and the paths of all of them
            public AccessPoint ap;
            public GenericArray<string> ap_paths = new GenericArray<string>();
            public string state;
            // The active connection of a connected or connecting network
            public string ? active_connection;
            // The first saved connection for the network
            public string ? saved_connection;
        }

        /**
         * How joining a network ended: connected, or failed with a reason to show, and
         * whether the reason is a wrong or missing password.
         */
        public class Outcome {
            public bool connected;
            public string reason;
            public bool needs_password;

            public Outcome (bool connected, string reason = "", bool needs_password = false) {
                this.connected = connected;
                this.reason = reason;
                this.needs_password = needs_password;
            }
        }

        // The networks of the last reading, by key
        private HashTable<string, Network> networks = new HashTable<string, Network>(str_hash, str_equal);
        // Every Wi-Fi device is asked to scan once, when the panel opens
        private bool scan_requested = false;
        // The connections deleted after a failed join, which a reading may still list
        private GenericSet<string> deleted_connections = new GenericSet<string>(str_hash, str_equal);

        // A password NetworkManager is waiting for; the password page answers it
        private class SecretRequest {
            public string connection_path;
            public string setting_name;
            public string ? password = null;
            public SourceFunc resume;
        }

        private WifiSecretAgent ? agent = null;
        private uint agent_object = 0;
        private bool agent_registered = false;
        // The request the password page is shown for; null when it is shown for ilia's own join, or not at all
        private SecretRequest ? secret_request = null;
        // The connection ilia gave a password for during the running join: asked again, that password was wrong
        private string ? answered_connection = null;
        // The password page was left during the running join: its failure for want of secrets is no failure
        private bool secrets_cancelled = false;

        // The password view, and the network it is for; null while it is not shown
        private string ? password_key = null;
        private Gtk.Box password_view;
        private Gtk.Image password_icon;
        private Gtk.Label password_title;
        private Gtk.Label password_details;
        private Gtk.Entry password_entry;
        private Gtk.Box password_error;
        private Gtk.Label password_error_label;
        private Gtk.Label password_breadcrumb;
        private Gtk.CheckButton reveal_check;
        private Gtk.Button connect_button;
        private Gtk.Button back_button;

        // What a key does on the password page
        public enum PasswordKey {
            FOCUS_NEXT,
            FOCUS_PREVIOUS,
            ACTIVATE,
            TYPE
        }

        public override string get_name() {
            return "<u>W</u>i-Fi";
        }

        public override string get_icon_name() {
            return "network-wireless-symbolic";
        }

        public override string get_help() {
            return "This page lists the wireless networks around, connected ones first, then by signal strength, with their security and state. Enter on a network leaves it when it is connected, and joins it otherwise. A secured network that has no saved password, or whose saved password is refused, asks for it on a password page of its own, here rather than in the system's password prompt; Escape goes back from there to the list. The row shows the progress and the result. Choosing a network never closes ilia: only Escape on the list, Super, or the focus moving to another window does. When Wi-Fi is off the only row is \"Turn Wi-Fi on\".";
        }


        protected override string get_filter_placeholder() {
            return "Filter networks";
        }

        public override char get_keybinding() {
            return 'w';
        }

        public override HashTable<string, string> ? get_keybindings() {
            var keybindings = new HashTable<string, string ?>(str_hash, str_equal);
            keybindings.set("enter", "Connect or Disconnect");
            keybindings.set("escape", "Close, or Back from the Password Page");
            keybindings.set("tab, shift+tab", "Move Between Controls on the Password Page");
            return keybindings;
        }

        protected override async void start() {
            if (bus == null || !yield has_owner(NM)) {
                set_status(NOT_AVAILABLE, "network-wireless-offline-symbolic", "NetworkManager is not running");
                return;
            }
            follow_service(NM);
            register_agent.begin();
            yield refresh();
        }

        // Answer NetworkManager's password requests while the page is open (see provide_secrets())
        private async void register_agent() {
            try {
                agent = new WifiSecretAgent(this);
                agent_object = bus.register_object(AGENT_PATH, agent);
                yield call(NM, AGENT_MANAGER_PATH, AGENT_MANAGER_IFACE, "RegisterWithCapabilities",
                           new Variant("(su)", AGENT_IDENTIFIER, 0), null, ACTION_TIMEOUT_MS);
                agent_registered = true;
            } catch (GLib.Error err) {
                stderr.printf("ilia: Wi-Fi passwords NetworkManager needs are asked by the system, not by ilia: %s\n", panel_error_message(err));
            }
            if (left)
                leaving();
        }

        // Stop answering for NetworkManager. The launcher is leaving: do not wait for replies
        protected override void leaving() {
            if (bus == null)
                return;
            if (agent_registered) {
                agent_registered = false;
                var message = new DBusMessage.method_call(NM, AGENT_MANAGER_PATH, AGENT_MANAGER_IFACE, "Unregister");
                message.set_flags(DBusMessageFlags.NO_REPLY_EXPECTED);
                try {
                    bus.send_message(message, DBusSendMessageFlags.NONE, null);
                    bus.flush_sync(null);
                } catch (GLib.Error err) {
                }
            }
            if (agent_object != 0) {
                bus.unregister_object(agent_object);
                agent_object = 0;
            }
        }

        /**
         * Whether ilia asks for the secrets NetworkManager requests: the password (psk) of a
         * WPA or WPA3 personal network, when NetworkManager allows asking the user. Others,
         * such as 802.1X or VPN secrets, go to the next agent.
         */
        public static bool asks_for_secrets(string setting_name, string key_mgmt, uint flags) {
            return setting_name == WIRELESS_SECURITY && (key_mgmt == "wpa-psk" || key_mgmt == "sae")
                   && (flags & SECRETS_ALLOW_INTERACTION) != 0;
        }

        /**
         * The error the password page shows for a request from NetworkManager: none for a
         * first request; for a new password (the one it had was refused), "Wrong password"
         * when ilia gave the refused one, else the saved password was not accepted.
         */
        public static string ? secret_prompt_error(uint flags, bool answered_before) {
            if ((flags & SECRETS_REQUEST_NEW) == 0)
                return null;
            return answered_before ? WRONG_PASSWORD + ". Try again." : SAVED_PASSWORD_REFUSED;
        }

        /**
         * NetworkManager asks for the secrets of a connection (see WifiSecretAgent). For a
         * listed network's password the password page asks for it, and the request waits
         * until it is typed (the reply), the page is left (UserCanceled: NetworkManager asks
         * no other agent, and the join fails) or NetworkManager withdraws it. Anything else
         * is answered NoSecrets at once, and NetworkManager asks the next agent.
         */
        internal async HashTable<string, HashTable<string, Variant> > provide_secrets(HashTable<string, HashTable<string, Variant> > connection,
                                                                                    string connection_path, string setting_name,
                                                                                    uint flags) throws SecretAgentError, DBusError, IOError {
            var wireless = connection.lookup("802-11-wireless");
            var security = connection.lookup(WIRELESS_SECURITY);
            Variant ? ssid = wireless != null ? wireless.lookup("ssid") : null;
            Variant ? key_mgmt = security != null ? security.lookup("key-mgmt") : null;
            Network ? network = null;
            if (ssid != null && ssid.is_of_type(new VariantType("ay")))
                network = networks.lookup(ssid_key(ssid.get_data_as_bytes()));
            string management = key_mgmt != null && key_mgmt.is_of_type(VariantType.STRING) ? key_mgmt.get_string() : "";
            // One question at a time, and not over a password typed for ilia's own join
            if (!asks_for_secrets(setting_name, management, flags) || network == null || left || password_key != null)
                throw new SecretAgentError.NO_SECRETS("ilia asks only for the password of a network it lists");

            var request = new SecretRequest();
            request.connection_path = connection_path;
            request.setting_name = setting_name;
            request.resume = provide_secrets.callback;
            show_password_view(network, secret_prompt_error(flags, answered_connection == connection_path));
            secret_request = request;
            yield;

            if (request.password == null)
                throw new SecretAgentError.USER_CANCELED("Cancelled in ilia");
            answered_connection = connection_path;
            var secrets = new HashTable<string, Variant>(str_hash, str_equal);
            secrets.insert("psk", new Variant.string(request.password));
            var reply = new HashTable<string, HashTable<string, Variant> >(str_hash, str_equal);
            reply.insert(setting_name, secrets);
            return reply;
        }

        // NetworkManager no longer needs the password it asked for: back to the list
        internal void withdraw_secrets(string connection_path, string setting_name) {
            if (secret_request == null || secret_request.connection_path != connection_path || secret_request.setting_name != setting_name)
                return;
            var request = secret_request;
            secret_request = null;
            hide_password_view();
            request.resume();
        }

        // Answer the request the password page was shown for: with the password, or none when the user went back
        private void answer_secret_request(string ? password) {
            var request = secret_request;
            if (request == null)
                return;
            secret_request = null;
            request.password = password;
            if (password == null)
                secrets_cancelled = true;
            request.resume();
        }

        protected override async GenericArray<PanelRow> ? read_rows() {
            try {
                bool enabled = (yield read_property(NM, NM_PATH, NM_IFACE, "WirelessEnabled")).get_boolean();

                var devices = new GenericArray<string>();
                var reply = yield call(NM, NM_PATH, NM_IFACE, "GetDevices", null, "(ao)");
                foreach (var device in object_paths(reply.get_child_value(0))) {
                    try {
                        if ((yield read_property(NM, device, DEVICE_IFACE, "DeviceType")).get_uint32() == DEVICE_TYPE_WIFI)
                            devices.add(device);
                    } catch (GLib.Error err) {
                        // The device went away meanwhile
                    }
                }

                if (!scan_requested) {
                    scan_requested = true;
                    foreach (var device in devices.data)
                        request_scan.begin(device);
                }

                var rows = new GenericArray<PanelRow>();
                if (devices.length == 0) {
                    networks.remove_all();
                    rows.add(new PanelRow.status_row(NO_ADAPTER, "network-wireless-offline-symbolic"));
                    return rows;
                }
                if (!enabled) {
                    networks.remove_all();
                    rows.add(new PanelRow.status_row(RADIO_OFF, "network-wireless-disabled-symbolic", "Wi-Fi is off"));
                    return rows;
                }

                var found = yield read_networks(devices);
                networks = new HashTable<string, Network>(str_hash, str_equal);
                foreach (var network in found.data) {
                    networks.insert(network.key, network);
                    rows.add(network_row(network));
                }
                return rows;
            } catch (GLib.Error err) {
                return null;
            }
        }

        // The row of a network: its signal as icon and value, its security, and its state
        private PanelRow network_row(Network network) {
            string[] details = { "Signal %u%%".printf(network.ap.strength),
                                 security_label(network.ap.flags, network.ap.wpa_flags, network.ap.rsn_flags) };
            string ? state = state_label(network.state);
            if (state != null)
                details += state;
            bool secured = security_state(network.ap.flags, network.ap.wpa_flags, network.ap.rsn_flags) != STATE_OPEN;
            return new PanelRow(network.key, network.name, signal_icon(network.ap.strength), details,
                                secured ? "network-wireless-encrypted-symbolic" : "",
                                network.state == STATE_CONNECTED);
        }

        // The networks of the devices' access points, with their states, in the order they are listed
        private async GenericArray<Network> read_networks(GenericArray<string> devices) throws GLib.Error {
            var by_key = new HashTable<string, Network>(str_hash, str_equal);
            var list = new GenericArray<Network>();
            var active_connections = new GenericArray<string>();

            foreach (var device in devices.data) {
                string active = (yield read_property(NM, device, DEVICE_IFACE, "ActiveConnection")).get_string();
                if (active != "/")
                    active_connections.add(active);

                var access_points = yield read_property(NM, device, WIRELESS_IFACE, "AccessPoints");
                foreach (var path in object_paths(access_points)) {
                    AccessPoint ap;
                    try {
                        ap = yield read_access_point(device, path);
                    } catch (GLib.Error err) {
                        continue; // Gone meanwhile
                    }
                    if (ap.ssid.get_size() == 0)
                        continue;

                    string key = ssid_key(ap.ssid);
                    var network = by_key.lookup(key);
                    if (network == null) {
                        network = new Network();
                        network.key = key;
                        network.ssid = ap.ssid;
                        network.name = ssid_name(ap.ssid);
                        network.ap = ap;
                        by_key.insert(key, network);
                        list.add(network);
                    } else if (ap.strength > network.ap.strength) {
                        network.ap = ap;
                    }
                    network.ap_paths.add(ap.path);
                }
            }

            // Connected or connecting: a device's active connection is on one of the network's access points
            foreach (var active in active_connections.data) {
                Variant props;
                try {
                    props = yield get_all(NM, active, ACTIVE_IFACE);
                } catch (GLib.Error err) {
                    continue;
                }
                var specific = props.lookup_value("SpecificObject", VariantType.OBJECT_PATH);
                var state = props.lookup_value("State", VariantType.UINT32);
                if (specific == null || state == null)
                    continue;
                string ? state_name = null;
                if (state.get_uint32() == ACTIVE_STATE_ACTIVATED)
                    state_name = STATE_CONNECTED;
                else if (state.get_uint32() == ACTIVE_STATE_ACTIVATING)
                    state_name = STATE_CONNECTING;
                if (state_name == null)
                    continue;
                foreach (var network in list.data) {
                    if (network.active_connection == null && has_path(network.ap_paths, specific.get_string())) {
                        network.active_connection = active;
                        network.state = state_name;
                    }
                }
            }

            // Saved: a saved connection is for the network's SSID
            var connections = yield call(NM, SETTINGS_PATH, SETTINGS_IFACE, "ListConnections", null, "(ao)");
            foreach (var connection in object_paths(connections.get_child_value(0))) {
                if (deleted_connections.contains(connection))
                    continue;
                Bytes ? ssid;
                try {
                    ssid = yield read_saved_ssid(connection);
                } catch (GLib.Error err) {
                    continue;
                }
                if (ssid == null)
                    continue;
                var network = by_key.lookup(ssid_key(ssid));
                if (network != null && network.saved_connection == null)
                    network.saved_connection = connection;
            }

            foreach (var network in list.data) {
                if (network.state != null)
                    continue;
                if (network.saved_connection != null)
                    network.state = STATE_SAVED;
                else
                    network.state = security_state(network.ap.flags, network.ap.wpa_flags, network.ap.rsn_flags);
            }

            list.sort(compare_networks);
            return list;
        }

        private async AccessPoint read_access_point(string device, string path) throws GLib.Error {
            var props = yield get_all(NM, path, AP_IFACE);
            var ap = new AccessPoint();
            ap.path = path;
            ap.device = device;
            var ssid = props.lookup_value("Ssid", new VariantType("ay"));
            ap.ssid = ssid != null ? ssid.get_data_as_bytes() : new Bytes(null);
            var strength = props.lookup_value("Strength", VariantType.BYTE);
            ap.strength = strength != null ? strength.get_byte() : 0;
            ap.flags = uint_value(props, "Flags");
            ap.wpa_flags = uint_value(props, "WpaFlags");
            ap.rsn_flags = uint_value(props, "RsnFlags");
            return ap;
        }

        // The SSID of a saved Wi-Fi connection; null for other connections
        private async Bytes ? read_saved_ssid(string connection) throws GLib.Error {
            var reply = yield call(NM, connection, CONNECTION_IFACE, "GetSettings", null, "(a{sa{sv}})");
            var wireless = reply.get_child_value(0).lookup_value("802-11-wireless", new VariantType("a{sv}"));
            if (wireless == null)
                return null;
            var ssid = wireless.lookup_value("ssid", new VariantType("ay"));
            return ssid != null ? ssid.get_data_as_bytes() : null;
        }

        private async void request_scan(string device) {
            try {
                yield call(NM, device, WIRELESS_IFACE, "RequestScan", new Variant("(a{sv})", new VariantBuilder(VariantType.VARDICT)), null, ACTION_TIMEOUT_MS);
            } catch (GLib.Error err) {
                // A device may refuse to scan, as when the radio is off; the list shows what it has
            }
        }

        protected override async void activate(string key) {
            if (key == RADIO_OFF_KEY) {
                if (!begin_action(key, "Turning Wi-Fi on…"))
                    return;
                try {
                    yield write_property(NM, NM_PATH, NM_IFACE, "WirelessEnabled", new Variant.boolean(true));
                    action_succeeded(); // The networks are listed once NetworkManager reports them
                } catch (GLib.Error err) {
                    action_failed(key, panel_error_message(err));
                }
                return;
            }

            var network = networks.lookup(key);
            if (network == null)
                return;

            switch (network.state) {
                case STATE_CONNECTED:
                case STATE_CONNECTING:
                    yield disconnect_network(network);
                    break;
                case STATE_SAVED:
                    yield connect_saved(network);
                    break;
                case STATE_OPEN:
                    yield connect_new(network, null);
                    break;
                case STATE_ENTERPRISE:
                    action_failed(key, "Enterprise networks are joined from the system settings");
                    break;
                default:
                    show_password_view(network, null);
                    break;
            }
        }

        private async void disconnect_network(Network network) {
            if (!begin_action(network.key, "Disconnecting…"))
                return;
            try {
                yield call(NM, NM_PATH, NM_IFACE, "DeactivateConnection",
                           new Variant("(o)", network.active_connection), null, ACTION_TIMEOUT_MS);
                action_succeeded();
            } catch (GLib.Error err) {
                action_failed(network.key, panel_error_message(err));
            }
        }

        // Activate the saved connection of the network; a password it lacks or that is wrong is asked for
        private async void connect_saved(Network network, bool password_typed = false) {
            if (!begin_action(network.key, "Connecting…"))
                return;
            start_join();
            Outcome outcome;
            try {
                var reply = yield call(NM, NM_PATH, NM_IFACE, "ActivateConnection",
                                       new Variant("(ooo)", network.saved_connection, network.ap.device, network.ap.path),
                                       "(o)", ACTION_TIMEOUT_MS);
                outcome = yield follow_activation(reply.get_child_value(0).get_string(), network.ap.device);
            } catch (GLib.Error err) {
                action_failed(network.key, panel_error_message(err));
                return;
            }
            finish_connect(network, outcome, password_typed);
        }

        /**
         * A new connection for the network, on its device and access point, with a password
         * for a secured one. If joining fails the connection is deleted again, so that a
         * wrong password is not kept.
         */
        private async void connect_new(Network network, string ? password) {
            if (!begin_action(network.key, "Connecting…"))
                return;
            start_join();
            var settings = new VariantBuilder(new VariantType("a{sa{sv}}"));
            var wireless = new VariantBuilder(VariantType.VARDICT);
            wireless.add("{sv}", "ssid", new Variant.from_bytes(new VariantType("ay"), network.ssid, true));
            settings.add("{sa{sv}}", "802-11-wireless", wireless);
            if (password != null)
                settings.add("{sa{sv}}", "802-11-wireless-security", security_settings(network, password, null));

            string connection;
            Outcome outcome;
            try {
                var parameters = new Variant("(a{sa{sv}}oo)", settings, network.ap.device, network.ap.path);
                var reply = yield call(NM, NM_PATH, NM_IFACE, "AddAndActivateConnection", parameters, "(oo)", ACTION_TIMEOUT_MS);
                connection = reply.get_child_value(0).get_string();
                outcome = yield follow_activation(reply.get_child_value(1).get_string(), network.ap.device);
            } catch (GLib.Error err) {
                action_failed(network.key, panel_error_message(err));
                return;
            }
            if (!outcome.connected)
                yield delete_connection(connection);
            finish_connect(network, outcome, password != null);
        }

        // Put the new password in the saved connection of the network, then activate it
        private async void update_and_connect(Network network, string password) {
            if (!begin_action(network.key, "Connecting…"))
                return;
            try {
                var reply = yield call(NM, network.saved_connection, CONNECTION_IFACE, "GetSettings", null, "(a{sa{sv}})", ACTION_TIMEOUT_MS);
                var current = reply.get_child_value(0);
                var settings = new VariantBuilder(new VariantType("a{sa{sv}}"));
                var iter = current.iterator();
                string group;
                Variant values;
                while (iter.next("{s@a{sv}}", out group, out values)) {
                    if (group != "802-11-wireless-security")
                        settings.add("{s@a{sv}}", group, values);
                }
                var security = current.lookup_value("802-11-wireless-security", VariantType.VARDICT);
                settings.add("{sa{sv}}", "802-11-wireless-security", security_settings(network, password, security));
                yield call(NM, network.saved_connection, CONNECTION_IFACE, "Update", new Variant("(a{sa{sv}})", settings), null, ACTION_TIMEOUT_MS);
            } catch (GLib.Error err) {
                action_failed(network.key, panel_error_message(err));
                return;
            }
            actions.clear();
            yield connect_saved(network, true);
        }

        // The security settings for a password, keeping the other keys of the current ones
        private VariantBuilder security_settings(Network network, string password, Variant ? current) {
            var security = new VariantBuilder(VariantType.VARDICT);
            bool has_key_mgmt = false;
            if (current != null) {
                var iter = current.iterator();
                string name;
                Variant value;
                while (iter.next("{sv}", out name, out value)) {
                    if (name == "psk" || name == "psk-flags")
                        continue;
                    has_key_mgmt |= name == "key-mgmt";
                    security.add("{sv}", name, value);
                }
            }
            if (!has_key_mgmt)
                security.add("{sv}", "key-mgmt", new Variant.string(key_management(network.ap.wpa_flags, network.ap.rsn_flags)));
            security.add("{sv}", "psk", new Variant.string(password));
            return security;
        }

        private async void delete_connection(string connection) {
            deleted_connections.add(connection);
            try {
                yield call(NM, connection, CONNECTION_IFACE, "Delete", null, null, ACTION_TIMEOUT_MS);
            } catch (GLib.Error err) {
                // Gone already
            }
        }

        // A join starts: no password given for it yet, and none refused
        private void start_join() {
            answered_connection = null;
            secrets_cancelled = false;
        }

        // Show how joining ended: connected, the password asked for again, or the reason it failed
        private void finish_connect(Network network, Outcome outcome, bool password_typed) {
            if (outcome.connected) {
                action_succeeded();
                request_refresh();
                return;
            }
            // The user went back from the password page NetworkManager asked through: the row stays as it was
            if (secrets_cancelled) {
                secrets_cancelled = false;
                action_succeeded();
                request_refresh();
                return;
            }
            // The password given on the password page for NetworkManager's request was the one refused
            if (answered_connection != null)
                password_typed = true;
            string ? prompt_error = reprompt_error(outcome, password_typed);
            if (prompt_error != null && !left) {
                actions.clear();
                actions_changed();
                stderr.printf("ilia: %s: %s\n", network.name, outcome.reason);
                show_password_view(network, prompt_error);
                return;
            }
            action_failed(network.key, outcome.reason);
        }

        /**
         * The error the password view shows again after joining failed for want of the
         * right password: the password just typed was wrong, or the saved one was not
         * accepted. Null when the failure was for another reason, or there was none: the
         * row says how it ended.
         */
        public static string ? reprompt_error(Outcome outcome, bool password_typed) {
            if (outcome.connected || !outcome.needs_password)
                return null;
            return password_typed ? WRONG_PASSWORD + ". Try again." : "The saved password was not accepted";
        }

        /**
         * Wait until the active connection at path is activated, or deactivated (failed), or
         * until ACTIVATION_TIMEOUT_S passes. The reason comes from the active connection's
         * StateChanged signal and the device's, as NetworkManager reports a failure of the
         * device (such as a rejected password) as "device disconnected" on the connection.
         */
        private async Outcome follow_activation(string path, string device) {
            uint active_reason = 0;
            uint device_reason = 0;
            Outcome ? outcome = null;
            bool waiting = false;
            uint timeout_source = 0;

            SourceFunc resume = follow_activation.callback;
            var done = new GenericArray<Outcome>();
            // The active connection's state: activated or deactivated ends the wait
            uint active_subscription = bus.signal_subscribe(NM, ACTIVE_IFACE, "StateChanged", path, null, DBusSignalFlags.NONE,
                                                            (connection, sender, object_path, iface, signal_name, parameters) => {
                if (!parameters.is_of_type(new VariantType("(uu)")))
                    return;
                uint state;
                parameters.get("(uu)", out state, out active_reason);
                if (state == ACTIVE_STATE_ACTIVATED || state == ACTIVE_STATE_DEACTIVATED) {
                    done.add(state == ACTIVE_STATE_ACTIVATED ? new Outcome(true) : activation_failure(active_reason, device_reason));
                    if (waiting) {
                        waiting = false;
                        resume();
                    }
                }
            });
            // The device's: the reason of a failure (120) or disconnection (30), for the connection's
            uint device_subscription = bus.signal_subscribe(NM, DEVICE_IFACE, "StateChanged", device, null, DBusSignalFlags.NONE,
                                                            (connection, sender, object_path, iface, signal_name, parameters) => {
                if (!parameters.is_of_type(new VariantType("(uuu)")))
                    return;
                uint new_state, old_state, reason;
                parameters.get("(uuu)", out new_state, out old_state, out reason);
                if ((new_state == 120 || new_state == 30) && reason != 0)
                    device_reason = reason;
            });

            // It may have ended before the subscription: read the state once
            try {
                uint state = (yield read_property(NM, path, ACTIVE_IFACE, "State")).get_uint32();
                if (state == ACTIVE_STATE_ACTIVATED && done.length == 0)
                    done.add(new Outcome(true));
                else if (state == ACTIVE_STATE_DEACTIVATED && done.length == 0)
                    done.add(activation_failure(active_reason, device_reason));
            } catch (GLib.Error err) {
                // The active connection is gone already: it was deactivated, for the device's reason
                if (done.length == 0) {
                    try {
                        var reason = yield read_property(NM, device, DEVICE_IFACE, "StateReason");
                        if (reason.is_of_type(new VariantType("(uu)")))
                            device_reason = reason.get_child_value(1).get_uint32();
                    } catch (GLib.Error device_err) {
                    }
                    done.add(activation_failure(active_reason, device_reason));
                }
            }

            if (done.length == 0) {
                waiting = true;
                timeout_source = Timeout.add_seconds(ACTIVATION_TIMEOUT_S, () => {
                    // The password page is waiting for the user, and NetworkManager for it
                    if (secret_request != null)
                        return Source.CONTINUE;
                    timeout_source = 0;
                    done.add(new Outcome(false, "No answer from the network"));
                    if (waiting) {
                        waiting = false;
                        resume();
                    }
                    return Source.REMOVE;
                });
                yield;
            }
            if (timeout_source != 0)
                Source.remove(timeout_source);
            bus.signal_unsubscribe(active_subscription);
            bus.signal_unsubscribe(device_subscription);
            outcome = done[0];
            return outcome;
        }

        /**
         * How a failed activation is described, from NetworkManager's reason for the active
         * connection (NMActiveConnectionStateReason) and, when that only says the device
         * disconnected, the device's reason (NMDeviceStateReason).
         */
        public static Outcome activation_failure(uint active_reason, uint device_reason) {
            switch (active_reason) {
                case 9:  // no secrets
                case 10: // login failed
                    return new Outcome(false, WRONG_PASSWORD, true);
                case 5:  // IP configuration invalid
                    return new Outcome(false, "No network address (DHCP failed)");
                case 6:  // connect timeout
                    return new Outcome(false, "No answer from the network");
                case 2:  // user disconnected
                    return new Outcome(false, "Cancelled");
                case 11: // connection removed
                    return new Outcome(false, "The connection was removed");
                default:
                    break;
            }
            switch (device_reason) {
                case 7:  // no secrets
                case 8:  // supplicant disconnected, as when the 4-way handshake fails
                case 9:  // supplicant configuration failed
                    return new Outcome(false, WRONG_PASSWORD, true);
                case 5:  // IP configuration unavailable
                    return new Outcome(false, "No network address (DHCP failed)");
                case 11: // supplicant timeout
                    return new Outcome(false, "No answer from the network");
                case 53: // SSID not found
                    return new Outcome(false, "Network not found");
                default:
                    return new Outcome(false, "Connection failed");
            }
        }

        // Escape leaves the password page for the list
        public override bool cancel() {
            if (password_key == null)
                return false;
            hide_password_view();
            return true;
        }

        public override void show() {
            if (password_key != null) {
                // Back from the help page: the password page still hides the filter entry
                entry.visible = false;
                entry.sensitive = false;
                password_focus_widget().grab_focus();
            } else {
                base.show();
            }
        }

        /**
         * What a key does on the password page, given whether the focus is in the password
         * field: Tab, Shift+Tab and the up and down arrows move the focus between the field,
         * "Show password", Connect and the back button; Enter, and Space outside the field,
         * press the control that has the focus (Enter in the field connects); any other key
         * goes to the field, which takes the focus back for keys that type.
         */
        public static PasswordKey password_key_action(uint keyval, bool in_field) {
            switch (keyval) {
                case Gdk.Key.Tab:
                case Gdk.Key.KP_Tab:
                case Gdk.Key.Down:
                case Gdk.Key.KP_Down:
                    return PasswordKey.FOCUS_NEXT;
                case Gdk.Key.ISO_Left_Tab:
                case Gdk.Key.Up:
                case Gdk.Key.KP_Up:
                    return PasswordKey.FOCUS_PREVIOUS;
                case Gdk.Key.Return:
                case Gdk.Key.KP_Enter:
                case Gdk.Key.ISO_Enter:
                    return PasswordKey.ACTIVATE;
                case Gdk.Key.space:
                case Gdk.Key.KP_Space:
                    return in_field ? PasswordKey.TYPE : PasswordKey.ACTIVATE;
                default:
                    return PasswordKey.TYPE;
            }
        }

        // The place in a ring of count controls after (step 1) or before (step -1) current
        public static int focus_step(int current, int count, int step) {
            if (count <= 0)
                return 0;
            return ((current + step) % count + count) % count;
        }

        /**
         * Every key goes to the password page while it is shown: it moves the focus between
         * its controls, presses one of them, or edits the password (see password_key_action())
         */
        public override bool take_key(Gdk.EventKey event_key) {
            if (password_key == null)
                return false;
            var controls = password_controls();
            int focused = -1;
            for (int i = 0; i < controls.length; ++i) {
                if (controls[i].has_focus)
                    focused = i;
            }
            bool in_field = focused <= 0; // The field, or nothing yet
            // Shift+Tab may arrive as Tab with Shift held
            uint keyval = event_key.keyval;
            if (keyval == Gdk.Key.Tab && (event_key.state & Gdk.ModifierType.SHIFT_MASK) != 0)
                keyval = Gdk.Key.ISO_Left_Tab;

            var window = password_entry.get_toplevel() as Gtk.Window;
            switch (password_key_action(keyval, in_field)) {
                case PasswordKey.FOCUS_NEXT:
                case PasswordKey.FOCUS_PREVIOUS:
                    int step = password_key_action(keyval, in_field) == PasswordKey.FOCUS_NEXT ? 1 : -1;
                    int next = focus_step(focused < 0 ? 0 : focused, controls.length, step);
                    // Skip a control that cannot be pressed now, as Connect without a valid password
                    for (int tries = 0; tries < controls.length && !controls[next].is_sensitive(); ++tries)
                        next = focus_step(next, controls.length, step);
                    if (window != null)
                        window.focus_visible = true;
                    if (next == 0)
                        password_entry.grab_focus_without_selecting();
                    else
                        controls[next].grab_focus();
                    return true;
                case PasswordKey.ACTIVATE:
                    if (in_field)
                        submit_password();
                    else if (controls[focused] is Gtk.ToggleButton)
                        ((Gtk.ToggleButton) controls[focused]).active = !((Gtk.ToggleButton) controls[focused]).active;
                    else if (controls[focused] is Gtk.Button)
                        ((Gtk.Button) controls[focused]).clicked();
                    return true;
                default:
                    break;
            }
            // Typing goes to the field, wherever the focus was
            unichar typed = Gdk.keyval_to_unicode(keyval);
            bool edits = (typed != 0 && !typed.iscntrl()) || keyval == Gdk.Key.BackSpace || keyval == Gdk.Key.Delete;
            if (!in_field && edits)
                password_entry.grab_focus_without_selecting();
            if (window != null)
                window.propagate_key_event(event_key);
            return true;
        }

        // The controls of the password page in the order Tab goes through them; the field is first
        private Gtk.Widget[] password_controls() {
            return { password_entry, reveal_check, connect_button, back_button };
        }

        // The control to focus when the password page shows again: the field
        private Gtk.Widget password_focus_widget() {
            return password_entry;
        }

        protected override void create_views() {
            // A nested page: a back button to the list and the network it is for, as in GNOME Settings
            back_button = new Gtk.Button();
            var back_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 4);
            back_box.pack_start(new Gtk.Image.from_icon_name("go-previous-symbolic", Gtk.IconSize.BUTTON), false, false, 0);
            back_box.pack_start(new Gtk.Label("Networks"), false, false, 0);
            back_button.add(back_box);
            back_button.relief = Gtk.ReliefStyle.NONE;
            back_button.tooltip_text = "Back to the networks (Escape)";
            back_button.clicked.connect(() => hide_password_view());
            password_breadcrumb = new Gtk.Label(null);
            password_breadcrumb.halign = Gtk.Align.START;
            password_breadcrumb.ellipsize = Pango.EllipsizeMode.END;
            password_breadcrumb.get_style_context().add_class("dim-label");
            var top = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
            top.pack_start(back_button, false, false, 0);
            top.pack_start(password_breadcrumb, true, true, 0);

            password_icon = new Gtk.Image();
            password_icon.icon_size = Gtk.IconSize.DND;
            password_title = new Gtk.Label(null);
            password_title.halign = Gtk.Align.START;
            password_title.ellipsize = Pango.EllipsizeMode.END;
            password_details = new Gtk.Label(null);
            password_details.halign = Gtk.Align.START;
            password_details.get_style_context().add_class("dim-label");

            var titles = new Gtk.Box(Gtk.Orientation.VERTICAL, 2);
            titles.pack_start(password_title, false, false, 0);
            titles.pack_start(password_details, false, false, 0);
            var heading = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 12);
            heading.pack_start(password_icon, false, false, 0);
            heading.pack_start(titles, true, true, 0);

            password_entry = new Gtk.Entry();
            password_entry.visibility = false;
            password_entry.input_purpose = Gtk.InputPurpose.PASSWORD;
            password_entry.placeholder_text = "Password";
            password_entry.activates_default = false;
            password_entry.set_icon_from_icon_name(Gtk.EntryIconPosition.PRIMARY, "dialog-password-symbolic");
            password_entry.set_icon_from_icon_name(Gtk.EntryIconPosition.SECONDARY, "view-reveal-symbolic");
            password_entry.set_icon_activatable(Gtk.EntryIconPosition.SECONDARY, true);
            password_entry.icon_press.connect((position, event) => {
                if (position == Gtk.EntryIconPosition.SECONDARY)
                    set_password_revealed(!password_entry.visibility);
            });
            password_entry.changed.connect(() => {
                connect_button.sensitive = is_valid_password(password_entry.text);
            });
            // A context menu is a popup with its own grab, which would end ilia's
            password_entry.button_press_event.connect((event) => event.button == 3);
            password_entry.popup_menu.connect(() => true);

            reveal_check = new Gtk.CheckButton.with_label("Show password");
            reveal_check.toggled.connect(() => {
                if (reveal_check.active != password_entry.visibility)
                    set_password_revealed(reveal_check.active);
            });

            password_error_label = new Gtk.Label(null);
            password_error_label.halign = Gtk.Align.START;
            password_error = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
            password_error.pack_start(new Gtk.Image.from_icon_name(MARK_FAILED_ICON, Gtk.IconSize.BUTTON), false, false, 0);
            password_error.pack_start(password_error_label, false, false, 0);
            password_error.no_show_all = true;
            password_error_label.show();
            password_error.get_children().foreach((child) => child.show());

            var length_hint = new Gtk.Label("8 to 63 characters, or 64 hexadecimal digits");
            length_hint.halign = Gtk.Align.START;
            length_hint.xalign = 0;
            length_hint.wrap = true;
            length_hint.get_style_context().add_class("dim-label");

            connect_button = new Gtk.Button.with_label("Connect");
            connect_button.sensitive = false;
            connect_button.get_style_context().add_class("suggested-action");
            connect_button.clicked.connect(() => submit_password());
            var buttons = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
            buttons.halign = Gtk.Align.END;
            buttons.pack_start(connect_button, false, false, 0);

            var body = new Gtk.Box(Gtk.Orientation.VERTICAL, 10);
            body.margin = 12;
            body.margin_top = 6;
            body.pack_start(heading, false, false, 0);
            body.pack_start(password_entry, false, false, 0);
            body.pack_start(reveal_check, false, false, 0);
            body.pack_start(password_error, false, false, 0);
            body.pack_start(length_hint, false, false, 0);
            body.pack_start(buttons, false, false, 0);

            password_view = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
            password_view.margin_top = 4;
            password_view.margin_start = 4;
            password_view.pack_start(top, false, false, 0);
            password_view.pack_start(body, false, false, 0);
            password_view.show_all();
            add_view(password_view, "password");
        }

        private void set_password_revealed(bool revealed) {
            password_entry.visibility = revealed;
            password_entry.set_icon_from_icon_name(Gtk.EntryIconPosition.SECONDARY, revealed ? "view-conceal-symbolic" : "view-reveal-symbolic");
            if (reveal_check.active != revealed)
                reveal_check.active = revealed;
        }

        /**
         * Ask for the password of the network on a page of its own, nested under the list,
         * with error (such as a wrong password) under the field. The field starts empty.
         */
        private void show_password_view(Network network, string ? error) {
            password_key = network.key;
            password_breadcrumb.label = "Wi-Fi  ›  %s".printf(network.name);
            password_icon.icon_name = signal_icon(network.ap.strength);
            password_title.set_markup("<b>%s</b>".printf(Markup.escape_text("Password for “%s”".printf(network.name))));
            password_details.label = "%s · Signal %u%%".printf(security_label(network.ap.flags, network.ap.wpa_flags, network.ap.rsn_flags), network.ap.strength);
            if (error != null) {
                password_error_label.label = error;
                password_error.show();
            } else {
                password_error.hide();
            }
            password_entry.text = "";
            set_password_revealed(false);
            connect_button.sensitive = is_valid_password(password_entry.text);
            show_view("password");
            password_entry.grab_focus();
        }

        // Back to the list, the network of the password page highlighted; a request from NetworkManager is cancelled
        private void hide_password_view() {
            string ? key = password_key;
            password_key = null;
            password_entry.text = "";
            show_view("list");
            highlight(key);
            answer_secret_request(null);
        }

        // Connect with the password typed; an invalid one says why and stays
        private void submit_password() {
            if (password_key == null)
                return;
            string password = password_entry.text;
            if (!is_valid_password(password)) {
                password_error_label.label = "A password has 8 to 63 characters, or 64 hexadecimal digits";
                password_error.show();
                return;
            }
            // NetworkManager asked for it: the join it is part of goes on
            if (secret_request != null) {
                var request = secret_request;
                secret_request = null;
                hide_password_view();
                secret_request = request;
                answer_secret_request(password);
                return;
            }
            var network = networks.lookup(password_key);
            if (network == null) {
                password_error_label.label = "The network is out of range";
                password_error.show();
                return;
            }
            if (actions.running)
                return;
            hide_password_view();
            if (network.saved_connection != null && !deleted_connections.contains(network.saved_connection))
                update_and_connect.begin(network, password);
            else
                connect_new.begin(network, password);
        }

        /**
         * The state of a network that is neither active nor saved, from the flags of its access
         * point: Open without privacy and with no WPA or RSN flags; Enterprise with 802.1X key
         * management and neither PSK nor SAE; Secured otherwise.
         */
        public static string security_state(uint flags, uint wpa_flags, uint rsn_flags) {
            uint security = wpa_flags | rsn_flags;
            if ((flags & AP_FLAGS_PRIVACY) == 0 && wpa_flags == 0 && rsn_flags == 0)
                return STATE_OPEN;
            if ((security & AP_SEC_KEY_MGMT_802_1X) != 0 && (security & (AP_SEC_KEY_MGMT_PSK | AP_SEC_KEY_MGMT_SAE)) == 0)
                return STATE_ENTERPRISE;
            return STATE_SECURED;
        }

        /**
         * The security of a network as people know it: Open, WEP, WPA, WPA2, WPA3, a pair of
         * them when both are offered (WPA/WPA2, WPA2/WPA3), or Enterprise.
         */
        public static string security_label(uint flags, uint wpa_flags, uint rsn_flags) {
            switch (security_state(flags, wpa_flags, rsn_flags)) {
                case STATE_OPEN:
                    return "Open";
                case STATE_ENTERPRISE:
                    return "Enterprise";
                default:
                    break;
            }
            if (wpa_flags == 0 && rsn_flags == 0)
                return "WEP";
            bool wpa = wpa_flags != 0;
            bool wpa2 = (rsn_flags & AP_SEC_KEY_MGMT_PSK) != 0;
            bool wpa3 = (rsn_flags & AP_SEC_KEY_MGMT_SAE) != 0;
            if (wpa2 && wpa3)
                return "WPA2/WPA3";
            if (wpa3)
                return "WPA3";
            if (wpa && wpa2)
                return "WPA/WPA2";
            if (wpa2 || rsn_flags != 0)
                return "WPA2";
            return "WPA";
        }

        // The state shown after the security: connected, connecting or saved; nothing for the others
        public static string ? state_label(string state) {
            switch (state) {
                case STATE_CONNECTED:
                    return "Connected";
                case STATE_CONNECTING:
                    return "Connecting…";
                case STATE_SAVED:
                    return "Saved";
                default:
                    return null;
            }
        }

        // The icon of a signal strength, in the steps GNOME uses
        public static string signal_icon(uint strength) {
            if (strength > 80)
                return "network-wireless-signal-excellent-symbolic";
            if (strength > 55)
                return "network-wireless-signal-good-symbolic";
            if (strength > 30)
                return "network-wireless-signal-ok-symbolic";
            if (strength > 5)
                return "network-wireless-signal-weak-symbolic";
            return "network-wireless-signal-none-symbolic";
        }

        /**
         * The key management for a password: sae when only SAE is offered (RSN SAE, and PSK
         * in neither WPA nor RSN), wpa-psk otherwise.
         */
        public static string key_management(uint wpa_flags, uint rsn_flags) {
            if ((rsn_flags & AP_SEC_KEY_MGMT_SAE) != 0 && ((wpa_flags | rsn_flags) & AP_SEC_KEY_MGMT_PSK) == 0)
                return "sae";
            return "wpa-psk";
        }

        // A passphrase of 8 to 63 characters, or a key of exactly 64 hexadecimal digits
        public static bool is_valid_password(string password) {
            int length = password.char_count();
            if (length >= 8 && length <= 63)
                return true;
            if (length != 64)
                return false;
            for (int i = 0; i < password.length; ++i) {
                if (!password[i].isxdigit())
                    return false;
            }
            return true;
        }

        // The SSID as text: UTF-8, with every invalid sequence replaced by U+FFFD
        public static string ssid_name(Bytes ssid) {
            unowned uint8[] data = ssid.get_data();
            if (data == null || data.length == 0)
                return "";
            return ((string) data).make_valid((ssize_t) data.length);
        }

        // Identifies a network by the bytes of its SSID
        private static string ssid_key(Bytes ssid) {
            var key = new StringBuilder("ssid:");
            unowned uint8[] data = ssid.get_data();
            if (data != null) {
                foreach (uint8 byte in data)
                    key.append_printf("%02x", byte);
            }
            return key.str;
        }

        // Active networks first, then the strongest, then by name in code point order
        private static int compare_networks(Network a, Network b) {
            bool a_active = a.active_connection != null;
            bool b_active = b.active_connection != null;
            if (a_active != b_active)
                return a_active ? -1 : 1;
            if (a.ap.strength != b.ap.strength)
                return a.ap.strength > b.ap.strength ? -1 : 1;
            int by_name = strcmp(a.name, b.name);
            if (by_name != 0)
                return by_name;
            return strcmp(a.key, b.key);
        }

        private static bool has_path(GenericArray<string> paths, string path) {
            foreach (var candidate in paths.data) {
                if (candidate == path)
                    return true;
            }
            return false;
        }

        private static string[] object_paths(Variant array) {
            string[] paths = {};
            var iter = array.iterator();
            Variant ? child;
            while ((child = iter.next_value()) != null)
                paths += child.get_string();
            return paths;
        }

        private static uint uint_value(Variant props, string name) {
            var value = props.lookup_value(name, VariantType.UINT32);
            return value != null ? value.get_uint32() : 0;
        }
    }
}
