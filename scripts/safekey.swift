// Synthetic keys for GUI tests, to one app's exact pid and nowhere else (series rule: synthetic input only to the
// app under test, checked before every key). Keys through System Events went to whatever app was in front, whatever
// the script named (2026-11-26); these are posted to the pid, and only while that pid is the front app.
//
//   safekey --pid <pid> key <code> [--cmd] [--shift] [--opt] [--ctrl]   → one key (a virtual key code: 36 Return, 53 Esc)
//   safekey --pid <pid> type <text>                                     → the text, as typed characters
//   safekey --pid <pid> front                                           → only the check: is that pid in front?
//
// Exit status: 0 posted (or in front), 3 refused (the pid isn't the front app; nothing was posted), 2 usage.
// Built by scripts/build-test-tools.sh, under the build lock, before a test takes the GUI lock.
import AppKit
import CoreGraphics

let a = CommandLine.arguments
guard a.count >= 4, a[1] == "--pid", let pid = pid_t(a[2]) else {
    print("usage: safekey --pid <pid> (key <code> [--cmd] [--shift] [--opt] [--ctrl] | type <text> | front)"); exit(2)
}
func inFront() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
/// `note`: what was not sent, or what happened.
func refuse(_ note: String) -> Never {
    let front = NSWorkspace.shared.frontmostApplication
    print("refused: pid \(pid) is not in front (\(front?.localizedName ?? "?") \(front?.processIdentifier ?? 0) is)\(note.isEmpty ? "" : "; \(note)")")
    exit(3)
}
let source = CGEventSource(stateID: .hidSystemState)
/// One key down and up, to the pid, the front checked just before.
func post(code: CGKeyCode, flags: CGEventFlags, text: [UniChar]? = nil) {
    guard inFront() else { refuse((text.map { "text \"\(String(utf16CodeUnits: $0, count: $0.count))\"" } ?? "key \(code)") + " not sent") }
    for down in [true, false] {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { exit(1) }
        e.flags = flags
        if var t = text { e.keyboardSetUnicodeString(stringLength: t.count, unicodeString: &t) }
        e.postToPid(pid)
    }
    usleep(30_000)
}
switch a[3] {
case "front":
    guard inFront() else { refuse("") }
case "key":
    guard a.count >= 5, let code = CGKeyCode(a[4]) else { print("key needs a code"); exit(2) }
    var flags: CGEventFlags = []
    for m in a.dropFirst(5) {
        switch m {
        case "--cmd": flags.insert(.maskCommand)
        case "--shift": flags.insert(.maskShift)
        case "--opt": flags.insert(.maskAlternate)
        case "--ctrl": flags.insert(.maskControl)
        default: print("unknown modifier \(m)"); exit(2)
        }
    }
    post(code: code, flags: flags)
case "type":
    guard a.count == 5 else { print("type needs one text"); exit(2) }
    for ch in a[4].utf16 { post(code: 0, flags: [], text: [ch]) }
default:
    print("unknown command \(a[3])"); exit(2)
}
guard inFront() else { refuse("it lost the front after the keys were posted") }
exit(0)
