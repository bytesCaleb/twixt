import AppKit
// Logs every change of the app in front, with the time, until the given number of seconds has passed.
let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
func say(_ a: NSRunningApplication?) {
    print(f.string(from: Date()), a?.bundleIdentifier ?? a?.localizedName ?? "-", "pid", a?.processIdentifier ?? 0); fflush(stdout)
}
say(NSWorkspace.shared.frontmostApplication)
NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
    say(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
}
RunLoop.main.run(until: Date().addingTimeInterval(Double(CommandLine.arguments[1]) ?? 60))
