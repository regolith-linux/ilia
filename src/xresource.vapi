/* Xlib's resource manager, which reads resource strings and files as xcb-xrm does for i3; see get_x_resource() in Util.vala */
[CCode (cheader_filename = "X11/Xlib.h,X11/Xresource.h")]
namespace Xrm {
    [CCode (cname = "XrmInitialize")]
    public void initialize ();

    [CCode (cname = "XResourceManagerString")]
    public unowned string? resource_manager_string (X.Display display);

    [CCode (cname = "XrmValue", has_type_id = false, destroy_function = "")]
    public struct Value {
        public uint size;
        public char* addr;
    }

    [Compact]
    [CCode (cname = "struct _XrmHashBucketRec", free_function = "XrmDestroyDatabase")]
    public class Database {
        [CCode (cname = "XrmGetStringDatabase")]
        public static Database? from_string (string data);

        [CCode (cname = "XrmGetFileDatabase")]
        public static Database? from_file (string filename);

        /* Merges the file into database (creating it when null), its entries winning when override is true */
        [CCode (cname = "XrmCombineFileDatabase")]
        public static int combine_file (string filename, ref Database? database, bool override);

        [CCode (cname = "XrmGetResource")]
        public bool get_resource (string name, string class_name, [CCode (type = "char **")] out unowned string? type, out Value value);
    }
}
