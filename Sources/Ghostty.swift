import AppKit

// MARK: - Ghostty listing (plain values)

struct GhosttyWindow: Equatable {
    let id: String
    let name: String
}

/// A tab's focused terminal and where it sits.
struct GhosttyTerminal: Equatable {
    let id: String
    let cwd: String
    let name: String
    /// Ghostty's id of the window holding the tab (e.g. "tab-group-600001e06490").
    /// Empty when Ghostty didn't report one.
    let windowId: String
    let windowName: String
    /// 1-based position of the tab in its window.
    let tabIndex: Int
}

struct GhosttyListing: Equatable {
    var windows: [GhosttyWindow] = []
    var terminals: [GhosttyTerminal] = []
    /// False when some window came back without an id: such a listing cannot
    /// tell which named windows are gone.
    var windowIdsComplete = true

    static let fieldSeparator = "\u{1F}"
    static let recordSeparator = "\u{1E}"

    /// Parses the listing script's output: `W|id|name` per window, followed by
    /// `T|terminal id|cwd|window id|tab index|title` per tab of that window.
    static func parse(_ raw: String) -> GhosttyListing {
        var listing = GhosttyListing()
        var windowNames: [String: String] = [:]
        for record in raw.components(separatedBy: recordSeparator) where !record.isEmpty {
            let f = record.components(separatedBy: fieldSeparator)
            if f[0] == "W", f.count >= 3 {
                let name = f[2...].joined(separator: fieldSeparator)
                if f[1].isEmpty {
                    listing.windowIdsComplete = false
                } else {
                    listing.windows.append(GhosttyWindow(id: f[1], name: name))
                    windowNames[f[1]] = name
                }
            } else if f[0] == "T", f.count >= 6 {
                listing.terminals.append(GhosttyTerminal(
                    id: f[1], cwd: f[2],
                    name: f[5...].joined(separator: fieldSeparator),
                    windowId: f[3], windowName: windowNames[f[3]] ?? "",
                    tabIndex: Int(f[4]) ?? 0))
            }
        }
        return listing
    }
}

// MARK: - Ghostty bridge (AppleScript)

/// Talks to Ghostty over its AppleScript dictionary. Terminals carry a stable
/// `id`, so once a session is locked to a terminal id, focus + title-setting
/// are exact regardless of tab order or what else writes the title.
enum Ghostty {
    /// Whether Ghostty is installed at all. Gates the jump hotkeys, reconcile,
    /// and title-setting so non-Ghostty users don't lose ⌥-digit keys or run
    /// pointless AppleScript. Computed once.
    static let isInstalled: Bool = {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.mitchellh.ghostty") != nil
    }()

    private static func runScript(_ source: String) -> String? {
        var err: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&err)
        if let err = err {
            // -600 = app not running; not worth logging as an error.
            if (err[NSAppleScript.errorNumber] as? Int) != -600 {
                DebugLog.write("ghostty applescript: \(err)")
            }
            return nil
        }
        return result?.stringValue
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// One pass over Ghostty: every window (id, title) and, per window, every
    /// tab's focused terminal in tab order. nil when the script failed (so the
    /// caller must not conclude that anything closed); an empty listing when
    /// Ghostty isn't running or has no windows.
    static func list() -> GhosttyListing? {
        // Fields are split by the ASCII unit separator and records by the
        // record separator, so a title containing tabs or newlines is safe.
        let script = """
        tell application "Ghostty"
            if it is not running then return ""
            set fs to (character id 31)
            set rs to (character id 30)
            set out to ""
            repeat with w in windows
                set wid to ""
                set wname to ""
                try
                    set wid to (id of w) as text
                end try
                try
                    set wname to (name of w) as text
                end try
                set out to out & "W" & fs & wid & fs & wname & rs
                set i to 0
                repeat with tb in tabs of w
                    set i to i + 1
                    try
                        set t to focused terminal of tb
                        set out to out & "T" & fs & (id of t) & fs & (working directory of t) & fs & wid & fs & i & fs & (name of t) & rs
                    end try
                end repeat
            end repeat
            return out
        end tell
        """
        guard let raw = runScript(script) else { return nil }
        return GhosttyListing.parse(raw)
    }

    /// Every tab's focused terminal, in window→tab order. Empty if Ghostty
    /// isn't running or the listing failed.
    static func listTerminals() -> [GhosttyTerminal] {
        list()?.terminals ?? []
    }

    /// Focuses a Ghostty window by id: its first tab, as a folded window pill
    /// stands for the whole window rather than for one agent.
    static func focusWindow(id: String) {
        guard !id.isEmpty else { return }
        let script = """
        tell application "Ghostty"
            if it is not running then return
            repeat with w in windows
                set wid to ""
                try
                    set wid to (id of w) as text
                end try
                if wid is "\(esc(id))" then
                    repeat with tb in tabs of w
                        try
                            set t to focused terminal of tb
                            focus t
                            activate
                            return
                        end try
                    end repeat
                    activate
                    return
                end if
            end repeat
        end tell
        """
        _ = runScript(script)
    }

    /// Writes a title straight to a tab's tty as an OSC 2 escape — no
    /// AppleScript, no ambiguity about which tab receives it, and it overrides
    /// a previously pinned (set_surface_title) title. Control characters are
    /// stripped so a hostile custom name can't smuggle extra escapes.
    static func writeTitle(_ title: String, toTty tty: String) -> Bool {
        let clean = title.unicodeScalars.filter { $0.value >= 0x20 }.map(String.init).joined()
        guard let handle = FileHandle(forWritingAtPath: "/dev/\(tty)"),
              let data = "\u{1B}]2;\(clean)\u{07}".data(using: .utf8) else { return false }
        defer { try? handle.close() }
        handle.write(data)
        return true
    }

    /// Sets tab titles in one pass: a dictionary of terminalId → title.
    static func setTitles(_ titles: [String: String]) {
        guard !titles.isEmpty else { return }
        var branches = ""
        for (tid, title) in titles {
            branches += """
                if tid is "\(esc(tid))" then perform action "set_surface_title:\(esc(title))" on t

            """
        }
        let script = """
        tell application "Ghostty"
            if it is not running then return
            repeat with w in windows
                repeat with tb in tabs of w
                    try
                        set t to focused terminal of tb
                        set tid to id of t
        \(branches)
                    end try
                end repeat
            end repeat
        end tell
        """
        _ = runScript(script)
    }

    /// Focuses a terminal by stable id, falling back to the `occurrence`-th tab
    /// matching `cwd` if the id isn't found.
    static func focus(terminalId: String?, cwd: String, occurrence: Int) {
        let tid = terminalId ?? ""
        let occ = max(1, occurrence)
        let script = """
        tell application "Ghostty"
            if it is not running then return
            repeat with w in windows
                repeat with tb in tabs of w
                    try
                        set t to focused terminal of tb
                        if (id of t) is "\(esc(tid))" then
                            focus t
                            activate
                            return
                        end if
                    end try
                end repeat
            end repeat
            set n to 0
            repeat with w in windows
                repeat with tb in tabs of w
                    try
                        set t to focused terminal of tb
                        if (working directory of t) is "\(esc(cwd))" then
                            set n to n + 1
                            if n is \(occ) then
                                focus t
                                activate
                                return
                            end if
                        end if
                    end try
                end repeat
            end repeat
        end tell
        """
        _ = runScript(script)
    }
}
