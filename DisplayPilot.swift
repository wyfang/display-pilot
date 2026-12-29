import AppKit
import Carbon
import CoreGraphics
import ServiceManagement
import UniformTypeIdentifiers

extension PresetApp {
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.deletingPathExtension().lastPathComponent }

    static func selectableID(for url: URL) -> String? {
        guard url.pathExtension.lowercased() == "app",
              let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty,
              id != Bundle.main.bundleIdentifier, id != "local.wangyifang.displaypilot",
              id != "com.apple.finder", id != "com.apple.dock",
              id != "com.apple.loginwindow" else { return nil }
        return id
    }

    private var instances: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path
        }
    }

    var satisfied: Bool { action == .unchanged || instances.isEmpty == (action == .quit) }

    @MainActor func perform() async -> String? {
        if action == .unchanged { return nil }
        guard Self.selectableID(for: url) == bundleID else {
            return L("无法确认「\(name)」的位置或身份，请重新添加。", "Cannot verify “\(name)”. Remove it and add it again.")
        }
        if satisfied { return nil }
        switch action {
        case .unchanged: return nil
        case .open:
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            } catch {
                return L("无法打开「\(name)」：\(error.localizedDescription)", "Could not open “\(name)”: \(error.localizedDescription)")
            }
        case .quit:
            for app in instances where !app.terminate() && !app.isTerminated {
                return L("「\(name)」拒绝退出。", "“\(name)” declined the quit request.")
            }
        }
        for _ in 0..<50 {
            if satisfied { return nil }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if satisfied { return nil }
        return action == .quit ? L("「\(name)」尚未退出，请检查是否有待保存的文稿。", "“\(name)” is still running. Check for unsaved documents.") : L("未确认「\(name)」已打开。", "Could not confirm that “\(name)” opened.")
    }
}


final class DisplayPresetRowView: NSBox {
    private var entry: DisplayPresetEntry
    private let display: DisplayInfo
    private var modes: [DisplayModeInfo]
    private let enabledButton: NSButton
    private let brightnessSlider: NSSlider
    private let contrastSlider: NSSlider
    private let brightnessValue = NSTextField(labelWithString: "")
    private let contrastValue = NSTextField(labelWithString: "")
    private let modePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let rotationPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let geometryButton = NSButton(checkboxWithTitle: L("应用分辨率与旋转", "Apply resolution and rotation"), target: nil, action: nil)
    private let rotationHint = NSTextField(wrappingLabelWithString: "")
    var onChange: ((DisplayPresetEntry) -> Void)?

    init(display: DisplayInfo, entry: DisplayPresetEntry) {
        self.entry = entry
        self.display = display
        modes = []

        enabledButton = NSButton(checkboxWithTitle: display.name, target: nil, action: nil)
        brightnessSlider = NSSlider(value: entry.brightness * 100, minValue: 0, maxValue: 100, target: nil, action: nil)
        contrastSlider = NSSlider(value: entry.contrast * 100, minValue: -90, maxValue: 90, target: nil, action: nil)
        super.init(frame: .zero)

        boxType = .primary
        contentViewMargins = NSSize(width: 14, height: 12)
        titlePosition = .noTitle
        buildUI(display: display)
        updateControls()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func buildUI(display: DisplayInfo) {
        guard let contentView else { return }
        enabledButton.target = self
        enabledButton.action = #selector(enabledChanged)
        enabledButton.font = .systemFont(ofSize: 14, weight: .semibold)

        let status = NSTextField(labelWithString: display.active ? L("已连接", "Connected") : L("未连接", "Disconnected"))
        status.textColor = .secondaryLabelColor
        status.alignment = .right

        let header = NSStackView(views: [enabledButton, status])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.distribution = .fill

        brightnessSlider.target = self
        brightnessSlider.action = #selector(brightnessChanged)
        brightnessSlider.identifier = NSUserInterfaceItemIdentifier("presetBrightness")
        contrastSlider.target = self
        contrastSlider.action = #selector(contrastChanged)
        for value in [brightnessValue, contrastValue] {
            value.alignment = .right
            value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        }

        modePopup.target = self
        modePopup.action = #selector(modeChanged)
        modePopup.identifier = NSUserInterfaceItemIdentifier("presetMode")
        rotationPopup.target = self
        rotationPopup.action = #selector(rotationChanged)
        rotationPopup.identifier = NSUserInterfaceItemIdentifier("presetRotation")
        rotationPopup.addItem(withTitle: L("跟随当前", "Keep current"))
        for angle in DisplayRotation.angles {
            let item = NSMenuItem(title: "\(angle)°", action: nil, keyEquivalent: "")
            item.representedObject = NSNumber(value: angle)
            rotationPopup.menu?.addItem(item)
        }
        rebuildModePopup()
        geometryButton.target = self
        geometryButton.action = #selector(geometryChanged)
        geometryButton.identifier = NSUserInterfaceItemIdentifier("presetGeometry")

        let grid = NSGridView(views: [
            [fieldLabel(L("亮度", "Brightness")), brightnessSlider, brightnessValue],
            [fieldLabel(L("对比度", "Contrast")), contrastSlider, contrastValue],
            [fieldLabel(L("显示模式", "Display Mode")), geometryButton, NSView()],
            [fieldLabel(L("旋转", "Rotation")), rotationPopup, NSView()],
            [fieldLabel(L("分辨率", "Resolution")), modePopup, NSView()]
        ])
        grid.column(at: 0).width = 88
        grid.column(at: 1).xPlacement = .fill
        grid.column(at: 2).width = 54
        grid.rowSpacing = 10
        grid.columnSpacing = 10

        contrastSlider.toolTip = L("0% 为默认对比度", "0% is the default contrast")
        rotationHint.font = .systemFont(ofSize: 11)

        let stack = NSStackView(views: [header, grid, rotationHint])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            grid.widthAnchor.constraint(equalTo: stack.widthAnchor),
            rotationHint.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    private func fieldLabel(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.alignment = .right
        return label
    }

    private func modeForSelectedRotation(_ mode: DisplayModeInfo) -> DisplayModeInfo {
        guard let source = display.rotation, let target = entry.rotation else { return mode }
        return mode.rotated(from: source, to: target)
    }

    private func rebuildModePopup() {
        let available = display.availableModes.map(modeForSelectedRotation)
        modes = available
        if let saved = entry.mode, saved.matchingMode(in: modes) == nil { modes.append(saved) }
        modePopup.removeAllItems()
        modePopup.addItem(withTitle: L("保持当前", "Keep current"))
        for mode in modes {
            let unavailable = mode.matchingMode(in: available) == nil
            let pendingRotation = entry.rotation != nil && entry.rotation != display.rotation
            let suffix = unavailable ? L(" · 当前不可用", " · Unavailable") : (pendingRotation ? L(" · 旋转后可选", " · Available after rotation") : "")
            let item = NSMenuItem(title: mode.label + suffix, action: nil, keyEquivalent: "")
            item.representedObject = mode
            modePopup.menu?.addItem(item)
        }
        let selected = entry.mode
        if let selected, let index = modes.firstIndex(where: { $0.describesSameMode(as: selected) }) {
            modePopup.selectItem(at: index + 1)
        } else { modePopup.selectItem(at: 0) }
    }

    private func updateControls() {
        enabledButton.state = entry.enabled ? .on : .off
        brightnessSlider.doubleValue = entry.brightness * 100
        contrastSlider.doubleValue = entry.contrast * 100
        let percent = brightnessSlider.doubleValue
        brightnessValue.stringValue = percent > 0 && percent < 1
            ? (percent < 0.1 ? "<0.1%" : String(format: "%.1f%%", percent))
            : "\(Int(percent.rounded()))%"
        let contrast = Int(contrastSlider.doubleValue.rounded())
        contrastValue.stringValue = contrast > 0 ? "+\(contrast)%" : "\(contrast)%"
        brightnessSlider.isEnabled = entry.enabled
        contrastSlider.isEnabled = entry.enabled
        geometryButton.state = entry.controlsGeometry ? .on : .off
        geometryButton.isEnabled = entry.enabled
        modePopup.isEnabled = entry.enabled && entry.controlsGeometry
        rotationPopup.isEnabled = entry.enabled && entry.controlsGeometry
        rotationPopup.selectItem(at: entry.rotation.flatMap { DisplayRotation.angles.firstIndex(of: $0).map { $0 + 1 } } ?? 0)
        if entry.enabled && entry.controlsGeometry, entry.rotation == nil, let saved = entry.mode, let current = display.currentMode,
           !saved.hasSameOrientation(as: current) {
            rotationHint.stringValue = L("已保存分辨率与当前屏幕方向不同，请选择旋转角度；竖屏需明确选择 90° 或 270°。", "The saved resolution has a different orientation. Choose 90° or 270° for portrait.")
            rotationHint.textColor = .systemOrange
        } else if entry.enabled, let target = entry.requestedRotation, let current = display.rotation, target != current {
            rotationHint.stringValue = L("当前旋转 \(current)°，应用预设时将切换为 \(target)°。", "Applying this preset will rotate the display from \(current)° to \(target)°.")
            rotationHint.textColor = .systemOrange
        } else {
            rotationHint.stringValue = ""
        }
        rotationHint.isHidden = rotationHint.stringValue.isEmpty
    }

    private func publishChange() {
        updateControls()
        onChange?(entry)
    }

    @objc private func enabledChanged() {
        entry.enabled = enabledButton.state == .on
        publishChange()
    }

    @objc private func brightnessChanged() {
        // Make the visible integer percentage the value actually saved. Older
        // fractional preferences remain untouched until the slider is edited.
        brightnessSlider.doubleValue = brightnessSlider.doubleValue.rounded()
        entry.brightness = brightnessSlider.doubleValue / 100
        publishChange()
    }

    @objc private func contrastChanged() {
        entry.contrast = contrastSlider.doubleValue / 100
        publishChange()
    }

    @objc private func geometryChanged() {
        entry.applyGeometry = geometryButton.state == .on
        publishChange()
    }

    @objc private func modeChanged() {
        entry.mode = modePopup.selectedItem?.representedObject as? DisplayModeInfo
        publishChange()
    }

    @objc private func rotationChanged() {
        let selected = (rotationPopup.selectedItem?.representedObject as? NSNumber)?.intValue
        let target = selected ?? display.rotation
        if let saved = entry.mode, let target {
            if let original = entry.rotation {
                entry.mode = saved.rotated(from: original, to: target)
            } else if let current = display.currentMode, let source = display.rotation {
                let reference = current.rotated(from: source, to: target)
                if !saved.hasSameOrientation(as: reference) {
                    // This transforms only geometry to the explicitly selected
                    // orientation; it never guesses a missing 90/270 degree angle.
                    entry.mode = saved.rotated(from: 0, to: 90)
                }
            }
        }
        entry.rotation = selected
        rebuildModePopup()
        publishChange()
    }
}

struct PresetShortcut: Codable, Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let key: String

    func matches(_ other: Self) -> Bool { keyCode == other.keyCode && modifiers == other.modifiers }

    var menuModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }

    var title: String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { menuModifiers.contains($0.0) }.map(\.1).joined() + key.uppercased()
    }

    fileprivate init(keyCode: Int, modifiers: UInt32, key: String) {
        self.keyCode = UInt32(keyCode)
        self.modifiers = modifiers
        self.key = key
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.intersection([.control, .option, .command]).isEmpty,
              !flags.contains(.numericPad),
              let key = event.characters(byApplyingModifiers: [])?.lowercased(),
              key.unicodeScalars.count == 1, let scalar = key.unicodeScalars.first,
              CharacterSet.alphanumerics.union(.punctuationCharacters).union(.symbols).contains(scalar) else { return nil }
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        guard modifiers != UInt32(cmdKey) || !["q", "r", ","].contains(key) else { return nil }
        self.init(keyCode: Int(event.keyCode), modifiers: modifiers, key: key)
    }
}

struct PresetShortcuts: Codable, Equatable {
    let a: PresetShortcut
    let b: PresetShortcut

    static let defaults = Self(
        a: PresetShortcut(keyCode: kVK_ANSI_Minus, modifiers: UInt32(controlKey | optionKey | cmdKey), key: "-"),
        b: PresetShortcut(keyCode: kVK_ANSI_Equal, modifiers: UInt32(controlKey | optionKey | cmdKey), key: "=")
    )
}

final class SettingsWindowController: NSWindowController, NSTextFieldDelegate, NSWindowDelegate, NSTabViewDelegate, NSToolbarDelegate {
    private static let presetsItem = NSToolbarItem.Identifier("presets")
    private static let generalItem = NSToolbarItem.Identifier("general")
    struct GeneralSettings: Equatable {
        var delay = 0
        var verify = true
        var hotKeys = true
        var launchAtLogin = false
        var shortcuts = PresetShortcuts.defaults
    }

    private let store: PresetStore
    private let displayProvider: () -> [DisplayInfo]
    private let segmented = NSSegmentedControl(labels: [L("预设 A", "Preset A"), L("预设 B", "Preset B")], trackingMode: .selectOne, target: nil, action: nil)
    private let nameField = NSTextField(string: "")
    private let listStack = NSStackView()
    private let tabs = NSTabView()
    private let presetsTab = NSTabViewItem()
    private let generalTab = NSTabViewItem()
    private let delayField = NSTextField(string: "")
    private let verifyButton = NSSwitch()
    private let hotKeysButton = NSSwitch()
    private let loginButton = NSSwitch()
    private let approvalButton = NSButton(title: L("在系统设置中允许…", "Allow in System Settings…"), target: nil, action: nil)
    private let shortcutLabels = [NSTextField(labelWithString: ""), NSTextField(labelWithString: "")]
    private let shortcutButtons = [NSButton(), NSButton()]
    private let shortcutReset = NSButton()
    private var draftShortcuts = PresetShortcuts.defaults
    private var recordingMonitor: Any?
    private var presetWindowHeight: CGFloat?
    private var displays: [DisplayInfo] = []
    private var draft = PresetCollection(
        presetA: DisplayPreset(name: L("预设 A", "Preset A"), displays: []),
        presetB: DisplayPreset(name: L("预设 B", "Preset B"), displays: [])
    )
    private var originalDraft: PresetCollection?
    private var originalGeneral = GeneralSettings()
    var onSave: ((Bool) -> Void)?
    var loadGeneral: () -> GeneralSettings = { GeneralSettings() }
    var saveGeneral: (GeneralSettings) -> String? = { _ in nil }
    var loginRequiresApproval: () -> Bool = { false }
    var shortcutsUnavailable: () -> Bool = { false }
    var onShortcutRecording: ((Bool) -> Void)?
    var openBetterDisplay: (() -> Void)?
    var onPaneChanged: ((Bool) -> Void)?
    private let shortcutWarning = NSTextField(labelWithString: L("快捷键不可用", "Shortcuts unavailable"))
    var canSave: () -> Bool = { true }
    private let saveButton = NSButton(title: L("保存", "Save"), target: nil, action: nil)

    func setSavingEnabled(_ enabled: Bool) { saveButton.isEnabled = enabled }

    init(store: PresetStore, startsOnGeneral: Bool = false, displayProvider: @escaping () -> [DisplayInfo]) {
        self.store = store
        self.displayProvider = displayProvider
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 796),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.minSize = NSSize(width: 620, height: 440)
        if let available = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            var frame = window.frame
            frame.size.height = min(828, available.height)
            window.setFrame(frame, display: false)
        }
        window.center()
        super.init(window: window)
        window.delegate = self
        buildUI()
        buildToolbar()
        if startsOnGeneral { tabs.selectTabViewItem(generalTab) }
        updateToolbarSelection()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present() {
        if window?.isVisible == true {
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        displays = displayProvider()
        draft = store.load(displays: displays)
        originalDraft = draft
        originalGeneral = loadGeneral()
        delayField.stringValue = String(originalGeneral.delay)
        verifyButton.state = originalGeneral.verify ? .on : .off
        hotKeysButton.state = originalGeneral.hotKeys ? .on : .off
        loginButton.state = originalGeneral.launchAtLogin ? .on : .off
        draftShortcuts = originalGeneral.shortcuts
        updateShortcutButtons()
        showShortcutStatus()
        if segmented.selectedSegment < 0 { segmented.selectedSegment = 0 }
        updateSegmentLabels()
        rebuildRows()
        if tabs.selectedTabViewItem === presetsTab { resizeForSelectedPane() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let presetPage = NSView()
        presetsTab.label = L("预设", "Presets")
        presetsTab.view = presetPage
        generalTab.label = L("通用", "General")
        generalTab.view = buildGeneralPage()
        tabs.addTabViewItem(presetsTab)
        tabs.addTabViewItem(generalTab)
        tabs.tabViewType = .noTabsNoBorder
        tabs.selectTabViewItem(presetsTab)
        tabs.delegate = self

        segmented.selectedSegment = 0
        segmented.target = self
        segmented.action = #selector(segmentChanged)

        let nameLabel = NSTextField(labelWithString: L("名称", "Name"))
        nameField.delegate = self
        let header = NSStackView(views: [segmented, nameLabel, nameField])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 10

        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 12
        listStack.translatesAutoresizingMaskIntoConstraints = false

        let document = PresetDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(listStack)
        NSLayoutConstraint.activate([
            listStack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 2),
            listStack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -10),
            listStack.topAnchor.constraint(equalTo: document.topAnchor, constant: 2),
            listStack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -8)
        ])

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = document

        let save = saveButton
        save.target = self
        save.action = #selector(savePressed)
        save.keyEquivalent = "\r"
        let cancel = NSButton(title: L("取消", "Cancel"), target: self, action: #selector(cancelPressed))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [cancel, save])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        for view in [header, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            presetPage.addSubview(view)
        }
        let footerDivider = NSBox()
        footerDivider.boxType = .separator
        for view in [tabs, footerDivider, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            tabs.topAnchor.constraint(equalTo: content.topAnchor),
            tabs.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),
            header.leadingAnchor.constraint(equalTo: presetPage.leadingAnchor, constant: 20),
            header.trailingAnchor.constraint(equalTo: presetPage.trailingAnchor, constant: -20),
            header.topAnchor.constraint(equalTo: presetPage.topAnchor, constant: 16),
            segmented.widthAnchor.constraint(equalToConstant: 234),
            nameField.widthAnchor.constraint(greaterThanOrEqualToConstant: 180),

            scroll.leadingAnchor.constraint(equalTo: presetPage.leadingAnchor, constant: 18),
            scroll.trailingAnchor.constraint(equalTo: presetPage.trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            scroll.bottomAnchor.constraint(equalTo: presetPage.bottomAnchor, constant: -8),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            footerDivider.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -12),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)
        ])
    }

    private func buildToolbar() {
        let toolbar = NSToolbar(identifier: "DisplayPilotSettings")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconAndLabel
        window?.toolbarStyle = .preference
        window?.toolbar = toolbar
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.presetsItem, Self.generalItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let isGeneral = identifier == Self.generalItem
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = isGeneral ? generalTab.label : presetsTab.label
        item.image = NSImage(systemSymbolName: isGeneral ? "gearshape" : "display.2", accessibilityDescription: item.label)
        item.target = self
        item.action = #selector(selectPane(_:))
        return item
    }

    @objc private func selectPane(_ sender: NSToolbarItem) {
        window?.makeFirstResponder(nil)
        tabs.selectTabViewItem(sender.itemIdentifier == Self.generalItem ? generalTab : presetsTab)
    }

    private func updateToolbarSelection() {
        let isGeneral = tabs.selectedTabViewItem === generalTab
        window?.title = isGeneral ? generalTab.label : presetsTab.label
        window?.toolbar?.selectedItemIdentifier = isGeneral ? Self.generalItem : Self.presetsItem
    }

    private func buildGeneralPage() -> NSView {
        let page = NSScrollView()
        page.drawsBackground = false
        page.hasVerticalScroller = true
        page.scrollerStyle = .overlay
        let document = PresetDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        page.documentView = document
        let delayLabel = L("切换延时", "Switch delay")
        delayField.identifier = NSUserInterfaceItemIdentifier("switchDelay")
        delayField.setAccessibilityLabel(L("切换延时（秒）", "Switch delay in seconds"))
        delayField.toolTip = L("填写 0–60 秒", "Enter 0–60 seconds")
        delayField.alignment = .right
        delayField.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        delayField.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let delay = NSStackView(views: [delayField, NSTextField(labelWithString: L("秒", "seconds"))])
        delay.alignment = .centerY
        delay.spacing = 6

        let loginLabel = L("登录时启动", "Launch at login")
        loginButton.setAccessibilityLabel(loginLabel)
        approvalButton.target = self
        approvalButton.action = #selector(openLoginSettings)
        approvalButton.isHidden = true
        let login = NSStackView(views: [approvalButton, loginButton])
        login.alignment = .centerY
        let verifyLabel = L("核验亮度与对比度", "Verify brightness and contrast")
        verifyButton.setAccessibilityLabel(verifyLabel)
        let switching = settingsGroup([
            (NSTextField(labelWithString: loginLabel), login),
            (NSTextField(labelWithString: delayLabel), delay),
            (NSTextField(labelWithString: verifyLabel), verifyButton)
        ])

        let hotKeysLabel = L("全局快捷键", "Global shortcuts")
        hotKeysButton.setAccessibilityLabel(hotKeysLabel)
        hotKeysButton.target = self
        hotKeysButton.action = #selector(shortcutsToggled)
        for (index, button) in shortcutButtons.enumerated() {
            button.bezelStyle = .rounded
            button.tag = index
            button.target = self
            button.action = #selector(recordShortcut(_:))
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 128).isActive = true
        }
        shortcutReset.title = L("恢复默认", "Restore Defaults")
        shortcutReset.bezelStyle = .rounded
        shortcutReset.target = self
        shortcutReset.action = #selector(resetShortcuts)
        for label in shortcutLabels {
            label.lineBreakMode = .byTruncatingTail
            label.textColor = .secondaryLabelColor
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let shortcuts = settingsGroup([
            (NSTextField(labelWithString: hotKeysLabel), hotKeysButton),
            (shortcutLabels[0], shortcutButtons[0]),
            (shortcutLabels[1], shortcutButtons[1]),
            (NSView(), shortcutReset)
        ])
        shortcutWarning.textColor = .systemOrange
        let betterDisplay = NSButton(title: L("打开 BetterDisplay", "Open BetterDisplay"), target: self,
                                     action: #selector(openBetterDisplayPressed))

        let stack = NSStackView(views: [switching, shortcuts, shortcutWarning, betterDisplay])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: page.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: page.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: page.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -16),
            switching.widthAnchor.constraint(equalTo: stack.widthAnchor),
            shortcuts.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        return page
    }

    private func settingsGroup(_ rows: [(NSView, NSView)]) -> NSBox {
        let box = NSBox()
        box.titlePosition = .noTitle
        box.contentViewMargins = NSSize(width: 14, height: 10)
        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 6
        for (index, row) in rows.enumerated() {
            if index > 0 {
                let divider = NSBox()
                divider.boxType = .separator
                content.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            }
            let line = NSStackView(views: [row.0, NSView(), row.1])
            line.alignment = .centerY
            line.spacing = 8
            content.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            line.heightAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        }
        box.contentView = content
        return box
    }

    func windowDidBecomeKey(_ notification: Notification) {
        approvalButton.isHidden = !loginRequiresApproval()
    }

    func windowDidResignKey(_ notification: Notification) { stopRecording() }
    func windowWillClose(_ notification: Notification) { stopRecording() }

    func tabView(_ tabView: NSTabView, willSelect tabViewItem: NSTabViewItem?) {
        stopRecording()
    }

    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        updateToolbarSelection()
        resizeForSelectedPane()
        onPaneChanged?(tabViewItem === generalTab)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        if tabs.selectedTabViewItem === presetsTab { presetWindowHeight = window?.frame.height }
    }

    private func resizeForSelectedPane() {
        guard let window else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        var frame = window.frame
        let available = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        let presetHeight = presetWindowHeight ?? min(828, max(440, listStack.fittingSize.height + 224))
        let desired = tabs.selectedTabViewItem === generalTab ? CGFloat(490) : presetHeight
        let height = min(desired, available?.height ?? desired)
        frame.origin.y = max(frame.maxY - height, available?.minY ?? frame.maxY - height)
        frame.size.height = height
        window.setFrame(frame, display: true)
    }

    @objc private func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
    @objc private func openBetterDisplayPressed() { openBetterDisplay?() }

    private func updateShortcutButtons() {
        for (button, shortcut) in zip(shortcutButtons, [draftShortcuts.a, draftShortcuts.b]) {
            button.title = shortcut.title
            button.isEnabled = hotKeysButton.state == .on
        }
        shortcutReset.isEnabled = hotKeysButton.state == .on && draftShortcuts != .defaults
    }

    private func showShortcutStatus(_ message: String? = nil) {
        let status = message ?? (hotKeysButton.state == .on && draftShortcuts == originalGeneral.shortcuts && shortcutsUnavailable()
            ? L("快捷键不可用", "Shortcuts unavailable") : "")
        shortcutWarning.stringValue = status
        shortcutWarning.isHidden = status.isEmpty
    }

    @objc private func shortcutsToggled() {
        stopRecording()
        updateShortcutButtons()
        showShortcutStatus()
    }

    @objc private func resetShortcuts() {
        stopRecording()
        draftShortcuts = .defaults
        updateShortcutButtons()
        showShortcutStatus()
    }

    @objc private func recordShortcut(_ sender: NSButton) {
        stopRecording()
        let index = sender.tag
        sender.title = L("按下快捷键…", "Press Shortcut…")
        onShortcutRecording?(true)
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window, (event.window ?? NSApp.keyWindow) === window else { return event }
            if event.keyCode == UInt16(kVK_Escape) {
                self.stopRecording()
            } else if event.keyCode == UInt16(kVK_Tab), event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                self.stopRecording()
                return event
            } else if let shortcut = PresetShortcut(event: event) {
                self.draftShortcuts = index == 0 ? .init(a: shortcut, b: self.draftShortcuts.b)
                                                 : .init(a: self.draftShortcuts.a, b: shortcut)
                self.stopRecording()
            } else {
                self.showShortcutStatus(L("使用 ⌃、⌥ 或 ⌘ 加字符键", "Use Control, Option, or Command with a character key."))
            }
            return nil
        }
        if recordingMonitor == nil {
            onShortcutRecording?(false)
            updateShortcutButtons()
        }
    }

    private func stopRecording() {
        guard let recordingMonitor else { return }
        NSEvent.removeMonitor(recordingMonitor)
        self.recordingMonitor = nil
        onShortcutRecording?(false)
        updateShortcutButtons()
        showShortcutStatus()
    }

    private func rebuildRows() {
        listStack.arrangedSubviews.forEach {
            listStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let preset = selectedPreset
        nameField.stringValue = preset.name
        defer { appendAppControls() }
        if displays.isEmpty && preset.displays.isEmpty {
            let empty = NSTextField(labelWithString: L("无显示器", "No displays"))
            empty.textColor = .secondaryLabelColor
            listStack.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
            return
        }

        let knownIdentities = Set(displays.map(\.identity))
        let unresolved = preset.displays.filter { !knownIdentities.contains($0.identity) }.map { entry in
            DisplayInfo(id: 0, name: entry.name + L(" · 待重新绑定", " · Reconnect to identify"), active: false, builtin: false,
                        identity: entry.identity, currentMode: nil, availableModes: [], canControl: false)
        }
        for display in displays + unresolved {
            guard let entry = preset.displays.first(where: { $0.identity == display.identity }) else { continue }
            let row = DisplayPresetRowView(display: display, entry: entry)
            row.onChange = { [weak self] updated in
                self?.updateSelectedPresetEntry(updated)
            }
            listStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        }
    }

    private let columnNames = [NSTextField(labelWithString: ""), NSTextField(labelWithString: "")]

    // Earlier drafts stored only the actions configured for each preset.
    private var sharedApps: [PresetApp] {
        var seen = Set<String>()
        return ((draft.presetA.applications ?? []) + (draft.presetB.applications ?? []))
            .filter { seen.insert($0.bundleID).inserted }
    }

    private final class PresetDocument: NSView {
        override var isFlipped: Bool { true }
    }

    private func appendAppControls() {
        let apps = sharedApps
        let box = NSBox()
        box.identifier = NSUserInterfaceItemIdentifier("applicationActions")
        box.titlePosition = .noTitle
        box.contentViewMargins = NSSize(width: 12, height: 8)
        listStack.addArrangedSubview(box)
        box.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        let body = NSStackView()
        body.orientation = .vertical
        body.spacing = 5
        let container = box.contentView!
        body.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(body)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            body.topAnchor.constraint(equalTo: container.topAnchor),
            body.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        func row(_ views: [NSView], in stack: NSStackView) {
            let line = NSStackView(views: views)
            line.orientation = .horizontal
            line.alignment = .centerY
            line.spacing = 8
            stack.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        func symbol(_ name: String, _ title: String, _ selector: Selector) -> NSButton {
            let button = NSButton(image: NSImage(systemSymbolName: name, accessibilityDescription: title)!,
                                  target: self, action: selector)
            button.isBordered = false
            button.toolTip = title
            button.widthAnchor.constraint(equalToConstant: 24).isActive = true
            return button
        }
        let title = NSTextField(labelWithString: L("应用操作", "App Actions"))
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let add = symbol("plus.circle", L("添加应用", "Add App"), #selector(addApplication))
        guard !apps.isEmpty else {
            row([title, NSView(), add], in: body)
            box.heightAnchor.constraint(equalToConstant: 40).isActive = true
            return
        }
        for label in columnNames {
            label.removeFromSuperview()
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.font = .systemFont(ofSize: 12, weight: .medium)
            if label.constraints.isEmpty { label.widthAnchor.constraint(equalToConstant: 134).isActive = true }
        }
        row([title, NSView()] + columnNames + [add], in: body)
        let divider = NSBox()
        divider.boxType = .separator
        body.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        let rowHeight: CGFloat = 36
        let capacity = 4
        let listHeight = CGFloat(min(apps.count, capacity)) * rowHeight
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = apps.count > capacity
        scroll.scrollerStyle = .overlay
        let rows = NSStackView()
        rows.orientation = .vertical
        rows.spacing = 0
        rows.translatesAutoresizingMaskIntoConstraints = false
        let document = PresetDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rows)
        scroll.documentView = document
        body.addArrangedSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalTo: body.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: listHeight),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            rows.topAnchor.constraint(equalTo: document.topAnchor),
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            rows.bottomAnchor.constraint(equalTo: document.bottomAnchor)
        ])
        for (index, app) in apps.enumerated() {
            let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: app.path))
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 22).isActive = true
            let label = NSTextField(labelWithString: app.name)
            label.toolTip = app.path
            label.lineBreakMode = .byTruncatingMiddle
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let columns = [draft.presetA, draft.presetB].enumerated().map { slot, preset in
                let current = preset.applications?.first { $0.bundleID == app.bundleID }?.action
                let buttons = [PresetApp.Action.open, .quit].enumerated().map { offset, action in
                    let button = NSButton(checkboxWithTitle: action == .open ? L("打开", "Open") : L("退出", "Quit"),
                                          target: self, action: #selector(changeAction(_:)))
                    button.tag = index * 4 + slot * 2 + offset
                    button.state = current == action ? .on : .off
                    return button
                }
                let group = NSStackView(views: buttons)
                group.orientation = .horizontal
                group.distribution = .fillEqually
                group.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
                group.widthAnchor.constraint(equalToConstant: 134).isActive = true
                group.heightAnchor.constraint(equalToConstant: rowHeight).isActive = true
                return group
            }
            let remove = symbol("minus.circle", L("从两个预设中移除「\(app.name)」", "Remove “\(app.name)” from both presets"), #selector(removeApplication(_:)))
            remove.tag = index
            row([icon, label, NSView()] + columns + [remove], in: rows)
        }
    }

    @objc private func addApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = L("添加", "Add")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let id = PresetApp.selectableID(for: url),
              !sharedApps.contains(where: { $0.bundleID == id }) else {
            let alert = NSAlert()
            alert.messageText = L("此应用已添加或不支持预设操作", "This app is already listed or does not support preset actions.")
            alert.runModal()
            return
        }
        let app = PresetApp(bundleID: id, path: url.path, action: .unchanged)
        draft.presetA.applications = (draft.presetA.applications ?? []) + [app]
        draft.presetB.applications = (draft.presetB.applications ?? []) + [app]
        rebuildRows()
    }

    @objc private func changeAction(_ sender: NSButton) {
        let app = sharedApps[sender.tag / 4]
        let isB = sender.tag % 4 >= 2
        var apps = (isB ? draft.presetB : draft.presetA).applications ?? []
        if !apps.contains(where: { $0.bundleID == app.bundleID }) { apps.append(app) }
        guard let index = apps.firstIndex(where: { $0.bundleID == app.bundleID }) else { return }
        apps[index].action = sender.state == .off ? .unchanged : (sender.tag % 2 == 0 ? .open : .quit)
        if isB { draft.presetB.applications = apps } else { draft.presetA.applications = apps }
        for case let other as NSButton in sender.superview?.subviews ?? [] where other !== sender {
            other.state = .off
        }
    }

    @objc private func removeApplication(_ sender: NSButton) {
        let id = sharedApps[sender.tag].bundleID
        draft.presetA.applications?.removeAll { $0.bundleID == id }
        draft.presetB.applications?.removeAll { $0.bundleID == id }
        rebuildRows()
    }

    private var selectedPreset: DisplayPreset {
        segmented.selectedSegment == 1 ? draft.presetB : draft.presetA
    }

    private func updateSelectedPresetEntry(_ entry: DisplayPresetEntry) {
        if segmented.selectedSegment == 1 {
            guard let index = draft.presetB.displays.firstIndex(where: { $0.identity == entry.identity }) else { return }
            draft.presetB.displays[index] = entry
        } else {
            guard let index = draft.presetA.displays.firstIndex(where: { $0.identity == entry.identity }) else { return }
            draft.presetA.displays[index] = entry
        }
    }

    @objc private func segmentChanged() { rebuildRows() }

    func controlTextDidChange(_ notification: Notification) {
        if segmented.selectedSegment == 1 {
            draft.presetB.name = nameField.stringValue
        } else {
            draft.presetA.name = nameField.stringValue
        }
        updateSegmentLabels()
    }

    private func updateSegmentLabels() {
        let nameA = draft.presetA.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameB = draft.presetB.name.trimmingCharacters(in: .whitespacesAndNewlines)
        columnNames[0].stringValue = nameA.isEmpty ? L("预设 A", "Preset A") : nameA
        columnNames[1].stringValue = nameB.isEmpty ? L("预设 B", "Preset B") : nameB
        for index in columnNames.indices {
            segmented.setLabel(columnNames[index].stringValue, forSegment: index)
            shortcutLabels[index].stringValue = columnNames[index].stringValue
            shortcutButtons[index].setAccessibilityLabel(L("\(columnNames[index].stringValue) 快捷键", "\(columnNames[index].stringValue) Shortcut"))
        }
    }

    @objc private func savePressed() {
        guard canSave() else { return }
        stopRecording()
        window?.makeFirstResponder(nil)
        draft.presetA.name = draft.presetA.name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.presetB.name = draft.presetB.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.presetA.name.isEmpty { draft.presetA.name = L("预设 A", "Preset A") }
        if draft.presetB.name.isEmpty { draft.presetB.name = L("预设 B", "Preset B") }
        let presetsChanged = draft != originalDraft
        if presetsChanged && (!draft.presetA.displays.contains(where: \.enabled) || !draft.presetB.displays.contains(where: \.enabled)) {
            tabs.selectTabViewItem(presetsTab)
            showWarning(L("每个预设至少开启一台显示器", "Enable at least one display in each preset."))
            return
        }
        guard let delay = Int(delayField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              (0...60).contains(delay) else {
            tabs.selectTabViewItem(generalTab)
            showWarning(L("延时须为 0–60 秒的整数", "Enter a whole number from 0 to 60."))
            return
        }
        let general = GeneralSettings(delay: delay, verify: verifyButton.state == .on,
                                      hotKeys: hotKeysButton.state == .on, launchAtLogin: loginButton.state == .on,
                                      shortcuts: draftShortcuts)
        if general.hotKeys && general.shortcuts.a.matches(general.shortcuts.b) {
            tabs.selectTabViewItem(generalTab)
            showShortcutStatus(L("两个预设须使用不同的快捷键", "Use a different shortcut for each preset."))
            return
        }
        if general != originalGeneral || tabs.selectedTabViewItem === generalTab {
            if let error = saveGeneral(general) {
                tabs.selectTabViewItem(generalTab)
                showWarning(error)
                return
            }
        }
        if presetsChanged { store.save(draft) }
        window?.close()
        onSave?(presetsChanged)
    }

    private func showWarning(_ message: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.addButton(withTitle: L("好", "OK"))
        alert.beginSheetModal(for: window)
    }

    @objc private func cancelPressed() { window?.close() }
}

private final class PresetHotKeys {
    let shortcuts: PresetShortcuts
    private static let signature: OSType = 0x44504C54 // DPLT
    private var handler: EventHandlerRef?
    private var registrations: [EventHotKeyRef] = []
    private var pressed: Set<UInt32> = []
    private let apply: (String) -> Void

    init?(shortcuts: PresetShortcuts, apply: @escaping (String) -> Void) {
        self.shortcuts = shortcuts
        self.apply = apply
        let target = GetApplicationEventTarget()
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let hotKeys = Unmanaged<PresetHotKeys>.fromOpaque(context).takeUnretainedValue()
            return hotKeys.handle(event)
        }, events.count, events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return nil }

        for (id, shortcut) in [(1, shortcuts.a), (2, shortcuts.b)] {
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: UInt32(id))
            var registration: EventHotKeyRef?
            let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, hotKeyID, target,
                                             UInt32(kEventHotKeyExclusive), &registration)
            guard status == noErr, let registration else { return nil }
            registrations.append(registration)
        }
    }

    deinit {
        for registration in registrations { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                       EventParamType(typeEventHotKeyID), nil,
                                       MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard status == noErr, id.signature == Self.signature, id.id == 1 || id.id == 2 else {
            return OSStatus(eventNotHandledErr)
        }
        if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
            pressed.remove(id.id)
        } else if pressed.insert(id.id).inserted {
            let slot = id.id == 1 ? "A" : "B"
            DispatchQueue.main.async { [weak self] in self?.apply(slot) }
        }
        return noErr
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let displayController = DisplayController()
    private let presetStore = PresetStore()
    private let betterDisplay = BetterDisplayBridge()
    private lazy var nativeRotation = NativeDisplayRotation(resolve: { [unowned self] identity in
        self.displayController.resolveDisplay(identity: identity)
    })
    private var statusItem: NSStatusItem!
    private var settingsWindow: SettingsWindowController!
    private var applyingPreset = false
    private let startDelay = PresetStartDelay()
    private var presetHotKeys: PresetHotKeys?
    private let hotKeysPreference = "enablePresetHotKeys"
    private let shortcutsPreference = "presetHotKeys"
    private lazy var savedShortcuts = UserDefaults.standard.data(forKey: shortcutsPreference)
        .flatMap { try? JSONDecoder().decode(PresetShortcuts.self, from: $0) } ?? .defaults
    private var hotKeysEnabled: Bool { UserDefaults.standard.bool(forKey: hotKeysPreference) }
    private var pendingPresetName: String?
    private weak var cancelCountdownItem: NSMenuItem?
    private var lastPreset: (slot: String, verified: Bool)?
    private var presetBusy: Bool { applyingPreset || startDelay.isPending }
    private var verifyVisualSettings: Bool {
        get { UserDefaults.standard.bool(forKey: "verifyPresetVisualSettings") }
        set { UserDefaults.standard.set(newValue, forKey: "verifyPresetVisualSettings") }
    }
    private var displayChangeObserver: NSObjectProtocol?
    private var refreshWork: DispatchWorkItem?
    private lazy var presetApplication = PresetApplication(dependencies: .init(
        displays: { [unowned self] includeModes in self.displayController.displays(includeModes: includeModes) },
        setEnabled: { [unowned self] enabled, identity in self.displayController.setEnabled(enabled, identity: identity) },
        setModes: { [unowned self] requests in self.displayController.setModes(requests) },
        setVisual: { [unowned self] target, fields, id, completion in
            self.betterDisplay.setVisualSettings(target, fields: fields, displayID: id, completion: completion)
        },
        readVisual: { [unowned self] id, completion in
            self.betterDisplay.readVisualSettings(displayID: id, completion: completion)
        },
        schedule: { delay, action in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action) },
        setRotation: { [unowned self] rotation, identity, completion in
            self.nativeRotation.setRotation(rotation: rotation, identity: identity, completion: completion)
        }
    ))

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["presetA": 0.35, "presetB": 0.80,
                                                  "verifyPresetVisualSettings": true, hotKeysPreference: true])
        settingsWindow = SettingsWindowController(store: presetStore,
                                                  startsOnGeneral: UserDefaults.standard.bool(forKey: "settingsGeneralPane")) { [weak self] in
            self?.displayController.displays() ?? []
        }
        settingsWindow.onPaneChanged = { UserDefaults.standard.set($0, forKey: "settingsGeneralPane") }
        settingsWindow.loadGeneral = { [unowned self] in
            let login = SMAppService.mainApp.status
            return .init(delay: self.startDelay.seconds, verify: self.verifyVisualSettings,
                         hotKeys: self.hotKeysEnabled, launchAtLogin: login == .enabled || login == .requiresApproval,
                         shortcuts: self.savedShortcuts)
        }
        settingsWindow.saveGeneral = { [weak self] settings in self?.saveGeneralSettings(settings) }
        settingsWindow.loginRequiresApproval = { SMAppService.mainApp.status == .requiresApproval }
        settingsWindow.shortcutsUnavailable = { [unowned self] in self.hotKeysEnabled && self.presetHotKeys == nil }
        settingsWindow.onShortcutRecording = { [weak self] recording in
            guard let self else { return }
            self.configureHotKeys(recording || !self.hotKeysEnabled ? nil : self.savedShortcuts)
        }
        settingsWindow.openBetterDisplay = { [weak self] in self?.openBetterDisplay() }
        settingsWindow.onSave = { [weak self] presetsChanged in
            if presetsChanged { self?.lastPreset = nil }
            self?.rebuildMenu()
        }
        settingsWindow.canSave = { [weak self] in self?.presetBusy == false }
        startDelay.onChange = { [weak self] in self?.updateCountdownIndicator() }
        displayChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.refreshWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.rebuildMenu() }
            self.refreshWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "display.2", accessibilityDescription: "Display Pilot")
        configureHotKeys(hotKeysEnabled ? savedShortcuts : nil)
        rebuildMenu()
    }

    private func configureHotKeys(_ shortcuts: PresetShortcuts?) {
        guard presetHotKeys?.shortcuts != shortcuts else { return }
        presetHotKeys = nil
        if let shortcuts {
            presetHotKeys = PresetHotKeys(shortcuts: shortcuts) { [weak self] slot in
                guard NSApp.modalWindow == nil, self?.settingsWindow.window?.attachedSheet == nil else { return }
                self?.applyPreset(slot: slot)
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu(menu) }

    private func rebuildMenu(_ existingMenu: NSMenu? = nil) {
        let menu = existingMenu ?? statusItem.menu ?? NSMenu()
        menu.removeAllItems()
        menu.autoenablesItems = false
        menu.delegate = self
        let displays = displayController.displays(includeModes: false)
        let presets = presetStore.load(displays: displays)
        if let lastPreset {
            let preset = lastPreset.slot == "B" ? presets.presetB : presets.presetA
            if !PresetApplication.configurationErrors(for: preset, displays: displays).isEmpty ||
                (preset.applications ?? []).contains(where: { !$0.satisfied }) {
                self.lastPreset = nil
            }
        }
        let a = actionItem(presets.presetA.name, #selector(applyPresetA))
        let b = actionItem(presets.presetB.name, #selector(applyPresetB))
        if let shortcuts = presetHotKeys?.shortcuts {
            for (item, shortcut) in [(a, shortcuts.a), (b, shortcuts.b)] {
                item.keyEquivalent = shortcut.key
                item.keyEquivalentModifierMask = shortcut.menuModifiers
            }
        }
        if let lastPreset {
            let item = lastPreset.slot == "A" ? a : b
            item.state = lastPreset.verified ? .on : .mixed
            item.toolTip = lastPreset.verified ? L("上次切换已核验", "Last switch verified") : L("上次切换已发送", "Last switch sent")
        }
        a.isEnabled = !presetBusy
        b.isEnabled = !presetBusy
        menu.addItem(a)
        menu.addItem(b)
        if startDelay.isPending {
            let cancel = actionItem("", #selector(cancelCountdown))
            menu.addItem(cancel)
            cancelCountdownItem = cancel
            updateCountdownIndicator()
        } else if applyingPreset {
            let progress = NSMenuItem(title: L("正在切换…", "Switching…"), action: nil, keyEquivalent: "")
            progress.isEnabled = false
            menu.addItem(progress)
        }
        menu.addItem(.separator())
        let displaysItem = NSMenuItem(title: L("显示器", "Displays"), action: nil, keyEquivalent: "")
        displaysItem.submenu = displayMenu(displays)
        menu.addItem(displaysItem)
        menu.addItem(.separator())
        menu.addItem(actionItem(L("设置…", "Settings…"), #selector(openSettings), key: ","))
        menu.addItem(actionItem(L("退出 Display Pilot", "Quit Display Pilot"), #selector(quit), key: "q"))
        if statusItem.menu !== menu { statusItem.menu = menu }
    }

    private func displayMenu(_ displays: [DisplayInfo]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if displays.isEmpty {
            let empty = NSMenuItem(title: L("无显示器", "No displays"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        for display in displays {
            let suffix = !display.active && !display.canControl ? L(" · 离线", " · Offline") : ""
            let item = actionItem(display.name + suffix, #selector(toggleDisplay(_:)))
            item.representedObject = display.identity
            item.state = display.active ? .on : .off
            item.isEnabled = !presetBusy && display.canControl
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(actionItem(L("刷新", "Refresh"), #selector(refresh), key: "r"))
        return menu
    }

    private func actionItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func toggleDisplay(_ sender: NSMenuItem) {
        guard !presetBusy,
              let identity = sender.representedObject as? String,
              let display = displayController.displays(includeModes: false).first(where: { $0.identity == identity }) else { return }
        switch displayController.setEnabled(!display.active, identity: identity) {
        case .success:
            lastPreset = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.rebuildMenu() }
        case .failure(let error): showError(error.message)
        }
    }

    @objc private func applyPresetA() { applyPreset(slot: "A") }
    @objc private func applyPresetB() { applyPreset(slot: "B") }

    private func applyPreset(slot: String) {
        guard !presetBusy else { return }
        let displays = displayController.displays(includeModes: false)
        let collection = presetStore.load(displays: displays)
        let preset = slot == "B" ? collection.presetB : collection.presetA
        guard preset.displays.contains(where: \.enabled) else {
            showError(L("\(preset.name) 没有设置要开启的显示器，请先编辑预设。", "Edit “\(preset.name)” to enable at least one display."))
            return
        }
        settingsWindow.setSavingEnabled(false)
        pendingPresetName = preset.name
        startDelay.start { [weak self] in self?.performPreset(preset, slot: slot) }
        if startDelay.isPending { rebuildMenu() }
    }

    private func updateCountdownIndicator() {
        let seconds = startDelay.remainingSeconds
        let button = statusItem.button
        statusItem.length = seconds > 0 ? NSStatusItem.variableLength : NSStatusItem.squareLength
        button?.imagePosition = seconds > 0 ? .imageLeading : .imageOnly
        button?.title = seconds > 0 ? "\(seconds)s" : ""
        if seconds > 0, let name = pendingPresetName {
            button?.toolTip = L("\(seconds) 秒后应用「\(name)」", "Applying “\(name)” in \(seconds)s")
            cancelCountdownItem?.title = L("取消切换（\(seconds) 秒）", "Cancel Switch (\(seconds)s)")
        } else {
            button?.toolTip = nil
        }
    }

    @objc private func cancelCountdown() {
        guard startDelay.isPending else { return }
        startDelay.cancel()
        pendingPresetName = nil
        settingsWindow.setSavingEnabled(true)
        rebuildMenu()
    }

    private func performPreset(_ preset: DisplayPreset, slot: String) {
        pendingPresetName = nil
        applyingPreset = true
        lastPreset = nil
        let verify = verifyVisualSettings
        rebuildMenu()
        presetApplication.apply(preset, verifyVisualSettings: verify) { [weak self] errors in
            guard let self else { return }
            var errors = errors
            let saved = self.presetStore.load(displays: self.displayController.displays(includeModes: false))
            if !PresetApplication.settingsUnchanged(executed: preset, saved: slot == "B" ? saved.presetB : saved.presetA) {
                errors.append(L("预设在应用过程中已变化，请重新应用。", "The preset changed while it was being applied. Apply it again."))
            }
            Task { @MainActor in
                if errors.isEmpty {
                    for app in preset.applications ?? [] {
                        if let error = await app.perform() { errors.append(error) }
                    }
                }
                self.applyingPreset = false
                self.settingsWindow.setSavingEnabled(true)
                if errors.isEmpty { self.lastPreset = (slot, verify) }
                self.rebuildMenu()
                if !errors.isEmpty { self.showError(errors.joined(separator: "\n")) }
            }
        }
    }

    private func saveGeneralSettings(_ settings: SettingsWindowController.GeneralSettings) -> String? {
        let previouslyRegistered = presetHotKeys?.shortcuts
        if settings.hotKeys {
            configureHotKeys(settings.shortcuts)
            if presetHotKeys == nil && (!hotKeysEnabled || settings.shortcuts != savedShortcuts) {
                configureHotKeys(previouslyRegistered)
                return L("快捷键无法注册，请换一组试试。", "Could not register the shortcuts. Try a different combination.")
            }
        }

        let login = SMAppService.mainApp
        let registered = login.status == .enabled || login.status == .requiresApproval
        if settings.launchAtLogin != registered {
            do {
                if settings.launchAtLogin {
                    try login.register()
                    if login.status == .requiresApproval {
                        DispatchQueue.main.async { SMAppService.openSystemSettingsLoginItems() }
                    }
                } else {
                    try login.unregister()
                }
            } catch {
                configureHotKeys(previouslyRegistered)
                return L("无法更改登录时启动：\(error.localizedDescription)",
                         "Could not change launch at login: \(error.localizedDescription)")
            }
        }

        if !settings.hotKeys { configureHotKeys(nil) }
        if let data = try? JSONEncoder().encode(settings.shortcuts) {
            UserDefaults.standard.set(data, forKey: shortcutsPreference)
        }
        savedShortcuts = settings.shortcuts
        UserDefaults.standard.set(settings.hotKeys, forKey: hotKeysPreference)
        startDelay.seconds = settings.delay
        verifyVisualSettings = settings.verify
        return nil
    }

    @objc private func openSettings() { settingsWindow.present() }
    @objc private func refresh() { rebuildMenu() }
    private func openBetterDisplay() {
        betterDisplay.openApp { [weak self] result in
            if case .failure(let error) = result { self?.showError(error.message) }
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("操作没有完成", "Action Incomplete")
        alert.informativeText = message
        alert.addButton(withTitle: L("好", "OK"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

#if !TESTING
@main
private enum DisplayPilotApplication {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
#endif
