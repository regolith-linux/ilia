using GLib;

Bytes bytes_of(uint8[] data) {
    return new Bytes(data);
}

// Open, Enterprise and Secured come from the privacy flag and the WPA and RSN flags of the access point
void test_security_state() {
    assert (Ilia.WifiPage.security_state(0, 0, 0) == "Open");
    assert (Ilia.WifiPage.security_state(1, 0, 0) == "Secured");
    assert (Ilia.WifiPage.security_state(0, 0x100, 0) == "Secured");
    assert (Ilia.WifiPage.security_state(0, 0, 0x200) == "Enterprise");
    assert (Ilia.WifiPage.security_state(0, 0x200, 0) == "Enterprise");
    assert (Ilia.WifiPage.security_state(1, 0x200, 0x400) == "Secured");
    assert (Ilia.WifiPage.security_state(1, 0x300, 0) == "Secured");
}

// The security as people know it, shown on the row
void test_security_label() {
    assert (Ilia.WifiPage.security_label(0, 0, 0) == "Open");
    assert (Ilia.WifiPage.security_label(1, 0, 0) == "WEP");
    assert (Ilia.WifiPage.security_label(1, 0x100, 0) == "WPA");
    assert (Ilia.WifiPage.security_label(1, 0, 0x100) == "WPA2");
    assert (Ilia.WifiPage.security_label(1, 0x100, 0x100) == "WPA/WPA2");
    assert (Ilia.WifiPage.security_label(1, 0, 0x400) == "WPA3");
    assert (Ilia.WifiPage.security_label(1, 0, 0x500) == "WPA2/WPA3");
    assert (Ilia.WifiPage.security_label(1, 0, 0x200) == "Enterprise");
}

// The state follows the security on the row only when there is one to tell
void test_state_label() {
    assert (Ilia.WifiPage.state_label("Connected") == "Connected");
    assert (Ilia.WifiPage.state_label("Connecting") == "Connecting…");
    assert (Ilia.WifiPage.state_label("Saved") == "Saved");
    assert (Ilia.WifiPage.state_label("Open") == null);
    assert (Ilia.WifiPage.state_label("Secured") == null);
}

void test_signal_icon() {
    assert (Ilia.WifiPage.signal_icon(100) == "network-wireless-signal-excellent-symbolic");
    assert (Ilia.WifiPage.signal_icon(81) == "network-wireless-signal-excellent-symbolic");
    assert (Ilia.WifiPage.signal_icon(80) == "network-wireless-signal-good-symbolic");
    assert (Ilia.WifiPage.signal_icon(56) == "network-wireless-signal-good-symbolic");
    assert (Ilia.WifiPage.signal_icon(55) == "network-wireless-signal-ok-symbolic");
    assert (Ilia.WifiPage.signal_icon(30) == "network-wireless-signal-weak-symbolic");
    assert (Ilia.WifiPage.signal_icon(5) == "network-wireless-signal-none-symbolic");
}

// SAE only when RSN offers it and neither WPA nor RSN offers PSK
void test_key_management() {
    assert (Ilia.WifiPage.key_management(0, 0x400) == "sae");
    assert (Ilia.WifiPage.key_management(0x400, 0) == "wpa-psk");
    assert (Ilia.WifiPage.key_management(0x100, 0x400) == "wpa-psk");
    assert (Ilia.WifiPage.key_management(0, 0x500) == "wpa-psk");
    assert (Ilia.WifiPage.key_management(0x100, 0x100) == "wpa-psk");
}

// 8 to 63 characters, counted as characters, or exactly 64 hexadecimal digits
void test_password() {
    assert (!Ilia.WifiPage.is_valid_password(""));
    assert (!Ilia.WifiPage.is_valid_password("1234567"));
    assert (Ilia.WifiPage.is_valid_password("12345678"));
    assert (Ilia.WifiPage.is_valid_password(string.nfill(63, 'z')));
    assert (!Ilia.WifiPage.is_valid_password(string.nfill(64, 'z')));
    assert (Ilia.WifiPage.is_valid_password(string.nfill(64, 'a')));
    assert (Ilia.WifiPage.is_valid_password("Ab09Ab09Ab09Ab09Ab09Ab09Ab09Ab09Ab09Ab09Ab09Ab09Ab09Ab09Ab09Ab09"));
    assert (!Ilia.WifiPage.is_valid_password(string.nfill(65, 'a')));
    var accented = new StringBuilder();
    for (int i = 0; i < 63; ++i)
        accented.append("é");
    assert (Ilia.WifiPage.is_valid_password(accented.str));
    assert (!Ilia.WifiPage.is_valid_password("ééééééé"));
}

// NetworkManager's reasons, for the connection and else for the device, in a few words
void test_activation_failure() {
    var no_secrets = Ilia.WifiPage.activation_failure(9, 0);
    assert (!no_secrets.connected && no_secrets.needs_password && no_secrets.reason == "Wrong password");
    // The connection only says the device disconnected; the device says the handshake failed
    var handshake = Ilia.WifiPage.activation_failure(3, 8);
    assert (handshake.needs_password && handshake.reason == "Wrong password");
    assert (Ilia.WifiPage.activation_failure(3, 7).needs_password);
    var not_found = Ilia.WifiPage.activation_failure(3, 53);
    assert (!not_found.needs_password && not_found.reason == "Network not found");
    assert (Ilia.WifiPage.activation_failure(6, 0).reason == "No answer from the network");
    assert (Ilia.WifiPage.activation_failure(5, 0).reason == "No network address (DHCP failed)");
    assert (Ilia.WifiPage.activation_failure(3, 5).reason == "No network address (DHCP failed)");
    assert (Ilia.WifiPage.activation_failure(2, 0).reason == "Cancelled");
    var unknown = Ilia.WifiPage.activation_failure(0, 0);
    assert (!unknown.connected && !unknown.needs_password && unknown.reason == "Connection failed");
}

/*
 * The password flow: a wrong password typed in the password view brings the view back
 * with the error; a saved password that is not accepted asks for it; any other failure,
 * or success, ends on the row instead
 */
void test_password_reprompt() {
    var wrong = Ilia.WifiPage.activation_failure(9, 0);
    assert (Ilia.WifiPage.reprompt_error(wrong, true) == "Wrong password. Try again.");
    assert (Ilia.WifiPage.reprompt_error(wrong, false) == "The saved password was not accepted");
    assert (Ilia.WifiPage.reprompt_error(Ilia.WifiPage.activation_failure(3, 53), true) == null);
    assert (Ilia.WifiPage.reprompt_error(new Ilia.WifiPage.Outcome(true), true) == null);
}

/*
 * The password page is used from the keyboard alone: Tab, Shift+Tab and the arrows move
 * between its controls, Enter presses the focused one (connects in the field), Space
 * presses a control but types in the field, and other keys type
 */
void test_password_keys() {
    var next = Ilia.WifiPage.PasswordKey.FOCUS_NEXT;
    var previous = Ilia.WifiPage.PasswordKey.FOCUS_PREVIOUS;
    var activate = Ilia.WifiPage.PasswordKey.ACTIVATE;
    var type = Ilia.WifiPage.PasswordKey.TYPE;
    assert (Ilia.WifiPage.password_key_action(Gdk.Key.Tab, true) == next);
    assert (Ilia.WifiPage.password_key_action(Gdk.Key.Down, false) == next);
    assert (Ilia.WifiPage.password_key_action(Gdk.Key.ISO_Left_Tab, true) == previous);
    assert (Ilia.WifiPage.password_key_action(Gdk.Key.Up, false) == previous);
    assert (Ilia.WifiPage.password_key_action(Gdk.Key.Return, true) == activate);
    assert (Ilia.WifiPage.password_key_action(Gdk.Key.KP_Enter, false) == activate);
    assert (Ilia.WifiPage.password_key_action(Gdk.Key.space, false) == activate);
    assert (Ilia.WifiPage.password_key_action(Gdk.Key.space, true) == type);
    assert (Ilia.WifiPage.password_key_action('a', true) == type);
    assert (Ilia.WifiPage.password_key_action(Gdk.Key.Left, true) == type);
    assert (Ilia.WifiPage.password_key_action(Gdk.Key.BackSpace, false) == type);
}

// The focus goes round the controls in both directions
void test_focus_step() {
    assert (Ilia.WifiPage.focus_step(0, 4, 1) == 1);
    assert (Ilia.WifiPage.focus_step(3, 4, 1) == 0);
    assert (Ilia.WifiPage.focus_step(0, 4, -1) == 3);
    assert (Ilia.WifiPage.focus_step(2, 4, -1) == 1);
    assert (Ilia.WifiPage.focus_step(0, 0, 1) == 0);
}

/*
 * As NetworkManager's secret agent ilia asks only for the password of a WPA or WPA3
 * personal network, and only when NetworkManager lets it ask the user; anything else goes
 * to the next agent
 */
void test_asks_for_secrets() {
    uint interactive = Ilia.WifiPage.SECRETS_ALLOW_INTERACTION;
    assert (Ilia.WifiPage.asks_for_secrets("802-11-wireless-security", "wpa-psk", interactive));
    assert (Ilia.WifiPage.asks_for_secrets("802-11-wireless-security", "sae", interactive | Ilia.WifiPage.SECRETS_REQUEST_NEW));
    assert (!Ilia.WifiPage.asks_for_secrets("802-11-wireless-security", "wpa-psk", 0));
    assert (!Ilia.WifiPage.asks_for_secrets("802-11-wireless-security", "wpa-eap", interactive));
    assert (!Ilia.WifiPage.asks_for_secrets("802-11-wireless-security", "none", interactive));
    assert (!Ilia.WifiPage.asks_for_secrets("802-1x", "wpa-psk", interactive));
    assert (!Ilia.WifiPage.asks_for_secrets("vpn", "", interactive));
}

/*
 * A first request shows no error; a request for a new password says the saved one was
 * refused, or that the one just typed in ilia was wrong
 */
void test_secret_prompt_error() {
    uint interactive = Ilia.WifiPage.SECRETS_ALLOW_INTERACTION;
    uint renew = interactive | Ilia.WifiPage.SECRETS_REQUEST_NEW;
    assert (Ilia.WifiPage.secret_prompt_error(interactive, false) == null);
    assert (Ilia.WifiPage.secret_prompt_error(renew, false) == "The saved password was not accepted");
    assert (Ilia.WifiPage.secret_prompt_error(renew, true) == "Wrong password. Try again.");
}

// Invalid UTF-8 in an SSID shows as U+FFFD
void test_ssid_name() {
    assert (Ilia.WifiPage.ssid_name(bytes_of("Café".data)) == "Café");
    assert (Ilia.WifiPage.ssid_name(bytes_of({ 0xff, 0xfe, 0xfd })) == "\xef\xbf\xbd\xef\xbf\xbd\xef\xbf\xbd");
    assert (Ilia.WifiPage.ssid_name(bytes_of({})) == "");
}

Ilia.BluetoothPage.Device device(string alias, string address, bool paired, bool connected, bool trusted = false) {
    var result = new Ilia.BluetoothPage.Device();
    result.alias = alias;
    result.address = address;
    result.paired = paired;
    result.connected = connected;
    result.trusted = trusted;
    return result;
}

// Set up and connected, then set up, then the rest, as GNOME Settings; by case-folded name, then address
void test_device_order() {
    var devices = new GenericArray<Ilia.BluetoothPage.Device>();
    devices.add(device("Phone", "AA:04", false, false));
    devices.add(device("STRASSE", "AA:02", true, false));
    devices.add(device("Straße", "AA:01", true, false));
    devices.add(device("zebra", "AA:05", true, true));
    devices.add(device("strasse", "AA:03", false, true));
    devices.add(device("mouse", "AA:07", false, true, true));
    devices.sort(Ilia.BluetoothPage.compare_devices);
    string[] order = {};
    foreach (var item in devices.data)
        order += item.alias;
    assert (string.joinv(",", order) == "mouse,zebra,Straße,STRASSE,Phone,strasse");
}

/*
 * The states GNOME Settings shows: a device paired in the past and not connected now is
 * "Disconnected", not "Paired"; trusted counts as set up; a device that is not set up is
 * "Not Set Up", and has no check mark, even while connected
 */
void test_device_state() {
    var paired_before = device("Headphones", "AA:01", true, false);
    assert (paired_before.state() == "Disconnected");
    assert (!paired_before.shown_connected());
    var connected = device("Headphones", "AA:01", true, true);
    assert (connected.state() == "Connected" && connected.shown_connected());
    assert (device("Mouse", "AA:02", false, false, true).state() == "Disconnected");
    assert (device("Mouse", "AA:02", false, true, true).state() == "Connected");
    assert (device("x", "AA:06", false, false).state() == "Not Set Up");
    var unknown_connected = device("x", "AA:06", false, true);
    assert (unknown_connected.state() == "Not Set Up" && !unknown_connected.shown_connected());
}

// The kind and icon of a device come from BlueZ's icon name; unknown ones are a Bluetooth device
void test_device_kind() {
    assert (Ilia.BluetoothPage.device_kind("audio-headset") == "Headset");
    assert (Ilia.BluetoothPage.device_icon("audio-headset") == "audio-headset-symbolic");
    assert (Ilia.BluetoothPage.device_kind("audio-card") == "Speaker");
    assert (Ilia.BluetoothPage.device_icon("audio-card") == "audio-speakers-symbolic");
    assert (Ilia.BluetoothPage.device_kind("input-keyboard") == "Keyboard");
    assert (Ilia.BluetoothPage.device_kind("") == "Device");
    assert (Ilia.BluetoothPage.device_icon("") == "bluetooth-symbolic");
    assert (Ilia.BluetoothPage.device_icon("unknown-thing") == "bluetooth-symbolic");
}

void test_battery_icon() {
    assert (Ilia.BluetoothPage.battery_icon(80) == "battery-level-80-symbolic");
    assert (Ilia.BluetoothPage.battery_icon(84) == "battery-level-80-symbolic");
    assert (Ilia.BluetoothPage.battery_icon(85) == "battery-level-90-symbolic");
    assert (Ilia.BluetoothPage.battery_icon(3) == "battery-level-0-symbolic");
    assert (Ilia.BluetoothPage.battery_icon(100) == "battery-level-100-symbolic");
}

// BlueZ's errors in a few words; others as the panels report any error
void test_bluez_error_message() {
    var page_timeout = new IOError.DBUS_ERROR("GDBus.Error:org.bluez.Error.Failed: br-connection-page-timeout");
    assert (Ilia.BluetoothPage.bluez_error_message(page_timeout) == "Device not reachable");
    var host_down = new IOError.DBUS_ERROR("GDBus.Error:org.bluez.Error.Failed: Host is down");
    assert (Ilia.BluetoothPage.bluez_error_message(host_down) == "Device not reachable");
    var attempt = new IOError.DBUS_ERROR("GDBus.Error:org.bluez.Error.ConnectionAttemptFailed: Page Timeout");
    assert (Ilia.BluetoothPage.bluez_error_message(attempt) == "Device not reachable");
    var rejected = new IOError.DBUS_ERROR("GDBus.Error:org.bluez.Error.AuthenticationRejected: Authentication Rejected");
    assert (Ilia.BluetoothPage.bluez_error_message(rejected) == "Pairing rejected on the device");
    var profile = new IOError.DBUS_ERROR("GDBus.Error:org.bluez.Error.Failed: br-connection-profile-unavailable");
    assert (Ilia.BluetoothPage.bluez_error_message(profile) == "No supported profile on the device");
    var other = new IOError.DBUS_ERROR("GDBus.Error:org.bluez.Error.Failed: something else");
    assert (Ilia.BluetoothPage.bluez_error_message(other) == "something else");
    assert (Ilia.BluetoothPage.bluez_error_message(new IOError.TIMED_OUT("Timeout was reached")) == "No reply");
    // The error itself is left as it was
    assert (page_timeout.message.has_prefix("GDBus.Error:"));
}

// A failed StartDiscovery takes its adapter off the list that StopDiscovery is sent to
void test_remove_path() {
    var discovering = new GenericArray<string>();
    discovering.add("/org/bluez/hci0");
    discovering.add("/org/bluez/hci1");
    string failed = "/org/bluez/" + "hci0"; // equal text, another string
    assert (Ilia.BluetoothPage.remove_path(discovering, failed));
    assert (discovering.length == 1 && discovering[0] == "/org/bluez/hci1");
    assert (!Ilia.BluetoothPage.remove_path(discovering, "/org/bluez/hci2"));
    assert (discovering.length == 1);
}

void test_profile_label() {
    assert (Ilia.PowerPage.profile_label("power-saver") == "Power Saver");
    assert (Ilia.PowerPage.profile_label("balanced") == "Balanced");
    assert (Ilia.PowerPage.profile_label("performance") == "Performance");
    assert (Ilia.PowerPage.profile_label("custom") == "custom");
    assert (Ilia.PowerPage.profile_icon("power-saver") == "power-profile-power-saver-symbolic");
    assert (Ilia.PowerPage.profile_icon("custom") == "power-profile-balanced-symbolic");
    assert (Ilia.PowerPage.profile_description("balanced") == "Standard performance and power usage");
    assert (Ilia.PowerPage.degraded_description("lap-detected") == "Lowered: the computer is on a lap");
}

GenericArray<string> strings(string[] items) {
    var array = new GenericArray<string>();
    foreach (var item in items)
        array.add(item);
    return array;
}

string joined(GenericArray<string> array) {
    string[] items = {};
    foreach (var item in array.data)
        items += item;
    return string.joinv(",", items);
}

/*
 * Performance, Balanced, Power Saver as GNOME shows them, whatever order the daemon lists
 * them in (it lists power-saver first); unknown profiles after, in the daemon's order
 */
void test_profile_order() {
    assert (joined(Ilia.PowerPage.in_display_order(strings({ "power-saver", "balanced", "performance" }))) == "performance,balanced,power-saver");
    assert (joined(Ilia.PowerPage.in_display_order(strings({ "power-saver", "balanced" }))) == "balanced,power-saver");
    assert (joined(Ilia.PowerPage.in_display_order(strings({ "custom", "power-saver", "quiet", "performance", "balanced" })))
            == "performance,balanced,power-saver,custom,quiet");
    assert (joined(Ilia.PowerPage.in_display_order(strings({ "balanced", "balanced" }))) == "balanced");
    assert (Ilia.PowerPage.in_display_order(strings({})).length == 0);
}

// The power page is a short fixed list: no filter entry, and typing does not narrow it
void test_power_without_filter() {
    var power = new Ilia.PowerPage();
    assert (!power.has_filter());
    assert (new Ilia.WifiPage().has_filter());
    assert (new Ilia.BluetoothPage().has_filter());
}

void test_name_filter() {
    assert (Ilia.panel_name_matches("Home Net", ""));
    assert (Ilia.panel_name_matches("Home Net", "NET"));
    assert (Ilia.panel_name_matches("Balanced", "ANCED"));
    assert (!Ilia.panel_name_matches("Lab", "net"));
    // Accents and case are ignored, as on the other pages
    assert (Ilia.panel_name_matches("Café Wi-Fi", "cafe"));
    assert (Ilia.panel_name_matches("Power Saver", "SAVER power"));
    assert (!Ilia.panel_name_matches("Power Saver", "saver balanced"));
}

void test_error_message() {
    assert (Ilia.panel_error_message(new IOError.TIMED_OUT("Timeout was reached")) == "No reply");
    var remote = new DBusError.FAILED("GDBus.Error:org.freedesktop.DBus.Error.Failed: service rejected action");
    assert (Ilia.panel_error_message(remote) == "service rejected action");
    var denied = new DBusError.ACCESS_DENIED("GDBus.Error:org.freedesktop.DBus.Error.AccessDenied: not allowed by policy");
    assert (Ilia.panel_error_message(denied) == "Not allowed");
    var nm_denied = new IOError.DBUS_ERROR("GDBus.Error:org.freedesktop.NetworkManager.PermissionDenied: Not authorized");
    assert (Ilia.panel_error_message(nm_denied) == "Not allowed");
    assert (Ilia.panel_error_message(new DBusError.SERVICE_UNKNOWN("gone")) == "Service not running");
}

/*
 * An action shows on its row while it runs, blocks other actions, and leaves a failure on
 * its row until the next action starts; a success leaves nothing
 */
void test_action_states() {
    var actions = new Ilia.PanelActions();
    assert (!actions.running);
    assert (actions.state_of("a") == Ilia.PanelActions.State.IDLE);

    assert (actions.start("a", "Connecting…"));
    assert (actions.running);
    assert (actions.state_of("a") == Ilia.PanelActions.State.BUSY);
    assert (actions.message_of("a") == "Connecting…");
    assert (actions.state_of("b") == Ilia.PanelActions.State.IDLE);
    assert (actions.message_of("b") == "");
    // One at a time
    assert (!actions.start("b", "Connecting…"));
    assert (actions.state_of("b") == Ilia.PanelActions.State.IDLE);

    actions.progress("Pairing…");
    assert (actions.message_of("a") == "Pairing…");

    actions.fail("a", "Device not reachable");
    assert (!actions.running);
    assert (actions.state_of("a") == Ilia.PanelActions.State.FAILED);
    assert (actions.message_of("a") == "Device not reachable");
    // The failure stays until the next action, on whichever row
    assert (actions.start("b", "Connecting…"));
    assert (actions.state_of("a") == Ilia.PanelActions.State.IDLE);
    assert (actions.state_of("b") == Ilia.PanelActions.State.BUSY);

    actions.succeed();
    assert (!actions.running);
    assert (actions.state_of("b") == Ilia.PanelActions.State.IDLE);
    // A progress outside an action changes nothing
    actions.progress("x");
    assert (actions.message_of("b") == "");
}

// The second line of a row: the details, what an action is doing, or why it failed; escaped
void test_row_markup() {
    string[] details = { "Signal 72%", "WPA2", "Saved" };
    assert (Ilia.panel_row_markup("Home", details) == "Home\n<span size=\"small\" alpha=\"70%\">Signal 72% · WPA2 · Saved</span>");
    assert (Ilia.panel_row_markup("Home", details, Ilia.PanelActions.State.BUSY, "Connecting…")
            == "Home\n<span size=\"small\" alpha=\"70%\">Connecting…</span>");
    assert (Ilia.panel_row_markup("Home", details, Ilia.PanelActions.State.FAILED, "Wrong password")
            == "Home\n<span size=\"small\" alpha=\"70%\">Wrong password · Signal 72% · WPA2 · Saved</span>");
    string[] none = {};
    assert (Ilia.panel_row_markup("<b>&", none) == "&lt;b&gt;&amp;");
    assert (Ilia.panel_row_markup("Wi-Fi is off", none) == "Wi-Fi is off");
}

public static int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/quickpanels/security_state", test_security_state);
    Test.add_func("/quickpanels/security_label", test_security_label);
    Test.add_func("/quickpanels/state_label", test_state_label);
    Test.add_func("/quickpanels/signal_icon", test_signal_icon);
    Test.add_func("/quickpanels/key_management", test_key_management);
    Test.add_func("/quickpanels/password", test_password);
    Test.add_func("/quickpanels/activation_failure", test_activation_failure);
    Test.add_func("/quickpanels/password_reprompt", test_password_reprompt);
    Test.add_func("/quickpanels/password_keys", test_password_keys);
    Test.add_func("/quickpanels/focus_step", test_focus_step);
    Test.add_func("/quickpanels/asks_for_secrets", test_asks_for_secrets);
    Test.add_func("/quickpanels/secret_prompt_error", test_secret_prompt_error);
    Test.add_func("/quickpanels/ssid_name", test_ssid_name);
    Test.add_func("/quickpanels/device_order", test_device_order);
    Test.add_func("/quickpanels/device_state", test_device_state);
    Test.add_func("/quickpanels/device_kind", test_device_kind);
    Test.add_func("/quickpanels/battery_icon", test_battery_icon);
    Test.add_func("/quickpanels/bluez_error_message", test_bluez_error_message);
    Test.add_func("/quickpanels/remove_path", test_remove_path);
    Test.add_func("/quickpanels/profile_label", test_profile_label);
    Test.add_func("/quickpanels/profile_order", test_profile_order);
    Test.add_func("/quickpanels/power_without_filter", test_power_without_filter);
    Test.add_func("/quickpanels/name_filter", test_name_filter);
    Test.add_func("/quickpanels/error_message", test_error_message);
    Test.add_func("/quickpanels/action_states", test_action_states);
    Test.add_func("/quickpanels/row_markup", test_row_markup);
    return Test.run();
}
