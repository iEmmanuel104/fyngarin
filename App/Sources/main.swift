import AppKit

if CommandLine.arguments.contains("--selftest") {
    exit(SelfTest.run())
}
if let i = CommandLine.arguments.firstIndex(of: "--soak") {
    let seconds = CommandLine.arguments.dropFirst(i + 1).first.flatMap(Double.init) ?? 60
    exit(SelfTest.runSoak(seconds: seconds))
}
if let i = CommandLine.arguments.firstIndex(of: "--replay"), let path = CommandLine.arguments.dropFirst(i + 1).first {
    exit(SelfTest.runReplay(path: path))
}
if CommandLine.arguments.contains("--voicetest") {
    exit(SelfTest.runVoice())
}

let app = NSApplication.shared
let controller = AppCoordinator()
app.delegate = controller
app.setActivationPolicy(.accessory)  // menu-bar only, no Dock icon
app.run()
