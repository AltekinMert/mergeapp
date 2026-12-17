import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let role = CommandLine.arguments[1]
let menu = NSMenu()
let item = menu.addItem(withTitle: "App", action: nil, keyEquivalent: "")
item.submenu = NSMenu(title: "App")
let tools = menu.addItem(withTitle: role.capitalized, action: nil, keyEquivalent: "")
tools.submenu = NSMenu(title: role.capitalized)
let windowMenu = NSMenu(title: "Window")
menu.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = windowMenu
app.windowsMenu = windowMenu
app.mainMenu = menu
let area = NSScreen.screens[0].visibleFrame
let width = role == "left" || role == "second" ? 300 : (area.width * 0.55).rounded()
let height = role == "large" ? (area.height * 0.95).rounded() : 160
let window = NSWindow(contentRect: CGRect(x: 100, y: 240, width: max(480, width), height: 360),
                      styleMask: [.titled, .closable, .miniaturizable, .resizable],
                      backing: .buffered, defer: false)
window.title = "MergeApp test — " + role
window.collectionBehavior = [.fullScreenPrimary, role == "blocked" ? .fullScreenDisallowsTiling : .fullScreenAllowsTiling]
window.minSize = CGSize(width: width, height: height)
var frame = window.frame
frame.size.height = max(frame.height, height)
frame.origin = CGPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2)
window.setFrame(frame, display: false)
window.makeKeyAndOrderFront(nil)
Timer.scheduledTimer(withTimeInterval: 45, repeats: false) { _ in app.terminate(nil) }
app.run()
