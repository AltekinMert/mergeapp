import AppKit
import ApplicationServices

let help = """
mergeapp <app1> <app2> [--40:60]   Pair windows on the first app's display
mergeapp <app1> <app2> -f          Start in native Split View (--fullscreen)
mergeapp --horizontal              Toggle the active pair between side by side and top/bottom
mergeapp --horizontal <app1> <app2>  Start or update a pair with the first app on top
mergeapp --version                 Show the installed version
mergeapp -list                     List running apps and process IDs
mergeapp -check <app1> <app2>      Check both windows without moving them
mergeapp -status                   Show the active pair
mergeapp -break                    Unpair and restore the previous layout

Windows open side by side by default. Use --horizontal for a top/bottom split.
With -f, macOS controls the split. Ratios and --horizontal apply on the desktop.
Drag an inner edge past the other window's minimum size to overlap the windows.
In zsh, press Tab to complete a running app name. If several apps match,
press Tab again to cycle through them. Press Space to accept a match.

Examples
  mergeapp Safari Notes
  mergeapp -saf -notes --60:40
  mergeapp Safari Notes --horizontal --40:60
  mergeapp "Visual Studio Code" '#1234'
"""

func running() -> [AppChoice] {
    NSWorkspace.shared.runningApplications.compactMap { app in
        guard app.activationPolicy == .regular, app.processIdentifier > 0, !app.isTerminated, let name = app.localizedName,
              !name.contains("\n") else { return nil }
        return AppChoice(name: name, pid: app.processIdentifier, bundle: app.bundleIdentifier)
    }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
}

func resolvePIDs(_ selection: Selection) throws -> [pid_t] {
    let apps = running()
    let pids = try [selection.left, selection.right].map { try AppChoice.find($0, in: apps) }
    guard pids[0] != pids[1] else { throw Problem("Choose two different apps.") }
    return pids
}

func resolve(_ selection: Selection) throws -> [Window] {
    let pids = try resolvePIDs(selection)
    guard AXIsProcessTrusted() else {
        throw Problem("Allow your terminal app in System Settings > Privacy & Security > Accessibility, then try again.")
    }
    return try pids.map { try Window(pid: $0) }
}

let args = Array(CommandLine.arguments.dropFirst())
let worker = args.first == "--worker"
do {
    switch args.first {
    case nil, "-h", "-help", "--help": print(help)
    case "--version": print("MergeApp 2.3.2")
    case "--horizontal" where args.count == 1:
        print(try Session().toggle())
    case "--names": running().forEach { print($0.name) }
    case "-list", "--list": running().forEach { print("\($0.name)\t#\($0.pid)") }
    case "-break", "--break", "-status", "--status":
        guard args.count == 1 else { throw Problem(help) }
        print(try Session().inspect(stop: args[0].hasSuffix("break")))
    case "-check", "--check":
        let windows = try resolve(Selection(Array(args.dropFirst())))
        for w in windows { print("\(w.name)  \(Int(w.original.width)) × \(Int(w.original.height))") }
        let area = try screenFor(windows[0].original)
        print("Available screen area  \(Int(area.width)) × \(Int(area.height))")
    case "--worker":
        _ = setsid()
        signal(SIGPIPE, SIG_IGN)
        try Session().run(Selection(Array(args.dropFirst())))
    default:
        _ = try Selection(args)
        try launch(args)
    }
} catch {
    if worker {
        if fcntl(STDOUT_FILENO, F_GETFD) != -1 {
            FileHandle.standardOutput.write(Data(("!" + englishMessage(for: error)).utf8))
        } else {
            NSLog("mergeapp: %@", englishMessage(for: error))
        }
    } else {
        FileHandle.standardError.write(Data(("mergeapp: " + englishMessage(for: error) + "\n").utf8))
    }
    exit(1)
}
