import AppKit

extension NookTests {
    static func testAccessoryReadings() throws {
        let name = "蓝牙耳机 双金标版"
        let headset = BluetoothOutput(name: name, uid: "test")
        let connected = try JSONSerialization.data(withJSONObject: ["SPBluetoothDataType": [[
            "device_connected": [[name: ["device_minorType": "Headset"]]]
        ]]])
        let row: [String: Any] = ["Name": name, "Type": "Accessory Source", "Transport Type": "Bluetooth",
            "Is Present": true, "Max Capacity": 100, "Current Capacity": 90, "Part Identifier": "Single"]
        let blank = "- (id=42) 90%; discharging present: true"
        precondition(BluetoothOutput.percentage(for: name, in: blank) == nil)
        let power = AccessoryPower([row])
        let level = headset.battery(accessories: { power }, report: { path, _ in
            precondition(!path.hasSuffix("pmset"))
            return connected
        })
        precondition(level == 90)
        var snapshot = BluetoothSnapshot(connected)!
        snapshot.fillMissingLevels(accessories: { power }) { fatalError("Unexpected fallback") }
        precondition(snapshot.uniqueLevel(for: name) == 90)
        func read(_ changes: [String: Any]) -> Int? {
            let entry = row.merging(changes) { _, new in new }
            return AccessoryPower([entry]).level(for: name) { nil }
        }
        precondition(read(["Current Capacity": 0]) == 0 && read(["Current Capacity": 100]) == 100)
        for invalid: [String: Any] in [["Is Present": false], ["Part Identifier": "Case"], ["Name": name + " Pro"],
            ["Name": ""], ["Type": "InternalBattery"], ["Transport Type": "USB"], ["Max Capacity": 200],
            ["Current Capacity": true], ["Current Capacity": -1], ["Current Capacity": 130]] {
            precondition(read(invalid) == nil)
        }
        precondition(AccessoryPower([row, row]).level(for: name) { 45 } == nil)
        print("PASS — named accessory power, blank pmset name, shared headset and device page readings, invalid sources")
    }

    static func testScenes() throws {
        try testAccessoryReadings()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NookScenes-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("todos.json")
        let data = try JSONSerialization.data(withJSONObject: ["SPBluetoothDataType": [[
            "controller_properties": ["controller_state": "attrib_on"],
            "device_connected": [
                ["Keys": ["device_minorType": "Keyboard", "device_batteryLevelMain": "70 %"]],
                ["Mouse": ["device_minorType": "Mouse"]],
                ["Buds": ["device_minorType": "Headset", "device_batteryLevelLeft": "45%",
                          "device_batteryLevelRight": 35, "device_batteryLevelCase": "90%"]],
                ["Pad": ["device_minorType": "Trackpad", "device_batteryLevel": 0]],
                ["Twin": ["device_batteryLevel": 120]],
                ["Twin": ["device_batteryLevel": true]]
            ],
            "device_not_connected": [["Old": ["device_minorType": "Keyboard", "device_batteryLevel": "97%"]]]
        ]]])
        var profileReads = 0
        let source = BluetoothProfile { profileReads += 1; return data }
        var snapshot = source.current()!
        precondition(source.current() == snapshot && profileReads == 1)
        precondition(snapshot.powered && snapshot.connectedCount == 6 && snapshot.devices.count == 7)
        precondition(snapshot.devices.last?.name == "Old" && snapshot.devices.last?.level == nil)
        precondition(snapshot.devices.first?.kind == .headset && snapshot.uniqueLevel(for: "Buds") == 35)
        precondition(snapshot.devices.first?.detail == "已连接  ·  左 45%  ·  右 35%  ·  盒 90%")
        precondition(snapshot.devices.first { $0.name == "Keys" }?.kind == .keyboard)
        precondition(snapshot.devices.first { $0.name == "Mouse" }?.kind == .mouse)
        precondition(snapshot.uniqueLevel(for: "Pad") == 0)
        snapshot.fillMissingLevels(accessories: { AccessoryPower([]) }) {
            "-Keys (id=1) 40%\n-Mouse (id=2) 15%\n-Old (id=3) 25%\n-Twin (id=4) 50%"
        }
        precondition(snapshot.uniqueLevel(for: "Keys") == 70 && snapshot.uniqueLevel(for: "Mouse") == 15)
        precondition(snapshot.devices.filter { $0.name == "Twin" }.allSatisfy { $0.level == nil })
        precondition(snapshot.uniqueLevel(for: "Old") == nil)
        let off = BluetoothSnapshot(Data(#"{"SPBluetoothDataType":[{"controller_properties":{"controller_state":"attrib_off"}}]}"#.utf8))
        precondition(off?.powered == false && off?.devices.isEmpty == true)
        precondition(BluetoothSnapshot(Data()) == nil && BluetoothSnapshot(Data("{}".utf8)) == nil)
        print("PASS — device types, left/right/case, offline, zero, invalid, duplicate names and power fallback")

        var reads = 0
        let bluetooth = BluetoothDevices {
            reads += 1
            return reads == 2 ? off : snapshot
        }
        let backend = FixtureAgenda()
        backend.authorization = .fullAccess
        let agenda = Agenda { backend }
        let store = Store(file: file, agenda: agenda, bluetooth: bluetooth)
        let inbox = CodexInbox(home: directory)
        let island = Island(geometry: Geometry(NSScreen.screens[0]), store: store, media: Media(), inbox: inbox)
        defer { island.tearDown() }
        island.open(.todos)
        let board = island.dashboard!
        island.togglePin()
        store.charge = HeadsetCharge(name: "Buds", level: 65)
        precondition(board.chargeBadge.accessibilityPerformPress() && board.page == .devices)
        precondition(island.makeOptionsMenu().item(withTitle: "蓝牙设备") != nil)
        func settle() {
            let end = Date().addingTimeInterval(2)
            while bluetooth.loading && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            precondition(!bluetooth.loading)
        }
        // The test panel is offscreen. Model two visible viewers explicitly.
        let first = NSObject(), second = NSObject()
        bluetooth.setVisible(true, for: first)
        bluetooth.setVisible(true, for: second)
        bluetooth.refresh()
        settle()
        precondition(store.charge?.level == 35 && board.chargeBadge.charge?.level == 35)
        precondition(reads == 1 && board.table.numberOfRows == 7 && board.table.rowHeight == DeviceRow.height)
        precondition(board.deviceBar?.count.stringValue == "6 台已连接" && board.frame.height == 360)
        let row = board.tableView(board.table, viewFor: nil, row: 0) as! DeviceRow
        precondition(row.toolTip?.contains("左 45%") == true)
        bluetooth.setVisible(false, for: first)
        let deviceBar = board.deviceBar!
        precondition(deviceBar.count.frame.maxX < deviceBar.outputs.frame.minX &&
                     deviceBar.outputs.frame.maxX < deviceBar.refresh.frame.minX && deviceBar.outputs.image != nil)
        board.deviceBar?.refresh.onPress?()
        settle()
        precondition(reads == 2 && board.table.numberOfRows == 0 && bluetooth.message.contains("已关闭"))
        board.deviceBar?.close.onPress?()
        precondition(board.page == .todos && board.deviceBar?.isHidden == true)
        bluetooth.setVisible(false, for: second)
        bluetooth.refresh()
        precondition(bluetooth.snapshot == nil && !bluetooth.loading)
        bluetooth.setVisible(true, for: first)
        bluetooth.setVisible(false, for: first)
        settle()
        precondition(bluetooth.snapshot == nil)
        print("PASS — Bluetooth badge, menu, scrolling device list, shared read, manual refresh and last-viewer cleanup")

        let clip = Clip(value: .image(Data([1]), .png), preview: "A", thumbnail: nil, cost: 1)
        store.clipboard.insert(clip)
        store.scenes.copied(clip)
        let thread = UUID().uuidString
        inbox.receive([CodexCompletion(thread: thread, turn: "1")])
        precondition(board.page == .todos && island.pinned)
        island.togglePin()
        island.collapse(animated: false)
        island.open(.devices)
        precondition(board.page == .devices)
        island.collapse(animated: false)
        island.beginDrop()
        precondition(board.page == .shelf && island.dropping)
        island.finishDrop([])
        precondition(board.page == .todos)
        island.collapse(animated: false)
        island.open()
        precondition(board.page == .screenshots && inbox.count == 1)
        island.collapse(animated: false)
        island.open()
        precondition(board.page == .codex && inbox.count == 1 && inbox.suggestedChat == nil)
        island.collapse(animated: false)
        island.open()
        precondition(board.page == .todos && inbox.count == 1)
        inbox.receive([CodexCompletion(thread: thread, turn: "2")])
        precondition(inbox.suggestedChat?.turn == "2")
        inbox.receive([CodexCompletion(thread: thread, turn: "2", alreadyRead: true)])
        precondition(inbox.count == 0 && inbox.suggestedChat == nil)
        store.scenes.copied(clip)
        precondition(store.scenes.next(store: store, inbox: inbox, agendaBanner: false,
                                       now: clip.captured.addingTimeInterval(16)) == nil)
        store.scenes.copied(clip)
        store.clipboard.clear(screenshots: true)
        precondition(store.scenes.next(store: store, inbox: inbox, agendaBanner: false) == nil)
        print("PASS — explicit actions, cancel drag, screenshot expiry and removal, Codex one-shot without acknowledgement")

        let day = Calendar.current.startOfDay(for: Date())
        let now = day.addingTimeInterval(11 * 3600)
        var meeting = backend.event("Meeting", now.addingTimeInterval(120))
        meeting.meeting = URL(string: "https://meet.google.com/abc-defg-hij")
        backend.rows = [backend.event("Lunch", now.addingTimeInterval(30)), meeting]
        agenda.open()
        func suggestion(_ time: Date) -> Page? {
            store.scenes.next(store: store, inbox: inbox, agendaBanner: false, now: time)
        }
        precondition(suggestion(now.addingTimeInterval(-190)) == nil)
        precondition(suggestion(now) == .agenda && suggestion(meeting.start) == nil)
        agenda.alerts = false
        precondition(suggestion(now) == nil)
        agenda.alerts = true
        store.scenes.openedMeeting(meeting)
        precondition(suggestion(now) == nil)
        inbox.receive([CodexCompletion(thread: thread, turn: "3")])
        board.entry.stringValue = "草稿"
        island.collapse(animated: false)
        island.open()
        precondition(board.page == .todos && board.entry.stringValue == "草稿" && inbox.count == 1)
        store.smartScenes = false
        board.entry.stringValue = ""
        island.collapse(animated: false)
        island.open()
        precondition(board.page == .todos && inbox.count == 1)
        precondition(backend.requests == 0)
        print("PASS — meeting lead window, alert opt-out, retained drafts and disabled smart scenes")
    }
}
