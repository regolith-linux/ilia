# Ilia - A Desktop Executor

Ilia is a tool for users to invoke actions such as launching apps, viewing notifications, and finding windows.
It provides a modal interface consisting of a filter box, and a list of matching items.
There are a set pages that can be selected from by specifying the desired page via a command-line parameter or by tab if all pages are loaded (controlled by command-line parameter).

![Ilia Screenshot](https://raw.githubusercontent.com/regolith-linux/ilia/refs/heads/main/screenshot.png)

## Features

Ilia provides pages to view and select from the following types of things:

- Desktop Apps (`apps`)
- System Commands (`terminal`)
- Desktop Keybindings (`keybindings`)
- Notifications (`notifications`)
- Text List (`textlist`)
- File Search (`tracker`)
- Open Windows (`windows`)
- Calculator (`calculator`)

## Usage

Ilia can be launched from a terminal. The `-p` option allows to specify which page to present to the user.

Ex:

```
ilia -p keybindings
```

### Desktop Apps

Ilia searches the system-configured `$XDG_DATA_DIRS` with `applications` applied at the end of each path for desktop application files.
For example, if your system has `$HOME/.local/share` in the set of paths in `$XDG_DATA_DIRS`, the path `$HOME/.local/share/applications/` will be searched for desktop app files.

On a system with two GPUs, apps whose desktop file sets `PrefersNonDefaultGPU=true` (or KDE's `X-KDE-RunOnDiscreteGpu=true`) are started on the GPU that is not the default, usually the discrete one.
Shift+Enter or Shift+click does the opposite: it starts other apps on that GPU, and apps that prefer it on the default one.
ilia asks [switcheroo-control](https://gitlab.freedesktop.org/hadess/switcheroo-control) on the system bus which GPUs there are and which environment variables (such as `DRI_PRIME`) select them. Without switcheroo-control, apps start as usual.

### Calculator

The `calculator` page evaluates the expression in the filter box as you type and shows its value below it.
Expressions use numbers (`1.5`, `1,5` or `1e15`), the operators `+ - * / ^` and `!` (factorial), brackets, the functions `sqrt`, `sin`, `cos`, `tan`, `ln`, `exp` and `abs` (angles in radians), and the constants `pi` and `e`.
Enter prints the value and puts it on the clipboard.
Unless a clipboard manager takes the value over, Ilia keeps running in the background to serve it until something else is copied; a script or terminal that waits for `ilia` to exit waits until then too.

### Text List

The `textlist` page is a bit different than the others pages.
It provides a general purpose utility to provide a list of options for the user select and when the selection occurs, the selected item is returned by the invocation to `ilia`.
In this way the program can be used in scripts to get user input from dynamic data, similar to `rofi`.
The `textlist` page supports two additional parameters for more customization:

```
'textlist' - select an item from a specified list
        -l: page label
        -i: page icon
```

## Configuration

Ilia supports the following configuration via gsettings under the namespace `org.regolith-linux.ilia`:

- window-width: width of window in pixels
- window-height: height of window in pixels
- icon-size: size of icons in pixels or 0 to disable icons
- fuzzy-matching: also show rows whose main text holds the typed letters in order, with other letters between them (off by default); such rows are listed after the other matches
- match-fields: the fields of an application, besides its name, that the filter looks in: any of `generic-name`, `keywords` and `comment` (all three by default)
- hidden-apps: desktop file ids of applications never listed on the Applications page; `*` and `?` work as wildcards. Ctrl+Delete on the Applications page adds the highlighted application

When text is typed on the Applications page, the best name matches come first: the name equal to the text, then names starting with it, names with a word starting with each typed word, names containing each word, then matches through the generic name, and then through keywords or the comment. Within each group, more frequently launched applications come first. On every page, matching ignores case and accents: `cafe` finds `Café` and `strasse` finds `Straße`.

### Example: Resetting screen width

```
gsettings reset org.regolith-linux.ilia window-width
```

## Dependencies

### Notifications

This page communicates with the [Rofication](https://github.com/regolith-linux/regolith-rofication) daemon for managing desktop notifications.

### Keybindings

This page uses the comment format specified by [Remontoire](https://github.com/regolith-linux/remontoire) and reads the i3 config via it's local socket.

Enter or a click runs the row's binding in the window manager. A row with several keys, such as `<> k j h l`, runs the binding whose key is typed in the filter: `relative j` runs the `j` binding. Keys are typed as the page shows them, in any letter case. When the keys differ only in their modifiers, type those too: `shift enter`. With no key typed, the row's first binding runs.

### Calculator

This page works out values with [libqalculate](https://github.com/Qalculate/libqalculate), in a helper program (`ilia-calculator`, installed in `libexecdir/ilia`).
Ilia is built without the page when libqalculate is not found; build with `-Dcalculator=enabled` to require it, or `-Dcalculator=disabled` to leave the page out.

## Build

Ilia uses `meson` and `ninja` to build:

```shell
git clone https://github.com/regolith-linux/ilia.git
mkdir ilia/build
cd ilia/build
meson ..
ninja
src/ilia
```

By default, Ilia builds with release optimizations. For debug builds:

```shell
meson setup builddebug --buildtype=debug
ninja -C builddebug
```

## Lint

In a build dir run this to execute `uncrustify`:

    ninja fixstyle

## Test

Run the unit tests in a build dir with:

    ninja test

For manual testing, it is useful to run with throttled CPU in debug mode, run ilia like this:

    systemd-run --pipe --user --property=CPUQuota=10% --property=MemoryLimit=100M --property=MemorySwapMax=0 --property=RuntimeMaxSec=30 --collect --wait -E G_MESSAGES_DEBUG=all build/src/ilia -p apps

Otherwise, you won't be able to see the effects of any async issues, which only reveal themselves under heavy load.

You can always run `ilia` in debug mode by editing `~/.config/regolith3/Xresources`

    # In ~/.config/regolith3/Xresources
    # Make this file if it doesn't exist.
    # Use MOD + shift + r to reload Regolith to pick up the change
    wm.program.launcher.app: G_MESSAGES_DEBUG=all ilia -p apps

And then use:

    journalctl --user --follow | grep ilia

To see any debug messages from your session.

## Package

Debian packages for Debian and Ubuntu are available in the [Regolith package repository](https://github.com/regolith-linux/voulage).
