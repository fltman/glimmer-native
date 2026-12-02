// Reads every element of every window of an app the way an assistive tool does: role,
// title, description, value, help and the element that titles it. A view that can't stand
// being read (the Assistant's messages crashed the app on 2026-11-16) shows up as the app
// being gone afterwards, which scripts/test-accessibility.sh checks.
//   axread <pid>   → prints every text it read, one per line, then "<elements> elements in <windows> windows"
import ApplicationServices
import Foundation

//   axread <pid> --press <role> <name>   → presses the first element of that role with that name (to open a menu to read)
//   axread <pid> --show <role> <text>    → scrolls the first element with that name, or a text that contains it, into view (before a picture is taken)
//   axread <pid> --menu <role> <name>    → opens that element's context menu (AXShowMenu, as a right-click does), prints its items and closes it
//   axread <pid> --enabled <role> <name> → prints "enabled" or "disabled" for that element (a button that must be grey)
//   axread <pid> --titles                → prints "menu<TAB>title" for every item of every menu and "button<TAB>title" for every button in the windows (scripts/check-title-case.py)
//   axread <pid> --menus                 → prints "Menu › Submenu › Item<TAB>shortcut" for every item of every menu (scripts/check-manual.py)
//   axread <pid> --frame <role> <name>   → prints that element's place on screen as "x y width height" (points), for the-apps/tools/safepointer
//   axread <pid> --select <role> <text>  → selects the list row that element is in (AXSelected) and gives its list the focus,
//                                          without a click (a row may be off screen); a text that contains <text> is enough
//   axread <pid> --sheet                 → for a sheet on any of the app's windows (or else a dialog window of its own):
//                                          "text fields <n>", then each static text in it, one per line (nothing when none)
//   axread <pid> --window-frame <x> <y> <width> <height> → moves and sizes that app's first window (AXPosition, AXSize, in
//                                          points), and only that app's: a test places its own copy's window by its pid, never
//                                          through System Events, which reaches every app (2026-11-26)
// --set-value <role> <name> <text>: sets that element's AXValue, as Voice Control and dictation do (COMFORT 83: a SwiftUI
// text field shows a text set so, and a test checks that its binding gets it too). The text is taken off so the rest
// reads the arguments as for the other role-and-name options.
let setText: String? = CommandLine.arguments.count == 6 && CommandLine.arguments[2] == "--set-value" ? CommandLine.arguments[5] : nil
let arguments = setText == nil ? CommandLine.arguments : Array(CommandLine.arguments.prefix(5))
guard arguments.count == 2 || (arguments.count == 3 && ["--titles", "--menus", "--sheet"].contains(arguments[2])) || (arguments.count == 5 && ["--press", "--frame", "--show", "--enabled", "--menu", "--select", "--set-value"].contains(arguments[2]))
        || (arguments.count == 7 && arguments[2] == "--window-frame" && arguments[3...].allSatisfy { Double($0) != nil }), let pid = pid_t(arguments[1]) else {
    print("usage: axread <pid> [--press <role> <name> | --frame <role> <name> | --show <role> <text> | --enabled <role> <name> | --menu <role> <name> | --select <role> <text> | --set-value <role> <name> <text> | --window-frame <x> <y> <width> <height> | --sheet]"); exit(2)
}
func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
var count = 0
func read(_ element: AXUIElement, depth: Int) {
    count += 1
    for name in [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute,
                 kAXRoleDescriptionAttribute, kAXIdentifierAttribute, kAXEnabledAttribute] {
        let value = attribute(element, name as String)
        if [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].contains(name), let text = value as? String, !text.isEmpty {
            print(text.replacingOccurrences(of: "\n", with: " "))
        }
    }
    if let title = attribute(element, kAXTitleUIElementAttribute as String) {
        _ = attribute(title as! AXUIElement, kAXValueAttribute as String)
    }
    // What a slider or stepper says its value is ("0.25 stops"): the words VoiceOver speaks for it.
    if let spoken = attribute(element, kAXValueDescriptionAttribute as String) as? String, !spoken.isEmpty {
        print(spoken.replacingOccurrences(of: "\n", with: " "))
    }
    guard depth < 60, let children = attribute(element, kAXChildrenAttribute as String) as? [AXUIElement] else { return }
    for child in children { read(child, depth: depth + 1) }
}
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 5)
let windows = attribute(app, kAXWindowsAttribute as String) as? [AXUIElement] ?? []
if arguments.count == 3, arguments[2] == "--sheet" {
    // A sheet on any of the app's windows; else a panel of its own (a save panel without a window to attach to).
    let sheets = windows.flatMap { (attribute($0, kAXChildrenAttribute as String) as? [AXUIElement] ?? [])
        .filter { attribute($0, kAXRoleAttribute as String) as? String == "AXSheet" } }
    let dialogs = windows.filter { ["AXDialog", "AXSystemDialog"].contains(attribute($0, kAXSubroleAttribute as String) as? String ?? "") }
    guard let sheet = sheets.first ?? dialogs.first else { exit(0) }
    var fields = 0, texts: [String] = []
    func walk(_ e: AXUIElement, depth: Int) {
        let role = attribute(e, kAXRoleAttribute as String) as? String
        if role == "AXTextField" { fields += 1 }
        if role == "AXStaticText", let v = attribute(e, kAXValueAttribute as String) as? String, !v.isEmpty { texts.append(v.replacingOccurrences(of: "\n", with: " ")) }
        guard depth < 60 else { return }
        for c in attribute(e, kAXChildrenAttribute as String) as? [AXUIElement] ?? [] { walk(c, depth: depth + 1) }
    }
    walk(sheet, depth: 0)
    print("text fields \(fields)")
    texts.forEach { print($0) }
    exit(0)
}
if arguments.count == 7, arguments[2] == "--window-frame" {
    guard let window = windows.first else { print("no window"); exit(1) }
    let n = arguments[3...].compactMap(Double.init)
    var origin = CGPoint(x: n[0], y: n[1]), size = CGSize(width: n[2], height: n[3])
    let moved = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &origin)!)
    let sized = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
    guard moved == .success, sized == .success else { print("couldn't place the window (position \(moved.rawValue), size \(sized.rawValue))"); exit(1) }
    exit(0)
}
if arguments.count == 3, arguments[2] == "--menus" {
    /// "⇧⌘S" from the item's key and modifier bits (0 is ⌘ alone; 1 ⇧, 2 ⌥, 4 ⌃, 8 means no ⌘).
    func shortcut(_ item: AXUIElement) -> String {
        guard var key = attribute(item, kAXMenuItemCmdCharAttribute as String) as? String, !key.isEmpty else { return "" }
        let bits = (attribute(item, kAXMenuItemCmdModifiersAttribute as String) as? Int) ?? 0
        switch key { case "\u{7F}", "\u{08}": key = "⌫"; case "\r": key = "↩"; case "\t": key = "⇥"; case " ": key = "Space"; case "\u{1B}": key = "⎋"; default: key = key.uppercased() }
        return (bits & 4 != 0 ? "⌃" : "") + (bits & 2 != 0 ? "⌥" : "") + (bits & 1 != 0 ? "⇧" : "") + (bits & 8 == 0 ? "⌘" : "") + key
    }
    func walk(_ element: AXUIElement, path: [String], depth: Int) {
        let role = attribute(element, kAXRoleAttribute as String) as? String ?? ""
        var path = path
        if role == kAXMenuItemRole as String || role == kAXMenuBarItemRole as String,
           let title = attribute(element, kAXTitleAttribute as String) as? String, !title.isEmpty {
            if ["Apple", "Open Recent", "Services"].contains(title) { return }
            path.append(title)
            if role == kAXMenuItemRole as String { print(path.joined(separator: " › ") + "\t" + shortcut(element)) }
        }
        guard depth < 60, let children = attribute(element, kAXChildrenAttribute as String) as? [AXUIElement] else { return }
        for child in children { walk(child, path: path, depth: depth + 1) }
    }
    if let bar = attribute(app, kAXMenuBarAttribute as String) { walk(bar as! AXUIElement, path: [], depth: 0) }
    exit(0)
}
if arguments.count == 3 {
    func titles(_ element: AXUIElement, depth: Int, menu: Bool) {
        let role = attribute(element, kAXRoleAttribute as String) as? String ?? ""
        // A SwiftUI button says its title as its description.
        let said = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { attribute(element, $0 as String) as? String }.first { !$0.isEmpty }
        if let title = said {
            if menu, role == kAXMenuItemRole as String || role == kAXMenuBarItemRole as String { print("menu\t\(title)") }
            if !menu, [kAXButtonRole as String, kAXMenuButtonRole as String].contains(role) { print("button\t\(title)") }
        }
        // Not Glimmer's own titles: the Apple menu, the files the person opened lately, the system's services.
        if menu, let said, ["Apple", "Open Recent", "Services"].contains(said) { return }
        guard depth < 60, let children = attribute(element, kAXChildrenAttribute as String) as? [AXUIElement] else { return }
        for child in children { titles(child, depth: depth + 1, menu: menu) }
    }
    if let bar = attribute(app, kAXMenuBarAttribute as String) { titles(bar as! AXUIElement, depth: 0, menu: true) }
    for window in windows { titles(window, depth: 0, menu: false) }
    exit(0)
}
if arguments.count == 5 {
    func find(_ element: AXUIElement, depth: Int) -> AXUIElement? {
        if arguments[3] == "any" || attribute(element, kAXRoleAttribute as String) as? String == arguments[3] {   // "any": whatever its role
            var names = [attribute(element, kAXDescriptionAttribute as String) as? String, attribute(element, kAXTitleAttribute as String) as? String]
            if let title = attribute(element, kAXTitleUIElementAttribute as String) {
                names.append(attribute(title as! AXUIElement, kAXValueAttribute as String) as? String)
            }
            // A pop-up can also be named by what it shows now: two pop-ups with the same label are told apart so.
            if attribute(element, kAXRoleAttribute as String) as? String == "AXPopUpButton" { names.append(attribute(element, kAXValueAttribute as String) as? String) }
            if names.contains(arguments[4]) { return element }
            // To bring something into view, a text that contains the words is enough.
            if arguments[2] == "--show", let value = attribute(element, kAXValueAttribute as String) as? String, value.contains(arguments[4]) { return element }
            if arguments[2] == "--select", names.contains(where: { $0?.contains(arguments[4]) == true }) { return element }
        }
        guard depth < 60 else { return nil }
        for child in attribute(element, kAXChildrenAttribute as String) as? [AXUIElement] ?? [] {
            if let hit = find(child, depth: depth + 1) { return hit }
        }
        return nil
    }
    for window in windows {
        if let hit = find(window, depth: 0) {
            if arguments[2] == "--show" {
                // Brought into view through the scroll bar of the scroll area it sits in: the element's own
                // "scroll to visible" does nothing for SwiftUI's lists and forms.
                func frame(_ e: AXUIElement) -> CGRect? {
                    var point = CGPoint.zero, size = CGSize.zero
                    guard let p = attribute(e, kAXPositionAttribute as String), let z = attribute(e, kAXSizeAttribute as String),
                          AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(z as! AXValue, .cgSize, &size) else { return nil }
                    return CGRect(origin: point, size: size)
                }
                var area: AXUIElement? = hit
                while let current = area, attribute(current, kAXRoleAttribute as String) as? String != "AXScrollArea" {
                    area = attribute(current, kAXParentAttribute as String).map { $0 as! AXUIElement }
                }
                guard let area, let bar = attribute(area, kAXVerticalScrollBarAttribute as String), let view = frame(area) else { print("in view (nothing to scroll)"); exit(0) }
                func inView() -> Bool { frame(hit).map { $0.minY >= view.minY && $0.maxY <= view.maxY } ?? false }
                if inView() { print("in view"); exit(0) }
                for step in 0...20 {
                    AXUIElementSetAttributeValue(bar as! AXUIElement, kAXValueAttribute as CFString, NSNumber(value: Double(step) / 20))
                    usleep(120_000)
                    if inView() { print("shown"); exit(0) }
                }
                print("found, but it could not be scrolled into view"); exit(1)
            }
            if arguments[2] == "--select" {
                var row: AXUIElement? = hit
                while let r = row, attribute(r, kAXRoleAttribute as String) as? String != "AXRow" {
                    row = attribute(r, kAXParentAttribute as String).map { $0 as! AXUIElement }
                }
                guard let row else { print("not in a list row"); exit(1) }
                var list: AXUIElement? = attribute(row, kAXParentAttribute as String).map { $0 as! AXUIElement }
                while let l = list, !["AXOutline", "AXTable", "AXList"].contains(attribute(l, kAXRoleAttribute as String) as? String ?? "") {
                    list = attribute(l, kAXParentAttribute as String).map { $0 as! AXUIElement }
                }
                if let list { AXUIElementSetAttributeValue(list, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
                let result = AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue)
                // The row's place on screen too, for a real click when the list must have the keyboard.
                var point = CGPoint.zero, size = CGSize.zero
                if let p = attribute(row, kAXPositionAttribute as String), let z = attribute(row, kAXSizeAttribute as String),
                   AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(z as! AXValue, .cgSize, &size) {
                    print(result == .success ? "selected \(Int(point.x)) \(Int(point.y)) \(Int(size.width)) \(Int(size.height))" : "could not select (\(result.rawValue))")
                } else {
                    print(result == .success ? "selected" : "could not select (\(result.rawValue))")
                }
                exit(result == .success ? 0 : 1)
            }
            if arguments[2] == "--set-value", let setText {
                let result = AXUIElementSetAttributeValue(hit, kAXValueAttribute as CFString, setText as CFString)
                print(result == .success ? "set" : "could not set (\(result.rawValue))"); exit(result == .success ? 0 : 1)
            }
            if arguments[2] == "--enabled" {
                print((attribute(hit, kAXEnabledAttribute as String) as? Bool) == false ? "disabled" : "enabled"); exit(0)
            }
            if arguments[2] == "--frame" {
                var point = CGPoint.zero, size = CGSize.zero
                guard let p = attribute(hit, kAXPositionAttribute as String), let z = attribute(hit, kAXSizeAttribute as String),
                      AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(z as! AXValue, .cgSize, &size) else { print("no frame"); exit(1) }
                print("\(Int(point.x)) \(Int(point.y)) \(Int(size.width)) \(Int(size.height))"); exit(0)
            }
            if arguments[2] == "--menu" {
                // The context menu a right-click opens: shown through AXShowMenu (on the element, or the nearest
                // ancestor that offers it), read while it is open, then closed. Showing it blocks until it
                // closes, so it is shown from another thread.
                var target: AXUIElement? = hit
                func offersMenu(_ e: AXUIElement) -> Bool {
                    var names: CFArray?
                    return AXUIElementCopyActionNames(e, &names) == .success && ((names as? [String]) ?? []).contains(kAXShowMenuAction as String)
                }
                while let t = target, !offersMenu(t) { target = attribute(t, kAXParentAttribute as String).map { $0 as! AXUIElement } }
                guard let shown = target else { print("no element there offers a context menu"); exit(1) }
                let element = shown
                DispatchQueue.global().async { _ = AXUIElementPerformAction(element, kAXShowMenuAction as CFString) }
                func openMenu(_ e: AXUIElement, depth: Int) -> AXUIElement? {
                    if attribute(e, kAXRoleAttribute as String) as? String == "AXMenu" { return e }
                    guard depth < 8 else { return nil }
                    for child in attribute(e, kAXChildrenAttribute as String) as? [AXUIElement] ?? [] {
                        if attribute(child, kAXRoleAttribute as String) as? String == "AXMenuBar" { continue }
                        if let m = openMenu(child, depth: depth + 1) { return m }
                    }
                    return nil
                }
                for _ in 0..<30 {
                    usleep(100_000)
                    if let menu = openMenu(app, depth: 0) {
                        for item in attribute(menu, kAXChildrenAttribute as String) as? [AXUIElement] ?? [] {
                            let title = attribute(item, kAXTitleAttribute as String) as? String ?? ""
                            let enabled = (attribute(item, kAXEnabledAttribute as String) as? Bool) != false
                            let key = attribute(item, kAXMenuItemCmdCharAttribute as String) as? String ?? ""
                            print(title.isEmpty ? "—" : "\(title)\(enabled ? "" : " (disabled)")\(key.isEmpty ? "" : "\t⌘\(key)")")
                        }
                        _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString)
                        exit(0)
                    }
                }
                print("no context menu opened"); exit(1)
            }
            // A menu keeps the press from returning until it closes; the caller runs this in the background.
            _ = AXUIElementPerformAction(hit, kAXPressAction as CFString)
            print("pressed"); exit(0)
        }
    }
    print("no \(arguments[3]) named \(arguments[4])"); exit(1)
}
for window in windows { read(window, depth: 0) }
print("\(count) elements in \(windows.count) windows")
exit(windows.isEmpty ? 1 : 0)
