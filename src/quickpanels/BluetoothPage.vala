namespace Ilia {
    /**
     * Connects and disconnects Bluetooth devices through BlueZ on the system bus.
     *
     * The devices listed are those that are set up (paired or trusted) or connected, or
     * that have a name. Each shows the state GNOME Settings shows for it: Connected,
     * Disconnected or Not Set Up.
     * While the panel is open the powered adapters that were not looking for devices do;
     * they stop again before the launcher leaves.
     */
    class BluetoothPage : QuickPanelPage {
        private const string BLUEZ = "org.bluez";
        private const string ADAPTER_IFACE = "org.bluez.Adapter1";
        private const string DEVICE_IFACE = "org.bluez.Device1";
        private const string BATTERY_IFACE = "org.bluez.Battery1";
        // Connecting pages the device for about five seconds, pairing may wait for a confirmation on it
        private const int CONNECT_TIMEOUT_MS = 30000;
        private const int PAIR_TIMEOUT_MS = 60000;

        private const string NO_ADAPTER = "No Bluetooth adapter";
        // With every adapter off the only row is the action that turns them on, which says why it is there
        private const string POWERED_OFF = "Turn Bluetooth on";
        private const string POWERED_OFF_KEY = "status:" + POWERED_OFF;

        // The states GNOME Settings shows for a device (gnome-bluetooth's BluetoothSettingsRow)
        public const string STATE_CONNECTED = "Connected";
        public const string STATE_DISCONNECTED = "Disconnected";
        public const string STATE_NOT_SET_UP = "Not Set Up";

        public class Device {
            public string path;
            public string address;
            public string alias;
            public string icon = "";
            public bool paired;
            public bool trusted;
            public bool connected;
            public int battery = -1;

            /**
             * Set up: paired or trusted, as GNOME Settings counts it. A set-up device is
             * connected again with Connect; any other is paired first.
             */
            public bool set_up() {
                return paired || trusted;
            }

            // Connected as GNOME Settings shows it: a device that is not set up is "Not Set Up" even while connected
            public bool shown_connected() {
                return set_up() && connected;
            }

            // 0: set up and connected, 1: set up, 2: the rest; GNOME Settings' order
            public int group() {
                return set_up() ? (connected ? 0 : 1) : 2;
            }

            /**
             * The state as GNOME Settings shows it: "Connected" or "Disconnected" for a set-up
             * device (Paired in BlueZ says it was paired once, not that it is connected now),
             * "Not Set Up" for the others.
             */
            public string state() {
                if (!set_up())
                    return STATE_NOT_SET_UP;
                return connected ? STATE_CONNECTED : STATE_DISCONNECTED;
            }
        }

        // The devices of the last reading, by address, and the adapters
        private HashTable<string, Device> devices = new HashTable<string, Device>(str_hash, str_equal);
        private GenericArray<string> adapters = new GenericArray<string>();
        // The adapters this panel started discovery on, to stop it on exactly those
        private GenericArray<string> discovering = new GenericArray<string>();
        private bool discovery_started = false;

        public override string get_name() {
            return "<u>B</u>luetooth";
        }

        public override string get_icon_name() {
            return "bluetooth-symbolic";
        }

        public override string get_help() {
            return "This page lists Bluetooth devices, with their kind, state and battery level. Enter disconnects the highlighted device when it is connected, connects it when it is set up (paired), and pairs and connects it otherwise. The row shows the progress and the result, and ilia stays open. When Bluetooth is off the only row is \"Turn Bluetooth on\".";
        }


        protected override string get_filter_placeholder() {
            return "Filter devices";
        }

        public override char get_keybinding() {
            return 'b';
        }

        public override HashTable<string, string> ? get_keybindings() {
            var keybindings = new HashTable<string, string ?>(str_hash, str_equal);
            keybindings.set("enter", "Connect or Disconnect Device");
            return keybindings;
        }

        protected override async void start() {
            if (bus == null || !yield has_owner(BLUEZ)) {
                set_status(NO_ADAPTER, "bluetooth-disabled-symbolic", "BlueZ is not running");
                return;
            }
            follow_service(BLUEZ);
            yield refresh();
        }

        protected override async GenericArray<PanelRow> ? read_rows() {
            Variant objects;
            try {
                var reply = yield call(BLUEZ, "/", OBJECT_MANAGER_IFACE, "GetManagedObjects", null, "(a{oa{sa{sv}}})");
                objects = reply.get_child_value(0);
            } catch (GLib.Error err) {
                return null;
            }

            var found_adapters = new GenericArray<string>();
            var to_discover = new GenericArray<string>();
            bool any_powered = false;
            var found = new GenericArray<Device>();

            var iter = objects.iterator();
            string path;
            Variant interfaces;
            while (iter.next("{o@a{sa{sv}}}", out path, out interfaces)) {
                var adapter = interfaces.lookup_value(ADAPTER_IFACE, VariantType.VARDICT);
                if (adapter != null) {
                    found_adapters.add(path);
                    bool powered = bool_value(adapter, "Powered");
                    any_powered |= powered;
                    if (powered && !bool_value(adapter, "Discovering"))
                        to_discover.add(path);
                }

                var props = interfaces.lookup_value(DEVICE_IFACE, VariantType.VARDICT);
                if (props == null)
                    continue;
                var device = new Device();
                device.path = path;
                device.paired = bool_value(props, "Paired");
                device.trusted = bool_value(props, "Trusted");
                device.connected = bool_value(props, "Connected");
                bool named = props.lookup_value("Name", null) != null;
                if (!device.set_up() && !device.connected && !named)
                    continue;
                device.address = string_value(props, "Address") ?? path;
                device.alias = string_value(props, "Alias") ?? string_value(props, "Name") ?? device.address;
                device.icon = string_value(props, "Icon") ?? "";
                var battery = interfaces.lookup_value(BATTERY_IFACE, VariantType.VARDICT);
                if (battery != null) {
                    var percentage = battery.lookup_value("Percentage", VariantType.BYTE);
                    if (percentage != null)
                        device.battery = percentage.get_byte();
                }
                found.add(device);
            }

            // When the panel opens, the powered adapters that are not discovering start
            if (!discovery_started) {
                discovery_started = true;
                foreach (var adapter in to_discover.data)
                    start_discovery.begin(adapter);
            }

            adapters = found_adapters;
            devices = new HashTable<string, Device>(str_hash, str_equal);
            var rows = new GenericArray<PanelRow>();
            if (found_adapters.length == 0) {
                rows.add(new PanelRow.status_row(NO_ADAPTER, "bluetooth-disabled-symbolic"));
                return rows;
            }
            if (!any_powered) {
                rows.add(new PanelRow.status_row(POWERED_OFF, "bluetooth-disabled-symbolic", "Bluetooth is off"));
                return rows;
            }

            found.sort(compare_devices);
            foreach (var device in found.data) {
                devices.insert(device.address, device);
                string[] details = { device_kind(device.icon), device.state() };
                if (device.battery >= 0)
                    details += "Battery %d%%".printf(device.battery);
                rows.add(new PanelRow(device.address, device.alias, device_icon(device.icon), details,
                                      device.battery >= 0 ? battery_icon(device.battery) : "", device.shown_connected()));
            }
            return rows;
        }

        // Counted as started while the call is out, since the launcher may leave before the reply
        private async void start_discovery(string adapter) {
            discovering.add(adapter);
            try {
                yield call(BLUEZ, adapter, ADAPTER_IFACE, "StartDiscovery", null, null, ACTION_TIMEOUT_MS);
            } catch (GLib.Error err) {
                // An error reply means it did not start; with no reply it may have
                if (!(err is IOError.TIMED_OUT))
                    remove_path(discovering, adapter);
            }
        }

        /**
         * Remove the first entry equal to path. GenericArray.remove() compares pointers, and
         * the array holds its own copies of the strings.
         */
        public static bool remove_path(GenericArray<string> paths, string path) {
            uint index;
            if (!paths.find_with_equal_func(path, str_equal, out index))
                return false;
            paths.remove_index(index);
            return true;
        }

        // Stop discovery where this panel started it. The launcher is leaving: do not wait for replies
        protected override void leaving() {
            if (bus == null || discovering.length == 0)
                return;
            foreach (var adapter in discovering.data) {
                var message = new DBusMessage.method_call(BLUEZ, adapter, ADAPTER_IFACE, "StopDiscovery");
                message.set_flags(DBusMessageFlags.NO_REPLY_EXPECTED);
                try {
                    bus.send_message(message, DBusSendMessageFlags.NONE, null);
                } catch (GLib.Error err) {
                }
            }
            discovering = new GenericArray<string>();
            try {
                bus.flush_sync(null);
            } catch (GLib.Error err) {
            }
        }

        protected override async void activate(string key) {
            if (key == POWERED_OFF_KEY) {
                yield power_on(key);
                return;
            }

            var device = devices.lookup(key);
            if (device == null)
                return;

            string message = device.connected ? "Disconnecting…" : (device.set_up() ? "Connecting…" : "Pairing…");
            if (!begin_action(key, message))
                return;
            try {
                if (device.connected) {
                    yield call(BLUEZ, device.path, DEVICE_IFACE, "Disconnect", null, null, CONNECT_TIMEOUT_MS);
                } else if (device.set_up()) {
                    yield call(BLUEZ, device.path, DEVICE_IFACE, "Connect", null, null, CONNECT_TIMEOUT_MS);
                } else {
                    // Each step waits for the previous one; the first error ends the sequence
                    yield call(BLUEZ, device.path, DEVICE_IFACE, "Pair", null, null, PAIR_TIMEOUT_MS);
                    yield write_property(BLUEZ, device.path, DEVICE_IFACE, "Trusted", new Variant.boolean(true));
                    action_progress("Connecting…");
                    yield call(BLUEZ, device.path, DEVICE_IFACE, "Connect", null, null, CONNECT_TIMEOUT_MS);
                }
                action_succeeded();
                request_refresh();
            } catch (GLib.Error err) {
                action_failed(key, bluez_error_message(err));
            }
        }

        // Power every adapter on, all at once; one failure is reported
        private async void power_on(string key) {
            if (adapters.length == 0 || !begin_action(key, "Turning Bluetooth on…"))
                return;
            int pending = adapters.length;
            GLib.Error ? failure = null;
            foreach (var adapter in adapters.data) {
                write_property.begin(BLUEZ, adapter, ADAPTER_IFACE, "Powered", new Variant.boolean(true), (obj, res) => {
                    try {
                        write_property.end(res);
                    } catch (GLib.Error err) {
                        if (failure == null)
                            failure = err.copy();
                    }
                    if (--pending == 0)
                        power_on.callback();
                });
            }
            yield;
            if (failure != null)
                action_failed(key, panel_error_message(failure));
            else
                action_succeeded();
        }

        /**
         * Why a call to a device failed, in a few words: from BlueZ's error name and message
         * (org.bluez.Error.Failed carries the kernel's or the profile's reason as text), or
         * as panel_error_message() puts it.
         */
        public static string bluez_error_message(GLib.Error err) {
            string ? remote = DBusError.get_remote_error(err);
            var copy = err.copy();
            DBusError.strip_remote_error(copy);
            string text = copy.message.down();
            switch (remote ?? "") {
                case "org.bluez.Error.AuthenticationFailed":
                    return "Pairing failed";
                case "org.bluez.Error.AuthenticationRejected":
                    return "Pairing rejected on the device";
                case "org.bluez.Error.AuthenticationCanceled":
                    return "Pairing cancelled";
                case "org.bluez.Error.AuthenticationTimeout":
                    return "Pairing timed out";
                case "org.bluez.Error.ConnectionAttemptFailed":
                    return "Device not reachable";
                case "org.bluez.Error.NotReady":
                    return "Bluetooth is not ready";
                case "org.bluez.Error.InProgress":
                    return "Already in progress";
                case "org.bluez.Error.DoesNotExist":
                    return "The device is gone";
                case "org.bluez.Error.NotSupported":
                case "org.bluez.Error.NotAvailable":
                    return "Not supported by the device";
                case "org.bluez.Error.Failed":
                    if (text.contains("page-timeout") || text.contains("page timeout") || text.contains("host is down")
                        || text.contains("abort-by-local") || text.contains("connection-refused") || text.contains("timed out"))
                        return "Device not reachable";
                    if (text.contains("profile-unavailable") || text.contains("protocol not available"))
                        return "No supported profile on the device";
                    break;
                default:
                    break;
            }
            return panel_error_message(err);
        }

        // The kind of a device, from the icon name BlueZ gives it
        public static string device_kind(string icon) {
            switch (icon) {
                case "audio-headset":
                    return "Headset";
                case "audio-headphones":
                    return "Headphones";
                case "audio-card":
                    return "Speaker";
                case "input-keyboard":
                    return "Keyboard";
                case "input-mouse":
                    return "Mouse";
                case "input-tablet":
                    return "Tablet";
                case "input-gaming":
                    return "Game controller";
                case "phone":
                    return "Phone";
                case "computer":
                    return "Computer";
                case "camera-video":
                case "camera-photo":
                    return "Camera";
                case "printer":
                    return "Printer";
                default:
                    return "Device";
            }
        }

        // The symbolic icon of a device, from the icon name BlueZ gives it
        public static string device_icon(string icon) {
            switch (icon) {
                case "audio-headset":
                case "audio-headphones":
                case "input-keyboard":
                case "input-mouse":
                case "input-tablet":
                case "input-gaming":
                case "phone":
                case "computer":
                case "camera-video":
                case "camera-photo":
                case "printer":
                    return icon + "-symbolic";
                case "audio-card":
                    return "audio-speakers-symbolic";
                default:
                    return "bluetooth-symbolic";
            }
        }

        // The icon of a battery level, in steps of ten as the icon theme has them
        public static string battery_icon(int percentage) {
            int level = (percentage.clamp(0, 100) + 5) / 10 * 10;
            return "battery-level-%d-symbolic".printf(level);
        }

        /**
         * As GNOME Settings orders them: set-up devices first, the connected ones ahead,
         * then the rest; within each group by name ignoring case (case-folded, code point
         * order), then by address.
         */
        public static int compare_devices(Device a, Device b) {
            if (a.group() != b.group())
                return a.group() < b.group() ? -1 : 1;
            int by_name = strcmp(a.alias.casefold(), b.alias.casefold());
            if (by_name != 0)
                return by_name;
            return strcmp(a.address, b.address);
        }

        private static bool bool_value(Variant props, string name) {
            var value = props.lookup_value(name, VariantType.BOOLEAN);
            return value != null && value.get_boolean();
        }

        private static string ? string_value(Variant props, string name) {
            var value = props.lookup_value(name, VariantType.STRING);
            return value != null ? value.get_string() : null;
        }
    }
}
