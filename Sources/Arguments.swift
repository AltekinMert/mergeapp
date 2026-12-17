import Foundation

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func englishMessage(for error: Error) -> String {
    if let message = (error as? Problem)?.errorDescription { return message }
    let systemError = error as NSError
    return "System operation failed (\(systemError.domain), code \(systemError.code))."
}

struct Selection {
    let left: String
    let right: String
    let requestedFraction: CGFloat?
    var fraction: CGFloat { requestedFraction ?? 0.5 }
    let axis: SplitAxis
    let fullScreen: Bool

    init(_ arguments: [String]) throws {
        var args = arguments
        args.removeAll { $0 == "-f" || $0 == "--fullscreen" }
        guard arguments.count - args.count <= 1 else { throw Problem("Specify -f or --fullscreen only once.") }
        fullScreen = arguments.count != args.count
        if let index = args.firstIndex(of: "--horizontal") {
            args.remove(at: index)
            guard !args.contains("--horizontal") else { throw Problem("Specify --horizontal only once.") }
            axis = .stacked
        } else {
            axis = .sideBySide
        }
        guard (2...3).contains(args.count) else { throw Problem("Specify two running apps, e.g. mergeapp Safari Notes.") }
        func name(_ argument: String) throws -> String {
            var value = argument.hasPrefix("-") ? String(argument.dropFirst()) : argument
            if value.lowercased().hasSuffix(".app") { value.removeLast(4) }
            guard !value.isEmpty else { throw Problem("App names cannot be empty.") }
            return value
        }
        left = try name(args[0])
        right = try name(args[1])
        if args.count == 3 {
            let parts = args[2].dropFirst(2).split(separator: ":", omittingEmptySubsequences: false)
            guard args[2].hasPrefix("--"), parts.count == 2,
                  let a = Int(parts[0]), let b = Int(parts[1]), (1...99).contains(a), b == 100 - a else {
                throw Problem("Use two positive percentages that add up to 100, e.g. --40:60.")
            }
            requestedFraction = CGFloat(a) / 100
        } else {
            requestedFraction = nil
        }
    }
}

struct AppChoice {
    let name: String
    let pid: Int32
    let bundle: String?

    static func find(_ query: String, in apps: [AppChoice]) throws -> Int32 {
        let key = query.lowercased()
        let exact = apps.filter { $0.name.lowercased() == key || $0.bundle?.lowercased() == key || "#\($0.pid)" == key }
        let matches = exact.isEmpty ? apps.filter { $0.name.lowercased().hasPrefix(key) } : exact
        guard let first = matches.first else { throw Problem("No running app matches '\(query)'. Run mergeapp -list to see available apps.") }
        guard matches.count == 1 else {
            let options = matches.map { "\($0.name) ('#\($0.pid)')" }.joined(separator: ", ")
            throw Problem("Multiple matches: \(options). Use the full app name or '#PID'.")
        }
        return first.pid
    }
}
