import Foundation

/// What a request of agent steps is called in the History list and the Edit menu: its first step and who asked,
/// "Add Text · Agent" or "Add Text and 2 More · Flimmer". Every request used to be "Agent Edit", which said neither
/// what was done nor by whom (the product film's History tab, 2026-11-30).
public enum AgentHistoryName {
    /// Titles that title-casing the op's name would get wrong, or that the app already has under a menu's name.
    static let overrides: [String: String] = [
        "add_layer_effect": "Layer Style",
        "clear_selection": "Erase Selection",
        "develop_raw": "Develop RAW",
        "feather_selection": "Feather",
        "image_edit_composite": "Edit Image",
        "invert_selection": "Inverse",
        "path_to_selection": "Path to Selection",
        "resize_canvas": "Canvas Size",
        "resize_image": "Image Size",
        "select_rect": "Select Rectangle",
        "type_on_path": "Type on Path",
    ]

    /// The step's title in English: a key of the app's string catalogue. `command` is the title of run_command's
    /// command when it is known (its menu name, without the "…" that says a menu item asks first).
    public static func title(op: String, command: String? = nil) -> String {
        if op == "run_command", let command, !command.isEmpty {
            return command.hasSuffix("…") ? String(command.dropLast()) : command
        }
        return overrides[op] ?? op.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// The name from parts in the language it is shown in: the first step's title, how many steps follow it, and who
    /// asked. `andMore` words "Add Text and 2 More" in that language.
    public static func name(first: String, more: Int, by who: String, andMore: (String, Int) -> String) -> String {
        (more > 0 ? andMore(first, more) : first) + " · " + who
    }

    /// The English name, as agents are told it (undo and redo answer with it).
    public static func english(titles: [String], by who: String?) -> String {
        name(first: titles.first ?? "Agent Edit", more: max(0, titles.count - 1), by: who ?? "Agent") { "\($0) and \($1) More" }
    }
}
