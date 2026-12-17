import AppKit
import Darwin
import os

// The kernel releases the lock even if the worker is killed. Never signal a saved PID.
final class Session {
    let directory: URL
    private let descriptor: Int32
    private var state: URL { directory.appendingPathComponent("state") }

    init() throws {
        #if INTEGRATION
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("local.mergeapp-test-\(getuid())")
        #else
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("local.mergeapp-\(getuid())")
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        descriptor = open(directory.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw Problem("Could not open the session lock.") }
    }

    deinit { close(descriptor) }

    func acquire() throws -> Bool {
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return true }
        if errno == EWOULDBLOCK { return false }
        throw Problem("Could not lock the session.")
    }

    private func activePair() throws -> (request: URL, summary: String) {
        let data = try String(contentsOf: state, encoding: .utf8).split(separator: "\n", maxSplits: 1)
        guard data.count == 2, let token = UUID(uuidString: String(data[0])) else {
            throw Problem("Pairing is in progress. Try again in a moment.")
        }
        return (directory.appendingPathComponent(token.uuidString), String(data[1]))
    }

    func inspect(stop: Bool) throws -> String {
        if try acquire() { return "No active pair." }
        let (request, summary) = try activePair()
        if !stop { return summary }
        let result = request.appendingPathExtension("result")
        try Data().write(to: request)
        for _ in 0..<150 {
            Thread.sleep(forTimeInterval: 0.08)
            if FileManager.default.fileExists(atPath: result.path) {
                let errors = try String(contentsOf: result, encoding: .utf8)
                try FileManager.default.removeItem(at: result)
                if !errors.isEmpty { throw Problem(errors) }
                return "Pair removed. Previous layout restored."
            }
        }
        throw Problem("The background process did not confirm that the layout was restored.")
    }

    func toggle() throws -> String {
        if try acquire() { throw Problem("No active pair. Start one with mergeapp <app1> <app2>.") }
        return try send(.toggle)
    }

    private func send(_ command: LayoutCommand) throws -> String {
        let folder = try activePair().request.appendingPathExtension("commands")
        guard FileManager.default.fileExists(atPath: folder.path) else {
            throw Problem("This pair uses an older version. Run mergeapp -break and pair the apps again once.")
        }
        let request = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("request")
        let reply = request.appendingPathExtension("reply")
        try JSONEncoder().encode(command).write(to: request, options: .atomic)
        for _ in 0..<240 {
            Thread.sleep(forTimeInterval: 0.05)
            if FileManager.default.fileExists(atPath: reply.path) {
                let message = try String(contentsOf: reply, encoding: .utf8)
                try FileManager.default.removeItem(at: reply)
                if message.hasPrefix("!") { throw Problem(String(message.dropFirst())) }
                return message
            }
            if try acquire() { throw Problem("The pair ended before the layout change was confirmed.") }
        }
        try? FileManager.default.removeItem(at: request)
        throw Problem("Layout change unconfirmed. Run mergeapp -status to check the current layout.")
    }

    private func processCommands(in folder: URL, pair: Pair, publish: () throws -> Void) {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch {
            NSLog("mergeapp: %@", englishMessage(for: error))
            return
        }
        for file in files where file.pathExtension == "request" {
            let reply = file.appendingPathExtension("reply")
            let message: String
            do {
                let data = try Data(contentsOf: file)
                try FileManager.default.removeItem(at: file)
                try pair.apply(JSONDecoder().decode(LayoutCommand.self, from: data))
                try publish()
                message = pair.summary
            } catch {
                message = "!" + englishMessage(for: error)
            }
            do { try message.write(to: reply, atomically: true, encoding: .utf8) }
            catch { NSLog("mergeapp: %@", englishMessage(for: error)) }
        }
    }

    func run(_ selection: Selection) throws {
        guard try acquire() else {
            guard !selection.fullScreen else { throw Problem("Start a new pair with -f after running mergeapp -break.") }
            guard selection.axis == .stacked else { throw Problem("A pair is already active. Run mergeapp -break first.") }
            print(try send(.stack(resolvePIDs(selection), selection.requestedFraction)))
            return
        }
        try Data().write(to: state, options: .atomic)
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApp.finishLaunching()
        let pair = try Pair(resolve(selection), fraction: selection.fraction, axis: selection.axis)
        let token = UUID().uuidString
        let request = directory.appendingPathComponent(token)
        let commands = request.appendingPathExtension("commands")
        try FileManager.default.createDirectory(at: commands, withIntermediateDirectories: false)
        defer { rmdir(commands.path) }
        var stopping = false
        let signals = [SIGINT, SIGTERM, SIGHUP].map { number -> DispatchSourceSignal in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                os_log("MergeApp pair ended: signal %d", number)
                stopping = true
            }
            source.resume()
            return source
        }
        defer { signals.forEach { $0.cancel() } }
        var errors = [String]()
        var summary = ""
        var replied = false
        func publish() throws {
            let current = pair.summary
            if current != summary {
                try "\(token)\n\(current)".write(to: state, atomically: true, encoding: .utf8)
                summary = current
            }
            if !replied && !pair.awaitingSplitResult {
                FileHandle.standardOutput.write(Data((summary + "\n").utf8))
                FileHandle.standardOutput.closeFile()
                replied = true
            }
        }
        do {
            try pair.start(fullScreen: selection.fullScreen)
            try publish()
            var next = Date()
            var wasDragging = false
            while !stopping {
                let dragging = NSEvent.pressedMouseButtons & 1 != 0
                let released = wasDragging && !dragging
                wasDragging = dragging
                if Date() >= next || dragging || released {
                    if FileManager.default.fileExists(atPath: request.path) {
                        os_log("MergeApp pair ended: explicit break")
                        break
                    }
                    if try !autoreleasepool(invoking: { try pair.tick(dragging: dragging) }) { break }
                    try publish()
                    if !dragging {
                        autoreleasepool { processCommands(in: commands, pair: pair, publish: publish) }
                    }
                    next = Date().addingTimeInterval(pair.pollInterval)
                }
                let deadline = Date().addingTimeInterval(dragging ? 1.0 / 120 : 1.0 / 60)
                autoreleasepool {
                    if let event = NSApp.nextEvent(matching: .any, until: deadline, inMode: .default, dequeue: true) {
                        NSApp.sendEvent(event)
                    }
                }
            }
        } catch { errors.append(englishMessage(for: error)) }
        errors += pair.restore()
        if FileManager.default.fileExists(atPath: request.path) {
            try errors.joined(separator: "\n").write(to: request.appendingPathExtension("result"), atomically: true, encoding: .utf8)
            try FileManager.default.removeItem(at: request)
        }
        if !errors.isEmpty { throw Problem(errors.joined(separator: "\n")) }
        if !replied { throw Problem("The pair ended before Split View could be confirmed.") }
    }
}

func launch(_ args: [String]) throws {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = Bundle.main.executableURL
    process.arguments = ["--worker"] + args
    process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try process.run()
    let reply = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    guard !reply.isEmpty else { throw Problem("Could not start the background process.") }
    if reply.hasPrefix("!") { throw Problem(String(reply.dropFirst())) }
    print(reply, terminator: "")
}
