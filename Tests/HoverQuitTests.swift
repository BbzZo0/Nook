import AppKit
import Carbon.HIToolbox

extension NookTests {
    static func testHoverQuit() {
        let geometry = Geometry(screen: CGRect(x: -25120, y: -24000, width: 1512, height: 982),
                                menu: 33, safe: 32, left: 665, right: 665)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let island = Island(geometry: geometry, store: Store(file: root.appendingPathComponent("tasks.json")),
                            media: Media(), inbox: CodexInbox(home: root))
        defer { island.tearDown() }
        var changes = [Bool]()
        island.quitHoverChanged = { [weak island] in changes.append(island?.quitHovered == true) }
        let compact = island.panel.frame
        let top = CGPoint(x: compact.midX, y: compact.maxY)
        precondition(island.containsGlass(at: top))
        precondition(!island.canQuitFromHover(at: top)) // ordered out
        precondition(!island.containsGlass(at: CGPoint(x: compact.minX + 1, y: compact.minY + 1)))
        precondition(!island.containsGlass(at: CGPoint(x: compact.midX, y: compact.minY - 1)))
        island.togglePin()
        island.open(.todos)
        let expanded = island.panel.frame
        let edge = CGPoint(x: expanded.minX + 8, y: expanded.maxY - 12)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(!island.containsGlass(at: edge)) // still transparent before the first frame
        }
        island.surface.apply(island.geometry, open: true, animated: false)
        precondition(island.containsGlass(at: edge))
        precondition(!island.containsGlass(at: CGPoint(x: expanded.minX + 1, y: expanded.minY + 1)))
        island.updateQuitHover(true)
        island.updateQuitHover(true)
        island.exited()
        precondition(island.pinned && island.expanded && changes == [true, false])
        island.updateQuitHover(true)
        island.tearDown()
        precondition(!island.quitHovered && changes == [true, false, true, false])
        precondition(SystemShortcut.Binding.hoverQuit.code == UInt32(kVK_ANSI_Q))
        precondition(SystemShortcut.Binding.hoverQuit.modifiers == UInt32(cmdKey))
        precondition(SystemShortcut.Binding.search.modifiers == UInt32(cmdKey | shiftKey))
        print("PASS — hover quit respects the glass outline, visibility, pinning and panel teardown")
        if CommandLine.arguments.contains("--test-hotkeys") { testSystemShortcut() }
    }

    // Opt in only. Deliver Carbon messages to the test process, never post a
    // system keystroke that could quit the foreground application.
    private static func testSystemShortcut() {
        func press(_ binding: SystemShortcut.Binding, _ generation: UInt32) {
            var event: EventRef?
            precondition(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                                     GetCurrentEventTime(), 0, &event) == noErr)
            defer { ReleaseEvent(event) }
            var key = EventHotKeyID(signature: binding.rawValue, id: generation)
            precondition(SetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &key) == noErr)
            SendEventToEventTarget(event, GetApplicationEventTarget())
        }
        var hits = 0
        let quit = SystemShortcut(.hoverQuit) { hits += 1 }
        precondition(!quit.active && quit.start() && quit.start())
        defer { quit.stop() }
        press(.search, 1)
        precondition(hits == 0)
        press(.hoverQuit, 1)
        precondition(hits == 1)
        quit.stop()
        precondition(!quit.active && quit.start())
        press(.hoverQuit, 1)
        precondition(hits == 1)
        press(.hoverQuit, 2)
        quit.stop()
        precondition(!quit.active && hits == 2)
        print("PASS — exclusive ⌘Q, search isolation, stale hotkey rejection and re-registration")
    }
}
