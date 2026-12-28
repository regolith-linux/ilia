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
- Wi-Fi Networks (`wifi`)
- Bluetooth Devices (`bluetooth`)
- Power Profiles (`power`)
- Pages defined in files: favourite apps, fixed lines, the lines a command prints, or a menu of actions (see [Pages from files](#pages-from-files))

## Usage

Ilia can be launched from a terminal. The `-p` option allows to specify which page to present to the user.

Ex:

```
ilia -p keybindings
```

The last page is Help (`Alt+h`), which describes the page shown before it and lists its keys. For a more minimal dialog, `--no-help` leaves the help page out; when a single page is shown, ilia then draws no tab row at all. To make this the default, set the `show-help` key (see Configuration) to `false`.

### Desktop Apps

Ilia searches the system-configured `$XDG_DATA_DIRS` with `applications` applied at the end of each path for desktop application files.
For example, if your system has `$HOME/.local/share` in the set of paths in `$XDG_DATA_DIRS`, the path `$HOME/.local/share/applications/` will be searched for desktop app files.

When apps with the same name come from different places, for example an app installed both from the distribution and from Flatpak, each of their rows shows where it comes from in dimmed text after the name (`System`, `/usr/local`, `~/.local`, `Flatpak`, `Flatpak (user)`, `Snap`, or the data directory), and the row's tooltip shows its desktop file. Rows of apps with a unique name show only the name.

On a system with two GPUs, apps whose desktop file sets `PrefersNonDefaultGPU=true` (or KDE's `X-KDE-RunOnDiscreteGpu=true`) are started on the GPU that is not the default, usually the discrete one.
Shift+Enter or Shift+click does the opposite: it starts other apps on that GPU, and apps that prefer it on the default one.
ilia asks [switcheroo-control](https://gitlab.freedesktop.org/hadess/switcheroo-control) on the system bus which GPUs there are and which environment variables (such as `DRI_PRIME`) select them. Without switcheroo-control, apps start as usual.

Additional actions that a desktop app file declares, such as "New Window" or "New Private Window", are marked with `›` at the end of the application's row.
The right arrow key shows them under the application, pressed again it moves to the first of them, and the left arrow key hides them; a click on `›` shows or hides them.
An action's row is set in under its application's row and shows only the action's name, with a symbolic "run" icon (`media-playback-start-symbolic`) where the application's icon would be.
Actions are also listed under their application once a word of the filter text names the action and not the application, for example `firefox private`.
For the filter they count as `App: Action`, so the application's name matches them though their rows don't show it; the action that fits the filter best is highlighted, and each action has its own launch count.
They start like the app itself: in their own systemd scope, or over D-Bus for apps with `DBusActivatable=true`.
A filter written as `app:action`, such as `term:pref` or `:private`, lists only actions, each under its application: those of the applications that the text before the colon lists, whose names hold every word after it.

### System Commands

The `terminal` page runs the selected command, or the command line typed in the filter box, in a terminal. Shift+Enter keeps the terminal open once the command ends, so its output stays on screen. With `-q` the command runs without a terminal.

Commands, and apps whose desktop file sets `Terminal=true`, use the first terminal found of:

1. `$TERMINAL`, when it is a command on `PATH` or the absolute path of an executable, run as `$TERMINAL -e <command>`;
2. the `wm.program.terminal` resource that Regolith's terminal keybinding launches, under the same conditions;
3. [xdg-terminal-exec](https://github.com/Vladimir-csp/xdg-terminal-exec), when it has a terminal configured;
4. `x-terminal-emulator` (Debian and Ubuntu);
5. the terminal GLib picks, outside a systemd scope (Shift+Enter then cannot keep it open).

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

### Pages from files

More pages can be defined in key files, without changing Ilia: a file `<name>.page` in the `ilia/pages` directory of an XDG configuration directory.
The directories are `$XDG_CONFIG_HOME/ilia/pages` (`~/.config/ilia/pages`), then `ilia/pages` in each directory of `$XDG_CONFIG_DIRS` (`/etc/xdg/ilia/pages`).
When several files define the same page, the first one found is used: the user's file hides the shared ones.
`<name>` may hold ASCII letters, digits, `-` and `_`, and cannot be the name of a built-in page; names are matched without regard to case.
A page is opened with `ilia -p <name>`.
`ilia -a` shows its pages in alphabetical order of their names, built-in pages and pages from files alike, and Help last.

```
[Ilia Page]
Name=Favourites
Icon=starred
Key=v
Apps=org.gnome.Nautilus.desktop;firefox.desktop;org.gnome.Terminal.desktop
```

```
[Ilia Page]
Name=Hosts
Icon=network-server
Key=h
ItemsCommand=awk '/^Host / && $2 !~ /[*?]/ { print $2 }' ~/.ssh/config
Exec=x-terminal-emulator -e ssh %s
Sort=frequency
OnlyShowIn=i3;sway
```

The keys of the `[Ilia Page]` group:

- `Name` (required): the label of the page's tab, as plain text.
- `Icon`: the icon of the tab and of the rows (`applications-other` by default).
- `Key`: a letter that selects the page with Alt when all pages are shown. A letter that a built-in page uses, or a page whose tab comes earlier, is ignored with a warning; a page with `Key=h` takes Alt+H from Help.
- Exactly one of:
  - `Apps`: desktop file IDs, listed in the order given. Choosing one launches it as the Applications page does, on the GPU it prefers, and with Shift+Enter or Shift+click on the other one; entries that are not installed or not shown on this desktop are left out.
  - `Items`: lines of text, separated by `;`.
  - `ItemsCommand`: a shell command, each line it prints is a row. It runs when the page is first shown, with standard input from `/dev/null`; rows appear as they are printed, and the window keeps working while it runs. When Ilia closes, the command and what it started get SIGTERM. The command runs each time Ilia shows the page, so a slow one should keep its own cache. Ilia reads at most 1,000,000 lines or 64 MiB of its output, leaves out lines longer than 64 KiB, and stops the command once past a limit. The rows printed by a command that fails stay; a status other than 0, and the limits reached, are reported on standard error.
  - `Entries`: the entries of a menu, see [Menus](#menus).
- `Exec`: for `Items` and `ItemsCommand`, the command that choosing a row runs, with each `%s` replaced by the row's value as one argument (`%%` is a `%`; without `%s` the value is added as the last argument). The command is not run by a shell. Without `Exec`, the value is printed, as with `textlist`.
- `Sort=frequency`: for `Items` and `ItemsCommand`, the rows chosen most often come first. Choices are recorded as `<name>#<value>` in the `app-launch-counts` setting, the launch history the Applications page ranks by, which keeps the latest 32 launches.
- `OnlyShowIn`, `NotShowIn`: window managers the page is or is not shown under: `i3`, `sway`, or `other` for any other.

A row of `Items` or `ItemsCommand` may be `label<tab>value`: the label is shown and searched, and choosing the row uses the value (in a key file, a tab is written `\t`).
Blank rows are left out, and so are rows of `ItemsCommand` that repeat an earlier row (label and value alike); `Items` are shown as written, repeats included.
Bytes that are not UTF-8 are shown as `�` in the label, and the value is used as it was printed; text after a NUL byte is ignored.
Rows are matched as on the other pages, following the `fuzzy-matching` setting; rows of `Apps` are matched as on the Applications page, following `match-fields` too, but keep their order.
Files that cannot be used are reported on standard error and skipped.

#### Menus

A page with `Entries` is a menu: a short tree of rows that open submenus, run one of the window manager's bindings, or run a command.
For jobs that are only needed now and then, it saves remembering a key for each.

```
[Ilia Page]
Name=Actions
Icon=system-run
Key=i
Entries=capture;toggles;system

[Entry capture]
Name=Capture
Icon=camera-photo
Entries=area;window

[Entry area]
Name=Screenshot of an area
Binding=Session // Screenshot Selection

[Entry window]
Name=Screenshot of a window
Binding=Window Snapshot

[Entry toggles]
Name=Toggles
Icon=preferences-system
Entries=banners

[Entry banners]
Name=Notification banners
Exec=sh -c 'b=$(gsettings get org.gnome.desktop.notifications show-banners); gsettings set org.gnome.desktop.notifications show-banners $([ "$b" = true ] && echo false || echo true)'
State=gsettings get org.gnome.desktop.notifications show-banners

[Entry system]
Name=System
Icon=system-shutdown
Entries=lock;sleep;hibernate

[Entry lock]
Name=Lock screen
Binding=Session // Lock Screen

[Entry sleep]
Name=Suspend
Binding=Session // Sleep

[Entry hibernate]
Name=Hibernate
Exec=systemctl hibernate
When=grep -qw disk /sys/power/state
```

`Entries` lists the ids of the top-level rows, in order; `Sort` and `Exec` of the page are not used.
Each id (ASCII letters, digits, `-` and `_`) is described by an `[Entry <id>]` group:

- `Name` (required): the row's text, as plain text.
- `Icon`: the row's icon; the page's icon by default.
- Exactly one of:
  - `Entries`: the ids of a submenu's rows, in order. The row shows `›`.
  - `Binding`: a binding of the window manager, by its description on the Keybindings page: `Action` or `Category // Action`, ignoring letter case and the spaces around `//`. The row shows the binding's keys, and choosing it runs the binding's command in the window manager, as choosing it on the Keybindings page does; if several bindings have that description, the one the Keybindings page lists first. The row is hidden when no binding has the description, and under window managers other than i3 and sway.
  - `Exec`: a command, split into words as a shell would do it but not run by a shell; `%%` is a `%`. It runs as `Exec` of a page does, in its own `systemd-run --user --scope` unit when `systemd-run` is available.
- `When`: a command; the row is shown only once it has exited with status 0.
- `State`: a command; the first line it prints, `on`, `true` or `1`, or `off`, `false` or `0` (in any letter case), shows the row as `On` or `Off`.
- `OnlyShowIn`, `NotShowIn`: as for a page.

A submenu is shown only if some row below it is shown.
When the page is first shown, the bindings are read before the rows are listed, and the `When` and `State` commands all start, without a shell and with standard input from `/dev/null`.
Ilia does not wait for them: rows appear, and `On` or `Off` is filled in, as they finish, and the highlighted row stays highlighted.
A command still running after 2 seconds is stopped, which leaves its row hidden (`When`) or without `On` or `Off` (`State`).

Enter or a click opens a submenu or runs the row. BackSpace, with nothing typed, and Alt+Left go back up, to the row of the submenu that was open.
Typing searches every row below the open submenu: a row deeper down is shown with its path, such as `Capture › Screenshot of an area`, and matches when every typed word occurs in that text, compared as on the other pages (ignoring letter case and accents).

`ilia -p <page>/<id>[/<id>...]` opens the menu at a submenu, for example `ilia -p actions/system` from a key binding or a script.
The ids must be exact, each a submenu of the one before, shown under the current window manager; `When` and bindings are not checked, so such a submenu may open empty.
For any other path, Ilia prints `ilia: page '<page>' has no menu '<path>'` and exits with status 1.

An entry that cannot be used (no group, no `Name`, none or several of `Entries`, `Binding` and `Exec`, or an id with other characters) is left out with a warning on standard error, and the rest of the menu works.
An id listed twice anywhere in the file, or a submenu that leads back to itself, makes the whole file unusable.

The `keybindings` and `windows` pages need i3 or sway: under other window managers they are not shown, and `ilia -p keybindings` exits with an error.

### Wi-Fi, Bluetooth and Power

The `wifi`, `bluetooth` and `power` pages are quick panels for the system services behind them, reached on the system bus. Each is shown on its own with `-p` (it is not one of the pages `-a` shows). As on the other pages, the list holds only the rows and the help page (Alt+h) says what the keys do. Each row has an icon, a name and, under it, labelled values such as `Signal 72% · WPA2 · Saved` or `Headphones · Disconnected · Battery 80%`; the connected network or device has a check mark. The window opens at once and the rows fill in as the service answers; they follow changes while the page is open.

Enter acts on the highlighted row, and the row shows how it goes, without closing ilia: a busy mark and what is being done (`Connecting…`), then the new state (the check mark or the radio button moves), or a warning icon and the reason it failed (`Wrong password`, `Device not reachable`, `Not allowed`). The reason is also printed on standard error as `ilia: <row>: <reason>`. One action runs at a time.

Choosing a row never closes ilia on these pages, whether the action succeeds or fails. ilia closes as on the other pages: Escape on the list (on the Wi-Fi password page Escape goes back to the list first), Super, a window manager binding, or the keyboard focus moving to another window. If ilia cannot register as NetworkManager's secret agent (it says so on standard error), NetworkManager asks the system's agent instead, and that prompt taking the focus closes ilia.

- `wifi` (NetworkManager) lists the networks the Wi-Fi devices see, connected ones first, then by signal strength. Enter disconnects a connected network, activates a saved one, and joins an open one. For a WPA/WPA3 personal network a password page replaces the list: a back button to the networks and the network's name above it mark it as a step of its own, and the filter entry is hidden (it keeps its text). The page is used from the keyboard alone: Tab, Shift+Tab and the up and down arrows move between the password field, "Show password", Connect and the back button; Enter connects from the field and presses the focused control elsewhere; Escape goes back to the list. While the page is open ilia is also NetworkManager's secret agent, which NetworkManager asks first for the connections ilia starts: when a saved password is missing or refused, NetworkManager's request for it shows the same password page ("The saved password was not accepted"), in place of the system's password prompt. Joining is followed until NetworkManager reports the connection up or failed; a wrong password brings the password page back with the error, and a connection created for it is deleted. Escape on the password page goes back to the list and cancels the join. Enterprise (802.1X) networks are listed but joined from the system settings.
- `bluetooth` (BlueZ) lists set-up (paired or trusted), connected and named devices, with their kind and battery level when known, in GNOME Settings' order and with the state it shows: `Connected`, `Disconnected` (set up, not connected now) or `Not Set Up`. Enter disconnects a connected device, connects a set-up one, and pairs, trusts and connects any other. Discovery runs while the page is open, on the adapters that were not already discovering.
- `power` (power-profiles-daemon, at `org.freedesktop.UPower.PowerProfiles` or the older `net.hadess.PowerProfiles`) lists the profiles with what each does and a radio button on the active one, in the order GNOME shows them: Performance, Balanced, Power Saver (power-profiles-daemon lists them the other way round). There is no filter entry on this page. Enter makes the highlighted profile active.

When a service is missing the page says so in a single row. When the Wi-Fi radio or every Bluetooth adapter is off, the single row is "Turn Wi-Fi on" or "Turn Bluetooth on", and Enter does that.

## Configuration

Ilia supports the following configuration via gsettings under the namespace `org.regolith-linux.ilia`:

- window-width: width of window in pixels
- window-height: height of window in pixels
- icon-size: size of icons in pixels or 0 to disable icons
- fuzzy-matching: also show rows whose main text holds the typed letters in order, with other letters between them (off by default); such rows are listed after the other matches
- match-fields: the fields of an application, besides its name, that the filter looks in: any of `generic-name`, `keywords` and `comment` (all three by default)
- hidden-apps: desktop file ids of applications never listed on the Applications page; `*` and `?` work as wildcards. `<desktop file id>#<action id>` leaves out one action of an application. Ctrl+Delete on the Applications page adds the highlighted application or action
- notification-sort-order: sort notifications by timestamp, `desc` for newest first (default) or `asc` for oldest first
- show-help: whether ilia has a help page (on by default). When it is off, a single page is shown without a tab row. The `--no-help` option leaves the help page out whatever this key says
- favorite-apps: desktop file ids of applications listed first on the Applications page, in alphabetical order, with their names in a slightly heavier font. Ctrl+f on the Applications page adds the highlighted application or removes it
- resident-mode: keep one launcher process in the background after its window closes, so that the next call in the same session shows its window at once (off by default). Switching it on trades the memory that background process keeps for a faster window: `gsettings set org.regolith-linux.ilia resident-mode true`. The `textlist`, `tracker`, `wifi`, `bluetooth` and `power` pages always start on their own. The background process ends when the setting is switched off, when the window manager or the display server goes away, and at the first call after ilia is upgraded or started with another language, home or data directories. With the setting off, every call starts from scratch and nothing stays running

When text is typed on the Applications page, the best name matches come first: the name equal to the text, then names starting with it, names with a word starting with each typed word, names containing each word, then matches through the generic name, and then through keywords or the comment. Within each group, favourites come first, in alphabetical order, then more frequently launched applications. On every page, matching ignores case and accents: `cafe` finds `Café` and `strasse` finds `Straße`.

Ctrl+Enter on the Applications page launches the highlighted application, or action, on a new workspace: the one with the lowest number that no workspace has, named by the `wm.workspace.NN.name` resource for that number when it is set.

### Example: Resetting screen width

```
gsettings reset org.regolith-linux.ilia window-width
```

## Dependencies

### Notifications

This page communicates with the [Rofication](https://github.com/regolith-linux/regolith-rofication) daemon for managing desktop notifications.

Delete removes the highlighted notification, Shift+Delete every notification on show, and Ctrl+Delete every notification of the highlighted notification's app, including those the filter hides.

### Keybindings

This page uses the comment format specified by [Remontoire](https://github.com/regolith-linux/remontoire) and reads the i3 config via it's local socket.

Enter or a click runs the row's binding in the window manager. A row with several keys, such as `<> k j h l`, runs the binding whose key is typed in the filter: `relative j` runs the `j` binding. Keys are typed as the page shows them, in any letter case. When the keys differ only in their modifiers, type those too: `shift enter`. With no key typed, the row's first binding runs.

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
