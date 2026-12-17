# MergeApp

Pair two running macOS apps from the terminal. Drag either window to move both, change the split with one command, and restore the original positions when you're done. Each app keeps its own menu bar, shortcuts, and Dock icon.

## Install with Homebrew

```zsh
brew install altekinmert/tap/mergeapp
mergeapp --version
mergeapp -list
```

The formula builds from source on your Mac using Apple's Command Line Tools. It installs zsh completion without editing your shell configuration. Open a new terminal tab after installation. If Tab completion is missing, follow [Homebrew's zsh setup](https://docs.brew.sh/Shell-Completion#configuring-completions-in-zsh).

If you previously installed from source, run `type -a mergeapp` to see which copy your shell uses. Remove the old installation using the steps below before switching to Homebrew.

## Install from source

1. On a Mac, install [Apple's Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/) with `xcode-select --install` if you don't already have Xcode or the tools.
2. Download and extract the [latest source release](https://github.com/AltekinMert/mergeapp/releases/latest), or clone the repository. Open Terminal in the folder containing `Makefile`.
3. Run `make install` as your regular user. It builds the Swift CLI locally, installs it in `~/.local/bin`, and adds a PATH and completion block to `${ZDOTDIR:-$HOME}/.zshrc`. The build uses only macOS system frameworks.
4. Open a new zsh tab and run `mergeapp --version` and `mergeapp -list`. In other shells, use `~/.local/bin/mergeapp` or add `~/.local/bin` to your PATH.

## First run

Allow the **terminal app you use to run MergeApp** in **System Settings → Privacy & Security → Accessibility**. On systems with a **Device Control and Data Access** pane, look there for the Accessibility permission. Only grant access to a trusted terminal. Other commands run through it can also control the interface.

## Quick start

Open a normal window in Safari and Notes, then try the following from any directory.

```zsh
mergeapp -check Safari Notes
mergeapp Safari Notes
mergeapp --horizontal
mergeapp --horizontal
mergeapp -status
mergeapp -break
```

The first `--horizontal` stacks the pair. The second returns it to side by side. Both commands reuse the same two windows. A single `-break` restores their positions from before pairing.

| Command | Result |
| --- | --- |
| `mergeapp -saf -notes --60:40` | Start a side-by-side pair with a 60/40 split. |
| `mergeapp Safari Notes -f` | Start a new pair in native macOS Split View. |
| `mergeapp --horizontal` | Toggle the active pair. Requires an existing pair. |
| `mergeapp --horizontal Safari Notes` | Put Safari above Notes. Start a pair if none is active. Repeating this command keeps Safari on top. |
| `mergeapp Notes Safari --horizontal --40:60` | Put Notes on top and request 40% of the height. |
| `mergeapp -status` | Show the effective ratio, direction and any overlap. |
| `mergeapp -break` | End the pair and restore the original windows. |

The preferred ratio follows each app when you switch direction or reverse the order. Specify a new ratio to override it. A different active pair stays untouched. Use `-break` before pairing other apps.

## Finding apps

Type the first few letters of an app name and press **Tab**. With multiple matches, the first Tab shows the choices and fills in the first one. Press Tab again to cycle, or press Space to accept the selection and start the next argument. For example, if Charles and ChatGPT are running, `cha` matches both and `char` matches Charles.

- A leading dash and the `.app` suffix are optional. Quote names containing spaces.
- If a name is ambiguous, use the full name or a quoted process ID from `mergeapp -list`, such as `mergeapp '#1234' Notes`.
- If a tab was already open during installation, load the completion script with `source ~/.local/share/mergeapp/completion.zsh` or open a new tab.
- `-check` identifies the windows and display area without moving anything. Minimum sizes are determined when the pair is created.

## Window controls

MergeApp uses native window controls. Drag either title bar to move the pair. Click inside either window to use that app's menu bar and keyboard shortcuts. Windows remain independent, so their movement can differ slightly while dragging.

You do not need to resize or move the windows first. MergeApp picks the display containing the largest part of the first window. It starts with a 50/50 side-by-side split and uses the sizes the apps actually accept. Windows may have different heights or leave a small gap.

### Native Split View (experimental)

Start a new pair with `mergeapp Safari Notes -f` or `mergeapp --fullscreen Safari Notes`. MergeApp invokes the macOS Full Screen Tile command directly. The system window picker may appear briefly. Leave the mouse idle while MergeApp verifies and clicks the other window's preview. If tiling is unavailable or the preview cannot be verified, MergeApp tries to arrange the pair on the desktop.

The command waits for the result. If it reports `Split View unconfirmed`, MergeApp leaves full screen unchanged and keeps checking. Use `mergeapp -status` to see the latest state. macOS controls the side-by-side layout and divider. Exit full screen on either side to switch to desktop pairing. Any requested ratio and `--horizontal` apply on the desktop, including fallback. Run `mergeapp -break` to restore the original windows.

The green button and full-screen shortcuts keep their normal behavior in desktop pairs. MergeApp pauses layout changes until you leave full screen.

### Smart Overlap

By default, MergeApp adjusts the split to fit both windows. If they need 1,760 points on a 1,728-point display, the shared strip is 32 points wide.

**Drag the inner edge of either window to give it more space.** When the other window reaches its minimum size, it stays against the outside edge and the window you are expanding slides over it. Drag back to reduce the overlap. This also works in a top/bottom split.

You can request the same behavior with a custom ratio. For example, `mergeapp Safari Notes --70:30` gives Safari 70% of the available width even if Notes needs more than 30%. Click a visible part of either app or use Cmd+Tab to bring it forward. Run `mergeapp -status` to see the overlap in points.

Move the pair to a larger display to recover the preferred split. If one app is larger than the whole display, MergeApp tries to keep its title bar accessible. Some content may remain covered or offscreen. Switch apps with Cmd+Tab if one covers the other completely.

Drag the inner edge to change the split. Drag an outer edge to resize the group. To move the group within the display, shrink it first. Activating either app brings both windows forward. Minimizing one minimizes both.

Run `mergeapp -break` to end the pair and restore the previous layout. Closing a paired window restores its companion. Force-quitting the background process prevents restoration.

## Limits

MergeApp supports one pair at a time. If an app has several windows, activate the desired window before pairing. Start with both windows in the same Space and out of full screen. Custom windows, fixed sizes, and Stage Manager may affect behavior. Each app retains its Dock icon and title bar.

## Update or uninstall

A running pair keeps using the version that started it. New features take effect the next time you pair windows. End the active pair with `mergeapp -break` before uninstalling.

- **Homebrew** — Run `brew update` and `brew upgrade altekinmert/tap/mergeapp` to update, or `brew uninstall altekinmert/tap/mergeapp` to remove the CLI.
- **Source** — Run `make install` from the new source folder to update. To uninstall, delete `~/.local/bin/mergeapp` and `~/.local/share/mergeapp/completion.zsh`, then remove the `# mergeapp zsh` block from your zsh configuration. Keep the PATH line if other tools use it.

## Development

With Xcode Command Line Tools installed, run `make` to build. Run `make test` for background checks of argument parsing, layout calculations, simulated Split View transitions and Tab completion in a private zsh session. These checks do not move windows or control the pointer.

**Interactive tests take over the desktop.** Use a dedicated macOS session with Accessibility permission and leave the mouse idle. The tests use a separate pair lock but share the session's display and pointer. Opt in for one command at a time.

- `MERGEAPP_UI_TESTS=1 make integration` opens temporary windows, switches focus and simulates clicks and drags.
- `MERGEAPP_UI_TESTS=1 make split-integration` switches Spaces and clicks a test preview to check native Split View and fallback.

## License

[MIT](LICENSE) © 2026 Mert Altekin
