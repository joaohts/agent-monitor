import AppKit
import Carbon.HIToolbox

// MARK: - Global hotkeys (Carbon — works while other apps are fullscreen,
// requires no Accessibility / Input Monitoring permission)

@MainActor
final class HotKeyManager {
    private weak var store: AgentStore?
    private var refs: [EventHotKeyRef?] = []
    private var handler: EventHandlerRef?

    private static let toggleID: UInt32 = 1
    private static let cornerID: UInt32 = 2
    private static let cycleID: UInt32 = 3
    private static let expandID: UInt32 = 4
    // ⌥1…9 jump to pill N (an agent's tab, or a folded window). IDs 11…19 so
    // they don't collide with the above.
    private static let jumpBaseID: UInt32 = 11

    init(store: AgentStore) {
        self.store = store
        install()
    }

    private func install() {
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: OSType(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData -> OSStatus in
            guard let event = event, let userData = userData else { return noErr }
            var hkID = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hkID
            )
            let mgr = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            let id = hkID.id
            Task { @MainActor in mgr.handle(id: id) }
            return noErr
        }, 1, &spec, selfPtr, &handler)

        // Toggle / corner keep ⌥⌘ (infrequent). Jumps + cycle use bare ⌥ so
        // they're one-handed; the only cost is typing ⌥-digit special glyphs.
        let cmdOpt = UInt32(cmdKey | optionKey)
        let opt = UInt32(optionKey)
        register(id: Self.toggleID, keyCode: UInt32(kVK_ANSI_B), mods: cmdOpt)
        register(id: Self.cornerID, keyCode: UInt32(kVK_ANSI_C), mods: cmdOpt)
        // The same action without the keyboard, so the corner move can be
        // exercised from a script: post "com.local.agentmonitor.cycleCorner".
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.local.agentmonitor.cycleCorner"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.store?.cycleBubbleCorner() }
        }
        register(id: Self.expandID, keyCode: UInt32(kVK_ANSI_E), mods: cmdOpt)

        // Jump/cycle only make sense with Ghostty. Don't claim ⌥-digit / ⌥`
        // globally on machines without it (would steal keys for no benefit).
        guard Ghostty.isInstalled else { return }
        register(id: Self.cycleID,  keyCode: UInt32(kVK_ANSI_Grave), mods: opt)
        let numberKeys = [
            kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
            kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
        ]
        for (i, key) in numberKeys.enumerated() {
            register(id: Self.jumpBaseID + UInt32(i), keyCode: UInt32(key), mods: opt)
        }
    }

    private func register(id: UInt32, keyCode: UInt32, mods: UInt32) {
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x41474D54 /* 'AGMT' */), id: id)
        RegisterEventHotKey(keyCode, mods, hkID, GetApplicationEventTarget(), 0, &ref)
        refs.append(ref)
    }

    private func handle(id: UInt32) {
        guard let store = store else { return }
        switch id {
        case Self.toggleID: store.toggleBubbles()
        case Self.cornerID: store.cycleBubbleCorner()
        case Self.expandID: store.toggleInactive()
        case Self.cycleID:  store.focusNextSession()
        case Self.jumpBaseID..<(Self.jumpBaseID + 9):
            store.focusBubble(at: Int(id - Self.jumpBaseID))
        default: break
        }
    }
}
