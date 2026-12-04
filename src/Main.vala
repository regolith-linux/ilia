using Gtk;
using GtkLayerShell;

/**
 * Application entry point
 */
public static int main(string[] args) {
    var app = new Ilia.Application();
    int status = app.run(args);
    return status != 0 ? status : app.exit_status;
}

errordomain ArgParser {
    PARSE_ERROR
}
