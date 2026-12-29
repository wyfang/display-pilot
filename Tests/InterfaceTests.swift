import AppKit

@main
private enum InterfaceTests {
    private final class Memory: PreferenceStorage {
        var values: [String: Any] = [:]
        func data(forKey key: String) -> Data? { values[key] as? Data }
        func object(forKey key: String) -> Any? { values[key] }
        func set(_ value: Any?, forKey key: String) { values[key] = value }
    }
    private static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let one = DisplayModeInfo(width: 1920, height: 1080, pixelWidth: 3840, pixelHeight: 2160, refreshRate: 60)
        let two = DisplayModeInfo(width: 1920, height: 1080, pixelWidth: 5760, pixelHeight: 3240, refreshRate: 60)
        let three = DisplayModeInfo(width: 1280, height: 720, pixelWidth: 1280, pixelHeight: 720, refreshRate: 60)
        precondition(one.label == two.label)
        let display = DisplayInfo(id: 1, name: "Screen", active: true, builtin: false, identity: "screen",
                                  currentMode: one, availableModes: [one, two, three], rotation: 0)
        let entry = DisplayPresetEntry(identity: "screen", name: "Screen", enabled: true, brightness: 0.5, contrast: 0, mode: three)
        let row = DisplayPresetRowView(display: display, entry: entry)
        let popups = descendants(row).compactMap { $0 as? NSPopUpButton }
        let popup = popups.first { $0.identifier?.rawValue == "presetMode" }!
        let rotation = popups.first { $0.identifier?.rawValue == "presetRotation" }!
        precondition(popup.numberOfItems == 4 && popup.indexOfSelectedItem == 3)
        var changed: DisplayPresetEntry?
        row.onChange = { changed = $0 }
        popup.selectItem(at: 2)
        _ = popup.sendAction(popup.action, to: popup.target)
        precondition(changed?.mode == two, "mode represented object preserves duplicate labels")
        rotation.selectItem(withTitle: "90°")
        _ = rotation.sendAction(rotation.action, to: rotation.target)
        precondition(changed?.rotation == 90 && changed?.mode == two.rotated(from: 0, to: 90),
                     "explicit rotation transposes selected logical and backing dimensions")
        precondition((popup.item(at: 1)?.representedObject as? DisplayModeInfo) == one.rotated(from: 0, to: 90),
                     "resolution list follows selected rotation")
        rotation.selectItem(withTitle: "270°")
        _ = rotation.sendAction(rotation.action, to: rotation.target)
        precondition(changed?.rotation == 270 && changed?.mode == two.rotated(from: 0, to: 90),
                     "switching between portrait angles preserves geometry")
        rotation.selectItem(withTitle: L("跟随当前", "Keep current"))
        _ = rotation.sendAction(rotation.action, to: rotation.target)
        precondition(changed?.rotation == nil && changed?.mode == two, "follow-current restores current orientation without fixing an angle")
        popup.selectItem(withTitle: L("保持当前", "Keep current"))
        _ = popup.sendAction(popup.action, to: popup.target)
        precondition(changed?.mode == nil, "keep-current resolution explicitly clears mode")
        rotation.selectItem(withTitle: "90°")
        _ = rotation.sendAction(rotation.action, to: rotation.target)
        precondition(changed?.mode == nil && popup.indexOfSelectedItem == 0, "rotation edits do not silently learn an unspecified resolution")
        var ambiguousEntry = entry
        ambiguousEntry.mode = three.rotated(from: 0, to: 90)
        let ambiguous = DisplayPresetRowView(display: display, entry: ambiguousEntry)
        precondition(descendants(ambiguous).compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains(L("请选择旋转角度", "Choose 90°")) },
                     "unknown portrait angle is explained instead of guessed")
        let ambiguousRotation = descendants(ambiguous).compactMap { $0 as? NSPopUpButton }.first { $0.identifier?.rawValue == "presetRotation" }!
        var resolved: DisplayPresetEntry?
        ambiguous.onChange = { resolved = $0 }
        ambiguousRotation.selectItem(withTitle: "270°")
        _ = ambiguousRotation.sendAction(ambiguousRotation.action, to: ambiguousRotation.target)
        precondition(resolved?.rotation == 270 && resolved?.mode == ambiguousEntry.mode,
                     "choosing the unknown portrait angle preserves the existing portrait resolution")
        precondition(descendants(ambiguous).compactMap { $0 as? NSTextField }.contains {
            $0.stringValue.contains(L("当前旋转 0°，应用预设时将切换为 270°", "from 0° to 270°"))
        }, "editor distinguishes the actual and saved rotation before applying")
        for preference in [nil, true, false] as [Bool?] {
            var blackoutEntry = ambiguousEntry
            blackoutEntry.brightness = 0
            blackoutEntry.rotation = 270
            blackoutEntry.applyGeometry = preference
            let blackout = DisplayPresetRowView(display: display, entry: blackoutEntry)
            let controls = descendants(blackout)
            let geometry = controls.compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "presetGeometry" }!
            let blackoutMode = controls.compactMap { $0 as? NSPopUpButton }.first { $0.identifier?.rawValue == "presetMode" }!
            let blackoutRotation = controls.compactMap { $0 as? NSPopUpButton }.first { $0.identifier?.rawValue == "presetRotation" }!
            let brightness = controls.compactMap { $0 as? NSSlider }.first { $0.identifier?.rawValue == "presetBrightness" }!
            let blackoutGeometry = preference ?? false
            precondition(geometry.isEnabled && geometry.state == (blackoutGeometry ? .on : .off)
                         && blackoutMode.isEnabled == blackoutGeometry && blackoutRotation.isEnabled == blackoutGeometry,
                         "zero brightness permits explicit geometry while preserving legacy defaults")
            precondition((blackoutMode.selectedItem?.representedObject as? DisplayModeInfo) == blackoutEntry.mode
                         && blackoutRotation.titleOfSelectedItem == "270°", "disabled geometry controls retain saved selections")
            precondition(!controls.compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("BetterDisplay Pro") },
                         "native rotation does not require BetterDisplay Pro")
            var blackoutChange: DisplayPresetEntry?
            blackout.onChange = { blackoutChange = $0 }
            brightness.doubleValue = 65
            _ = brightness.sendAction(brightness.action, to: brightness.target)
            let appliesGeometry = preference ?? true
            precondition(geometry.isEnabled && geometry.state == (appliesGeometry ? .on : .off)
                         && blackoutMode.isEnabled == appliesGeometry && blackoutRotation.isEnabled == appliesGeometry,
                         "raising brightness restores the explicit true, false or legacy geometry policy")
            precondition(blackoutChange?.brightness == 0.65 && blackoutChange?.applyGeometry == preference
                         && blackoutChange?.mode == blackoutEntry.mode && blackoutChange?.rotation == 270,
                         "raising brightness preserves the stored geometry data")
            brightness.doubleValue = 0
            _ = brightness.sendAction(brightness.action, to: brightness.target)
            precondition(blackoutChange == blackoutEntry && geometry.isEnabled
                         && blackoutMode.isEnabled == blackoutGeometry && blackoutRotation.isEnabled == blackoutGeometry,
                         "returning to zero preserves explicit geometry choices")
            let encoded = try! JSONEncoder().encode(blackoutChange!)
            let decoded = try! JSONDecoder().decode(DisplayPresetEntry.self, from: encoded)
            precondition(decoded == blackoutEntry && decoded.controlsGeometry == blackoutGeometry, "blackout editor roundtrip preserves the geometry policy")
        }
        var fractionalEntry = entry
        fractionalEntry.brightness = 0.006387486704078639
        fractionalEntry.applyGeometry = true
        let fractional = DisplayPresetRowView(display: display, entry: fractionalEntry)
        let fractionalControls = descendants(fractional)
        precondition(fractionalControls.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "0.6%" },
                     "existing sub-percent brightness is displayed as nonzero")
        let fractionalSlider = fractionalControls.compactMap { $0 as? NSSlider }.first { $0.identifier?.rawValue == "presetBrightness" }!
        var fractionalChange: DisplayPresetEntry?
        fractional.onChange = { fractionalChange = $0 }
        fractionalSlider.doubleValue = 0.4
        _ = fractionalSlider.sendAction(fractionalSlider.action, to: fractionalSlider.target)
        precondition(fractionalChange?.brightness == 0 && fractionalChange?.controlsGeometry == true,
                     "a slider value displayed as zero saves exactly zero without overriding explicit geometry")
        fractionalSlider.doubleValue = 0.6
        _ = fractionalSlider.sendAction(fractionalSlider.action, to: fractionalSlider.target)
        precondition(fractionalChange?.brightness == 0.01 && fractionalChange?.controlsGeometry == true,
                     "a slider value displayed as one percent saves exactly one percent")
        let memory = Memory()
        let store = PresetStore(defaults: memory)
        let legacy = store.load(displays: [display])
        precondition(legacy.presetA.applications == nil)
        var configured = legacy
        configured.presetA.applications = [PresetApp(bundleID: "test.example", path: "/Applications/Example.app", action: .open)]
        precondition(!PresetApplication.settingsUnchanged(executed: legacy.presetA, saved: configured.presetA))
        store.save(configured)
        precondition(store.load(displays: [display]) == configured)
        let controller = SettingsWindowController(store: store) { [display] }
        controller.present()
        let window = controller.window!
        precondition(window.frame.width == 620)
        if let screen = window.screen {
            precondition(window.frame.height >= min(440, screen.visibleFrame.height))
            precondition(window.frame.height <= min(828, screen.visibleFrame.height))
        }
        if let expected = ProcessInfo.processInfo.environment["EXPECTED_TITLE"] {
            precondition(window.title == expected, "Unexpected localized title: \(window.title)")
        }
        let root = window.contentView!
        root.layoutSubtreeIfNeeded()
        let controls = descendants(root)
        let panel = controls.first { $0.identifier?.rawValue == "applicationActions" }!
        let displayRow = controls.first { $0 is DisplayPresetRowView }!
        precondition(displayRow.convert(displayRow.bounds, to: nil).minY > panel.convert(panel.bounds, to: nil).maxY)
        let panelHeight = panel.frame.height
        precondition(panelHeight >= 36 && panelHeight < 144)
        let firstApp = controls.compactMap { $0 as? NSTextField }.first { $0.stringValue == "Example" }!
        precondition(panel.convert(panel.bounds, to: nil).maxY - firstApp.convert(firstApp.bounds, to: nil).midY < 72)
        let checks = controls.compactMap { $0 as? NSButton }.filter { [L("打开", "Open"), L("退出", "Quit")].contains($0.title) }.sorted { $0.tag < $1.tag }
        precondition(checks.map(\.state) == [.on, .off, .off, .off])
        checks[1].performClick(nil)
        checks[2].performClick(nil)
        precondition(checks.map(\.state) == [.off, .on, .on, .off])
        checks[2].performClick(nil)
        precondition(checks.map(\.state) == [.off, .on, .off, .off])
        precondition(store.load(displays: [display]) == configured, "editing must only affect the draft")
        let nameField = descendants(controller.window!.contentView!).compactMap { $0 as? NSTextField }.first { $0.isEditable }!
        nameField.stringValue = "Unsaved draft"
        controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: nameField))
        controller.present()
        precondition(nameField.stringValue == "Unsaved draft", "reopening visible settings preserves draft")
        let before = memory.data(forKey: "displayPresetsV5")
        controller.canSave = { false }
        let save = descendants(controller.window!.contentView!).compactMap { $0 as? NSButton }.first { $0.title == L("保存", "Save") }!
        _ = save.sendAction(save.action, to: save.target)
        precondition(memory.data(forKey: "displayPresetsV5") == before, "save handler enforces operation lock")
        controller.setSavingEnabled(false)
        precondition(!save.isEnabled)
        controller.canSave = { true }
        controller.setSavingEnabled(true)
        _ = save.sendAction(save.action, to: save.target)
        let updated = store.load(displays: [display])
        precondition(updated.presetA.applications?.first?.action == .quit)
        precondition(updated.presetB.applications?.first?.action == .unchanged)
        controller.window?.close()
        store.save(legacy)
        controller.present()
        root.layoutSubtreeIfNeeded()
        let emptyPanel = descendants(root).first { $0.identifier?.rawValue == "applicationActions" }!
        precondition(emptyPanel.frame.height > 0 && emptyPanel.frame.height < panelHeight,
                     "Expected a compact empty panel, got \(emptyPanel.frame.height) vs \(panelHeight)")
        let tabs = descendants(root).compactMap { $0 as? NSTabView }.first!
        precondition(tabs.tabViewItems.map(\.label) == [L("预设", "Presets"), L("通用", "General")])
        tabs.selectTabViewItem(at: 1)
        root.layoutSubtreeIfNeeded()
        precondition(window.toolbar?.selectedItemIdentifier?.rawValue == "general")
        precondition(window.title == L("通用", "General"))
        let general = descendants(root)
        let buttons = general.compactMap { $0 as? NSButton }
        precondition(buttons.contains { $0.title == "⌃⌥⌘-" } && buttons.contains { $0.title == "⌃⌥⌘=" })
        let shortcutEvent = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .shift],
                                             timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                             characters: "K", charactersIgnoringModifiers: "K", isARepeat: false, keyCode: 40)!
        let custom = PresetShortcut(event: shortcutEvent)!
        precondition(custom.title == "⌃⇧K" && custom.menuModifiers == [.control, .shift])
        let combination = PresetShortcuts(a: custom, b: PresetShortcuts.defaults.b)
        let persisted = try! JSONEncoder().encode(combination)
        precondition((try! JSONDecoder().decode(PresetShortcuts.self, from: persisted)) == combination)
        let delay = general.compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == "switchDelay" }!
        precondition(!(delay is NSComboBox))
        delay.stringValue = "17"
        let login = general.compactMap { $0 as? NSSwitch }.first { $0.accessibilityLabel() == L("登录时启动", "Launch at login") }!
        login.state = .on
        var savedGeneral: SettingsWindowController.GeneralSettings?
        controller.saveGeneral = { savedGeneral = $0; return nil }
        _ = save.sendAction(save.action, to: save.target)
        precondition(savedGeneral?.launchAtLogin == true && savedGeneral?.delay == 17)
        precondition(store.load(displays: [display]) == legacy, "saving general settings preserves presets")
        controller.window?.close()
        print("Interface: duplicate labels, rotation, independent blackout geometry, draft preservation and save lock passed")
    }
}
