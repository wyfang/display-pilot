import AppKit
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

        boxType = .custom
        borderColor = .separatorColor
        borderWidth = 1
        cornerRadius = 9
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

        let status = NSTextField(labelWithString: display.active ? L("当前已开启", "Currently on") : L("当前已关闭", "Currently off"))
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
            [fieldLabel(L("对比度调整", "Contrast")), contrastSlider, contrastValue],
            [fieldLabel(L("显示模式", "Display mode")), geometryButton, NSView()],
            [fieldLabel(L("旋转", "Rotation")), rotationPopup, NSView()],
            [fieldLabel(L("分辨率", "Resolution")), modePopup, NSView()]
        ])
        grid.column(at: 0).width = 88
        grid.column(at: 1).xPlacement = .fill
        grid.column(at: 2).width = 54
        grid.rowSpacing = 10
        grid.columnSpacing = 10

        let hint = NSTextField(wrappingLabelWithString: L("对比度 0% 为默认；负值更柔和，正值更强烈。", "Contrast defaults to 0%. Lower values soften contrast and higher values increase it."))
        hint.textColor = .tertiaryLabelColor
        hint.font = .systemFont(ofSize: 11)
        rotationHint.font = .systemFont(ofSize: 11)

        let stack = NSStackView(views: [header, grid, rotationHint, hint])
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
            rotationHint.widthAnchor.constraint(equalTo: stack.widthAnchor),
            hint.widthAnchor.constraint(equalTo: stack.widthAnchor)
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
        if !entry.controlsGeometry {
            rotationHint.stringValue = L("仅调整连接、亮度和对比度；已保存的分辨率与旋转设置仍会保留。", "Only connection, brightness and contrast will change. Saved resolution and rotation are retained.")
            rotationHint.textColor = .tertiaryLabelColor
        } else if entry.rotation == nil, let saved = entry.mode, let current = display.currentMode,
           !saved.hasSameOrientation(as: current) {
            rotationHint.stringValue = L("已保存分辨率与当前屏幕方向不同，请选择旋转角度；竖屏需明确选择 90° 或 270°。", "The saved resolution has a different orientation. Choose 90° or 270° for portrait.")
            rotationHint.textColor = .systemOrange
        } else if let target = entry.requestedRotation, let current = display.rotation, target != current {
            rotationHint.stringValue = L("当前旋转 \(current)°，应用预设时将切换为 \(target)°。", "Applying this preset will rotate the display from \(current)° to \(target)°.")
            rotationHint.textColor = .systemOrange
        } else {
            rotationHint.stringValue = L("“跟随当前”保留系统方向；指定角度时由 macOS 旋转显示器。", "“Keep current” preserves the orientation. Choose an angle to rotate the display.")
            rotationHint.textColor = .tertiaryLabelColor
        }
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

final class PresetWindowController: NSWindowController, NSTextFieldDelegate {
    private let store: PresetStore
    private let displayProvider: () -> [DisplayInfo]
    private let segmented = NSSegmentedControl(labels: [L("预设 A", "Preset A"), L("预设 B", "Preset B")], trackingMode: .selectOne, target: nil, action: nil)
    private let nameField = NSTextField(string: "")
    private let listStack = NSStackView()
    private var displays: [DisplayInfo] = []
    private var draft = PresetCollection(
        presetA: DisplayPreset(name: L("预设 A", "Preset A"), displays: []),
        presetB: DisplayPreset(name: L("预设 B", "Preset B"), displays: [])
    )
    var onSave: (() -> Void)?
    var canSave: () -> Bool = { true }
    private let saveButton = NSButton(title: L("保存", "Save"), target: nil, action: nil)

    func setSavingEnabled(_ enabled: Bool) { saveButton.isEnabled = enabled }

    init(store: PresetStore, displayProvider: @escaping () -> [DisplayInfo]) {
        self.store = store
        self.displayProvider = displayProvider
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 796),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L("编辑显示器预设", "Edit Display Presets")
        window.minSize = NSSize(width: 620, height: 440)
        if let available = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            var frame = window.frame
            frame.size.height = min(828, available.height)
            window.setFrame(frame, display: false)
        }
        window.center()
        super.init(window: window)
        buildUI()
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
        if segmented.selectedSegment < 0 { segmented.selectedSegment = 0 }
        updateSegmentLabels()
        rebuildRows()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        segmented.selectedSegment = 0
        segmented.target = self
        segmented.action = #selector(segmentChanged)

        let nameLabel = NSTextField(labelWithString: L("名称", "Name"))
        nameField.placeholderString = L("输入预设名称", "Enter a preset name")
        nameField.delegate = self
        let header = NSStackView(views: [segmented, nameLabel, nameField])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 10

        let description = NSTextField(wrappingLabelWithString: L("在菜单栏用 ⌘1 / ⌘2 切换预设。显示器设置成功后执行应用操作。", "Use ⌘1 / ⌘2 in the menu bar. App actions run after display settings succeed."))
        description.textColor = .secondaryLabelColor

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
        let buttons = NSStackView(views: [cancel, save])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        for view in [header, description, scroll, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            segmented.widthAnchor.constraint(equalToConstant: 250),
            nameField.widthAnchor.constraint(greaterThanOrEqualToConstant: 180),

            description.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            description.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            description.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 14),

            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: description.bottomAnchor, constant: 14),
            scroll.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -14),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18)
        ])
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
            let empty = NSTextField(wrappingLabelWithString: L("未检测到显示器。连接显示器后重新打开此窗口。", "No displays detected. Connect a display and reopen this window."))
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
        let hint = NSTextField(labelWithString: apps.isEmpty ? L("添加应用后可分别设置两个预设", "Add apps below") : L("不勾选则保持现状", "Blank = no action"))
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 11)
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let add = symbol("plus.circle", L("添加应用", "Add App"), #selector(addApplication))
        for label in columnNames {
            label.removeFromSuperview()
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.font = .systemFont(ofSize: 12, weight: .medium)
            if label.constraints.isEmpty { label.widthAnchor.constraint(equalToConstant: 134).isActive = true }
        }
        row([title, hint, NSView()] + columnNames + [add], in: body)
        let divider = NSBox()
        divider.boxType = .separator
        body.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        let rowHeight: CGFloat = 36
        let capacity = 4
        let listHeight = CGFloat(capacity) * rowHeight
        guard !apps.isEmpty else {
            let placeholder = NSView()
            let choose = NSButton(title: L("添加应用…", "Add App…"), target: self, action: #selector(addApplication))
            choose.translatesAutoresizingMaskIntoConstraints = false
            placeholder.addSubview(choose)
            body.addArrangedSubview(placeholder)
            NSLayoutConstraint.activate([
                placeholder.heightAnchor.constraint(equalToConstant: listHeight),
                placeholder.widthAnchor.constraint(equalTo: body.widthAnchor),
                choose.centerXAnchor.constraint(equalTo: placeholder.centerXAnchor),
                choose.centerYAnchor.constraint(equalTo: placeholder.centerYAnchor)
            ])
            return
        }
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
        segmented.setLabel(nameA.isEmpty ? L("预设 A", "Preset A") : nameA, forSegment: 0)
        segmented.setLabel(nameB.isEmpty ? L("预设 B", "Preset B") : nameB, forSegment: 1)
    }

    @objc private func savePressed() {
        guard canSave() else { return }
        window?.makeFirstResponder(nil)
        draft.presetA.name = draft.presetA.name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.presetB.name = draft.presetB.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.presetA.name.isEmpty { draft.presetA.name = L("预设 A", "Preset A") }
        if draft.presetB.name.isEmpty { draft.presetB.name = L("预设 B", "Preset B") }
        guard draft.presetA.displays.contains(where: \.enabled),
              draft.presetB.displays.contains(where: \.enabled) else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("每个预设至少要开启一块显示器", "Each preset needs at least one active display")
            alert.informativeText = L("这样可以避免应用预设后出现黑屏。", "This keeps a screen available when you switch presets.")
            alert.addButton(withTitle: L("好", "OK"))
            alert.runModal()
            return
        }
        store.save(draft)
        window?.close()
        onSave?()
    }

    @objc private func cancelPressed() { window?.close() }
}

private final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let displayController = DisplayController()
    private let presetStore = PresetStore()
    private let betterDisplay = BetterDisplayBridge()
    private lazy var nativeRotation = NativeDisplayRotation(resolve: { [unowned self] identity in
        self.displayController.resolveDisplay(identity: identity)
    })
    private var statusItem: NSStatusItem!
    private var presetWindow: PresetWindowController!
    private var applyingPreset = false
    private let startDelay = PresetStartDelay()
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
        UserDefaults.standard.register(defaults: ["presetA": 0.35, "presetB": 0.80, "verifyPresetVisualSettings": true])
        presetWindow = PresetWindowController(store: presetStore) { [weak self] in
            self?.displayController.displays() ?? []
        }
        presetWindow.onSave = { [weak self] in
            self?.lastPreset = nil
            self?.rebuildMenu()
        }
        presetWindow.canSave = { [weak self] in self?.presetBusy == false }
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
        rebuildMenu()
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu(menu) }

    private func rebuildMenu(_ existingMenu: NSMenu? = nil) {
        let menu = existingMenu ?? statusItem.menu ?? NSMenu()
        menu.removeAllItems()
        menu.autoenablesItems = false
        menu.delegate = self
        let title = NSMenuItem(title: L("显示器连接", "Display Connections"), action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)

        let displays = displayController.displays(includeModes: false)
        if displays.isEmpty {
            let empty = NSMenuItem(title: L("未检测到显示器", "No Displays Detected"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for display in displays {
                let state = display.active ? L("已连接", "Connected") : (display.canControl ? L("已断开", "Disconnected") : L("离线 · 请重新连接", "Offline · Reconnect"))
                let item = NSMenuItem(title: "\(display.name) · \(state)", action: #selector(toggleDisplay(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = display.identity
                item.state = display.active ? .on : .off
                item.isEnabled = !presetBusy && display.canControl
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let presets = presetStore.load(displays: displays)
        if let lastPreset {
            let preset = lastPreset.slot == "B" ? presets.presetB : presets.presetA
            if !PresetApplication.configurationErrors(for: preset, displays: displays).isEmpty ||
                (preset.applications ?? []).contains(where: { !$0.satisfied }) {
                self.lastPreset = nil
            }
        }
        let a = actionItem(presets.presetA.name, #selector(applyPresetA), key: "1")
        let b = actionItem(presets.presetB.name, #selector(applyPresetB), key: "2")
        if let lastPreset {
            let item = lastPreset.slot == "A" ? a : b
            if lastPreset.verified {
                item.state = .on
                item.title += L("（上次已核验）", " (last verified)")
            } else {
                item.title += L("（已发送）", " (sent)")
            }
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
            let progress = NSMenuItem(title: L("正在应用预设…", "Applying preset…"), action: nil, keyEquivalent: "")
            progress.isEnabled = false
            menu.addItem(progress)
        }
        let edit = actionItem(L("编辑预设…", "Edit Presets…"), #selector(openPresetSettings))
        edit.isEnabled = !presetBusy
        menu.addItem(edit)
        let options = actionItem(L("预设切换设置…", "Preset Switching…"), #selector(openSwitchOptions))
        options.isEnabled = !presetBusy
        menu.addItem(options)

        menu.addItem(.separator())
        menu.addItem(actionItem(L("刷新显示器", "Refresh Displays"), #selector(refresh), key: "r"))
        menu.addItem(actionItem(L("打开 BetterDisplay", "Open BetterDisplay"), #selector(openBetterDisplay)))
        menu.addItem(launchAtLoginMenuItem())
        menu.addItem(.separator())
        menu.addItem(actionItem(L("退出 Display Pilot", "Quit Display Pilot"), #selector(quit), key: "q"))
        if statusItem.menu !== menu { statusItem.menu = menu }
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
        presetWindow.setSavingEnabled(false)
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
            cancelCountdownItem?.title = L("取消切换「\(name)」（剩余 \(seconds) 秒）", "Cancel switch to “\(name)” (\(seconds)s left)")
        } else {
            button?.toolTip = nil
        }
    }

    @objc private func cancelCountdown() {
        guard startDelay.isPending else { return }
        startDelay.cancel()
        pendingPresetName = nil
        presetWindow.setSavingEnabled(true)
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
                self.presetWindow.setSavingEnabled(true)
                if errors.isEmpty { self.lastPreset = (slot, verify) }
                self.rebuildMenu()
                if !errors.isEmpty { self.showError(errors.joined(separator: "\n")) }
            }
        }
    }

    private func launchAtLoginMenuItem() -> NSMenuItem {
        let service = SMAppService.mainApp
        let title: String
        switch service.status {
        case .requiresApproval:
            title = L("开机自启动（需在系统设置中允许）", "Launch at Login (Allow in System Settings)")
        default:
            title = L("开机自启动", "Launch at Login")
        }
        let item = actionItem(title, #selector(toggleLaunchAtLogin))
        item.state = service.status == .enabled ? .on : (service.status == .requiresApproval ? .mixed : .off)
        return item
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            case .notRegistered, .notFound:
                try service.register()
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            @unknown default:
                try service.register()
            }
            rebuildMenu()
        } catch {
            showError(L("无法修改开机自启动设置：\(error.localizedDescription)", "Could not change the launch at login setting: \(error.localizedDescription)"))
        }
    }

    @objc private func openPresetSettings() {
        guard !presetBusy else { return }
        presetWindow.present()
    }
    @objc private func openSwitchOptions() {
        guard !presetBusy else { return }
        let delay = NSComboBox(frame: .zero)
        delay.addItems(withObjectValues: ["0", "1", "3", "5", "10", "30", "60"])
        delay.stringValue = String(startDelay.seconds)
        delay.setAccessibilityLabel(L("开始前等待的秒数", "Delay in seconds before switching"))
        delay.widthAnchor.constraint(equalToConstant: 72).isActive = true
        let row = NSStackView(views: [NSTextField(labelWithString: L("开始前等待", "Delay")), delay,
                                      NSTextField(labelWithString: L("秒", "seconds"))])
        row.orientation = .horizontal
        let verify = NSButton(checkboxWithTitle: L("智能核验亮度与对比度", "Verify brightness and contrast"), target: nil, action: nil)
        verify.state = verifyVisualSettings ? .on : .off
        let controls = NSStackView(views: [row, verify])
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = 10
        controls.frame = NSRect(x: 0, y: 0, width: 265, height: 62)
        let alert = NSAlert()
        alert.messageText = L("预设切换设置", "Preset Switching")
        alert.informativeText = L("延时可设为 0–60 秒，倒计时期间可取消。智能核验会等待读数稳定，仅对连续两次偏离目标的项目补发一次。关闭后，每块屏幕只发送一次设置。", "Set a delay of 0–60 seconds. You can cancel during the countdown. Verification waits for stable readings and retries once after two consecutive mismatches. With verification off, settings are sent once per display.")
        alert.accessoryView = controls
        alert.addButton(withTitle: L("保存", "Save"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.window.initialFirstResponder = delay
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            if let seconds = Int(delay.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
               (0...60).contains(seconds) {
                startDelay.seconds = seconds
                verifyVisualSettings = verify.state == .on
                return
            }
            alert.informativeText = L("请输入 0 到 60 之间的整数秒数。", "Enter a whole number of seconds from 0 to 60.")
        }
    }
    @objc private func refresh() { rebuildMenu() }
    @objc private func openBetterDisplay() {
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
