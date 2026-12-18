using GLib;

// Serve canned i3 IPC replies on a local socket, writing each reply in small
// chunks so the client sees partial reads, as with a real window manager.
class FakeWm {
    public string socket_path;
    private Socket listener;
    private string[] payloads;
    private Thread<void> thread;
    // Events sent once every request is answered, as after a subscription
    private string[] events;
    // The payload and the message type of each request received, in order
    public string[] requests = {};
    public uint32[] request_types = {};

    public FakeWm (string[] payloads, string[] events = {}) throws GLib.Error {
        this.payloads = payloads;
        this.events = events;
        var dir = DirUtils.make_tmp("ilia-ipc-test-XXXXXX");
        socket_path = Path.build_filename(dir, "ipc.sock");
        listener = new Socket(SocketFamily.UNIX, SocketType.STREAM, SocketProtocol.DEFAULT);
        listener.bind(new UnixSocketAddress(socket_path), true);
        listener.listen();
        thread = new Thread<void>("fake-wm", serve);
    }

    private void send_all(Socket conn, uint8[] data) throws GLib.Error {
        size_t sent = 0;
        while (sent < data.length) {
            size_t end = size_t.min(sent + 4096, data.length);
            sent += conn.send(data[sent: end]);
            Thread.usleep(100);
        }
    }

    private void serve() {
        try {
            var conn = listener.accept();
            foreach (unowned string payload in payloads) {
                var header = new uint8[14];
                size_t got = 0;
                while (got < header.length)
                    got += conn.receive(header[got: header.length]);
                uint32 request_length = 0, type = 0;
                Memory.copy(&request_length, &header[6], 4);
                Memory.copy(&type, &header[10], 4);
                var request = new uint8[request_length + 1];
                got = 0;
                while (got < request_length)
                    got += conn.receive(request[got: request_length]);
                request[request_length] = 0;
                requests += (string) request;
                request_types += type;

                var reply = new ByteArray();
                reply.append("i3-ipc".data);
                uint32 length = payload.length;
                reply.append(((uint8[]) &length)[0 : 4]);
                reply.append(((uint8[]) &type)[0 : 4]);
                reply.append(payload.data);
                send_all(conn, reply.data);
            }
            // Event messages have the highest bit of their type set; 5 is "binding"
            foreach (unowned string event in events) {
                var message = new ByteArray();
                message.append("i3-ipc".data);
                uint32 length = event.length, type = (1U << 31) | 5;
                message.append(((uint8[]) &length)[0 : 4]);
                message.append(((uint8[]) &type)[0 : 4]);
                message.append(event.data);
                send_all(conn, message.data);
            }
            conn.close();
        } catch (GLib.Error e) {
            error("fake WM failed: %s", e.message);
        }
    }

    public void join() {
        thread.join();
        FileUtils.unlink(socket_path);
        DirUtils.remove(Path.get_dirname(socket_path));
    }
}

string config_reply(string config) {
    var builder = new Json.Builder();
    builder.begin_object();
    builder.set_member_name("config");
    builder.add_string_value(config);
    builder.set_member_name("included_configs");
    builder.begin_array();
    builder.begin_object();
    builder.set_member_name("path");
    builder.add_string_value("/etc/i3/config");
    builder.set_member_name("raw_contents");
    builder.add_string_value(config);
    builder.set_member_name("variable_replaced_contents");
    builder.add_string_value(config);
    builder.end_object();
    builder.end_array();
    builder.end_object();
    var generator = new Json.Generator();
    generator.set_root(builder.get_root());
    return generator.to_data(null);
}

// A GET_VERSION reply naming the configuration file the window manager started from
string version_reply(string config_path) {
    var builder = new Json.Builder();
    builder.begin_object();
    builder.set_member_name("human_readable");
    builder.add_string_value("1.11");
    builder.set_member_name("major");
    builder.add_int_value(1);
    builder.set_member_name("minor");
    builder.add_int_value(11);
    builder.set_member_name("patch");
    builder.add_int_value(0);
    builder.set_member_name("loaded_config_file_name");
    builder.add_string_value(config_path);
    builder.end_object();
    var generator = new Json.Generator();
    generator.set_root(builder.get_root());
    return generator.to_data(null);
}

string make_config(int lines) {
    var config = new StringBuilder("set $mod Mod4\n");
    for (int i = 0; i < lines; i++)
        config.append_printf("## Custom // Action %d // <> F1 ## \"quoted\" padding xxxxxxxxxxxxxxxxxxxxxxxx\n", i);
    return config.str;
}

// ilia#67: a GET_CONFIG reply larger than the old 128 KiB receive buffer
public void test_large_config_reply() {
    var config = make_config(3000);
    assert(config.length > 128 * 1024);

    try {
        var wm = new FakeWm({ config_reply(config) });
        Environment.set_variable("I3SOCK", wm.socket_path, true);
        var reply = new Ilia.IPCClient("i3").getConfig();
        wm.join();
        assert(reply.config == config);
    } catch (GLib.Error e) {
        error("getConfig failed: %s", e.message);
    }
}

// Each reply is read to its end, so a second request on the same connection
// does not start reading inside the first reply.
public void test_consecutive_replies() {
    var big = make_config(3000);
    var small = make_config(2);

    try {
        var wm = new FakeWm({ config_reply(big), config_reply(small) });
        Environment.set_variable("I3SOCK", wm.socket_path, true);
        var client = new Ilia.IPCClient("i3");
        assert(client.getConfig().config == big);
        assert(client.getConfig().config == small);
        wm.join();
    } catch (GLib.Error e) {
        error("getConfig failed: %s", e.message);
    }
}

// Under sway the socket is read from SWAYSOCK, which may be the only one set. sway sends its
// first file only, so its path is asked for first: the files it includes are found from there.
public void test_sway_socket() {
    string dir;
    try {
        dir = DirUtils.make_tmp("ilia-ipc-test-XXXXXX");
        FileUtils.set_contents(dir + "/part", "bindsym Mod4+p exec part\n");
    } catch (GLib.Error e) {
        error("cannot write the included file: %s", e.message);
    }
    var config = make_config(2) + "include part\n";

    try {
        var wm = new FakeWm({ version_reply(dir + "/config"), config_reply(config) });
        Environment.unset_variable("I3SOCK");
        Environment.set_variable("SWAYSOCK", wm.socket_path, true);
        var reply = new Ilia.IPCClient("sway").getConfig();
        wm.join();
        // GET_VERSION, then GET_CONFIG
        assert(wm.request_types.length == 2 && wm.request_types[0] == 7 && wm.request_types[1] == 9);
        // followed by the included file, found beside the file sway reports
        assert(reply.config == config + "bindsym Mod4+p exec part\n");
    } catch (GLib.Error e) {
        error("getConfig failed: %s", e.message);
    }
}

// The version numbers are integers; the configuration file is null when none is reported
public void test_version() {
    try {
        var wm = new FakeWm({ version_reply("/etc/sway/config"), "{\"human_readable\":\"4.25.1\",\"major\":4,\"minor\":25,\"patch\":1}" });
        Environment.set_variable("I3SOCK", wm.socket_path, true);
        var ipc = new Ilia.IPCClient("i3");
        var version = ipc.getVersion();
        var without_file = ipc.getVersion();
        wm.join();
        assert(version.major == 1 && version.minor == 11 && version.patch == 0);
        assert(version.human_readable == "1.11" && version.loaded_config_file_name == "/etc/sway/config");
        assert(without_file.major == 4 && without_file.minor == 25 && without_file.patch == 1);
        assert(without_file.loaded_config_file_name == null);
    } catch (GLib.Error e) {
        error("getVersion failed: %s", e.message);
    }
}

// No socket for the window manager is an error, not a crash
public void test_missing_socket() {
    Environment.unset_variable("I3SOCK");
    Environment.unset_variable("SWAYSOCK");

    try {
        new Ilia.IPCClient("i3");
        assert_not_reached();
    } catch (GLib.Error e) {
        assert(e is IOError.NOT_FOUND);
    }
}

// A path that takes no connection (a stale I3SOCK) is passed over for the next one
public void test_stale_socket_skipped() {
    try {
        var dir = DirUtils.make_tmp("ilia-ipc-test-XXXXXX");
        var missing = Path.build_filename(dir, "missing.sock");
        // The socket file of a window manager that has gone: nothing listens on it
        var stale = Path.build_filename(dir, "stale.sock");
        var gone = new Socket(SocketFamily.UNIX, SocketType.STREAM, SocketProtocol.DEFAULT);
        gone.bind(new UnixSocketAddress(stale), true);
        gone.close();
        assert(FileUtils.test(stale, FileTest.EXISTS));

        var wm = new FakeWm({});
        var socket = Ilia.IPCClient.connect_first({ missing, stale, wm.socket_path });
        socket.close();
        wm.join();

        try {
            Ilia.IPCClient.connect_first({ stale, missing });
            assert_not_reached();
        } catch (GLib.Error e) {
            assert(e is IOError.CONNECTION_REFUSED); // the first path's error
        }
    } catch (GLib.Error e) {
        error("connect_first failed: %s", e.message);
    }

    // Without a display there is no root window to ask, so I3SOCK is the only path
    Environment.set_variable("I3SOCK", "", true);
    assert(Ilia.IPCClient.i3_socket_paths().length == 0);
    Environment.set_variable("I3SOCK", "/run/i3.sock", true);
    var paths = Ilia.IPCClient.i3_socket_paths();
    assert(paths.length == 1 && paths[0] == "/run/i3.sock");
    assert(!Ilia.IPCClient.i3_reachable());
    Environment.unset_variable("I3SOCK");
    assert(!Ilia.IPCClient.i3_reachable());
}

// A command reaches the window manager as one RUN_COMMAND request, unchanged:
// quotes, criteria and repeated spaces inside quotes are not touched.
public void test_run_command() {
    string command = "[con_id=\"__focused__\"] exec \"swaynag -m 'Really  quit?' -b 'Yes' 'swaymsg exit'\"";

    try {
        var wm = new FakeWm({ "[{\"success\":true}]" });
        Environment.set_variable("I3SOCK", wm.socket_path, true);
        new Ilia.IPCClient("i3").runCommand(command);
        wm.join();
        assert(wm.requests.length == 1);
        assert(wm.requests[0] == command);
    } catch (GLib.Error e) {
        error("runCommand failed: %s", e.message);
    }
}

// The workspaces come with the number their names start with, -1 for none, and the same
// connection then takes a command, as for a launch on a new workspace
public void test_workspaces() {
    try {
        var wm = new FakeWm({
            "[{\"num\":1,\"name\":\"1\",\"focused\":true},{\"num\":2,\"name\":\"2:web\"},{\"num\":-1,\"name\":\"music\"}]",
            "[{\"success\":true}]"
        });
        Environment.set_variable("I3SOCK", wm.socket_path, true);
        var ipc = new Ilia.IPCClient("i3");
        var workspaces = ipc.getWorkspaces();
        ipc.runCommand("workspace number 3");
        wm.join();
        assert(workspaces.length == 3);
        assert(workspaces[0].name == "1" && workspaces[0].num == 1);
        assert(workspaces[1].name == "2:web" && workspaces[1].num == 2);
        assert(workspaces[2].name == "music" && workspaces[2].num == -1);
        // GET_WORKSPACES, then RUN_COMMAND
        assert(wm.request_types[0] == 1 && wm.request_types[1] == 0);
        assert(wm.requests[1] == "workspace number 3");
    } catch (GLib.Error e) {
        error("getWorkspaces failed: %s", e.message);
    }
}

// A command the window manager rejects is reported as an error
public void test_run_command_failure() {
    try {
        var wm = new FakeWm({ "[{\"success\":false,\"error\":\"Unknown command\"}]" });
        Environment.set_variable("I3SOCK", wm.socket_path, true);
        try {
            new Ilia.IPCClient("i3").runCommand("no-such-command");
            assert_not_reached();
        } catch (Ilia.WM_ERROR e) {
            assert(e.message.contains("Unknown command"));
        }
        wm.join();
    } catch (GLib.Error e) {
        error("runCommand failed: %s", e.message);
    }
}

// The current binding mode, as GET_BINDING_STATE (12) reports it
public void test_binding_state() {
    try {
        var wm = new FakeWm({ "{\"name\":\"resize\"}" });
        Environment.set_variable("I3SOCK", wm.socket_path, true);
        assert(new Ilia.IPCClient("i3").getBindingState() == "resize");
        wm.join();
        assert(wm.request_types.length == 1 && wm.request_types[0] == 12);
    } catch (GLib.Error e) {
        error("getBindingState failed: %s", e.message);
    }
}

string binding_event(string command) {
    var builder = new Json.Builder();
    builder.begin_object();
    builder.set_member_name("change");
    builder.add_string_value("run");
    builder.set_member_name("binding");
    builder.begin_object();
    builder.set_member_name("command");
    builder.add_string_value(command);
    builder.set_member_name("event_state_mask");
    builder.begin_array();
    builder.add_string_value("Mod1");
    builder.end_array();
    builder.end_object();
    builder.end_object();
    var generator = new Json.Generator();
    generator.set_root(builder.get_root());
    return generator.to_data(null);
}

// sway's binding events arrive in the main loop; a binding that only switches the layout is not reported
public void test_sway_binding_events() {
    try {
        var wm = new FakeWm({ "{\"success\":true}" },
                            { binding_event("exec foot"),
                              binding_event("input type:keyboard xkb_switch_layout next"),
                              binding_event("input * xkb_switch_layout next; exec notify-send switched") });
        Environment.set_variable("SWAYSOCK", wm.socket_path, true);

        var loop = new MainLoop();
        string[] run = {};
        var watcher = new Ilia.SwayBindingWatcher();
        watcher.binding_run.connect((command) => {
            run += command;
            if (run.length == 2)
                loop.quit();
        });
        var timeout = Timeout.add_seconds(5, () => {
            loop.quit();
            return Source.REMOVE;
        });
        loop.run();
        Source.remove(timeout);
        wm.join();

        assert(wm.request_types[0] == 2 && wm.requests[0] == "[\"binding\"]");
        assert(run.length == 2);
        assert(run[0] == "exec foot");
        assert(run[1] == "input * xkb_switch_layout next; exec notify-send switched");
    } catch (GLib.Error e) {
        error("binding events failed: %s", e.message);
    }
}

public int main(string[] args) {
    Test.init(ref args);

    Test.add_func("/i3ipc/large_config_reply", test_large_config_reply);
    Test.add_func("/i3ipc/consecutive_replies", test_consecutive_replies);
    Test.add_func("/i3ipc/sway_socket", test_sway_socket);
    Test.add_func("/i3ipc/version", test_version);
    Test.add_func("/i3ipc/missing_socket", test_missing_socket);
    Test.add_func("/i3ipc/stale_socket_skipped", test_stale_socket_skipped);
    Test.add_func("/i3ipc/run_command", test_run_command);
    Test.add_func("/i3ipc/run_command_failure", test_run_command_failure);
    Test.add_func("/i3ipc/workspaces", test_workspaces);
    Test.add_func("/i3ipc/binding_state", test_binding_state);
    Test.add_func("/i3ipc/sway_binding_events", test_sway_binding_events);

    return Test.run();
}
