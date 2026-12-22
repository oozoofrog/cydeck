import AppKit
import Combine
import CydeckCore
@testable import CydeckMenu
import Swiftal

/// The preview process owns the host. All remotely interactive controls
/// belong to the same Swiftal surface as the panel and HUD.
@MainActor public final class CydeckStudioController: NSViewController {
    static let topClearance: CGFloat = 104
    static let bottomClearance: CGFloat = 28
    static let numericJumps: [(from: Int, to: Int)] = [(79, 80), (80, 85), (23, 89), (89, 23)]

    enum UpdateScenario: Int, CaseIterable, Sendable {
        case off
        case playDemo
        case checking
        case downloading
        case offline
        case verifyingDigest
        case verifyingSignature
        case verifyingBundle
        case verifyingGatekeeper
        case ready
        case installing
        case complete
    }

    let source = StudioPanelModel()
    private(set) var panel: PanelHost?
    private(set) var mode = StudioSamples.Mode.lowLoad
    private(set) var activeTarget: DeusExPreviewTarget = .panel
    private(set) var compact = false
    private(set) var selectedVariant = HistoryTransformerVariant(shellStyle: .hingedFlap)
    private(set) var speedScale: Double = 1.0
    private(set) var downloadPercent: Int = 45
    private(set) var numericJumpIndex: Int = 0
    private(set) var isScrubbingTransition = false

    private var running = false
    private var theme = Theme(options: .current)
    private var subscription: AnyCancellable?
    private var accessibility: AnyCancellable?
    private var tour: Task<Void, Never>?
    private var updateDemoTask: Task<Void, Never>?
    private var installTask: Task<Void, Never>?
    private var numericJumpTask: Task<Void, Never>?
    private var flight: CADisplayLink?
    private var flightStart: Double = 0
    private var flightDuration: Double = 2.00
    private var lastScrubExpansion: Float = 1.0
    private var scrubTargets: MorphTargets?
    private var updateAttemptID: UUID?
    private var updateSignalAt: Double?
    private var selectedScenario: UpdateScenario = .off
    private static let panelWidths: [CGFloat] = [320, S.panelWidth, 380]
    private var viewport = CGSize(width: S.panelWidth, height: S.panelHeight)
    /// The compact HUD's own drive pace, like DeckHost's. It moves once for each sample.
    private var hudPace = LoadPace()
    private var hudPacedAt: Date?
    private let korean = L10n.language == .ko

    // Row 1 controls
    private let targetMenu = NSPopUpButton()
    private let sizes = NSSegmentedControl(labels: CydeckStudioController.panelWidths.map { String(Int($0)) },
                                           trackingMode: .selectOne, target: nil, action: nil)
    private let play = NSButton()

    // Row 2 controls (transition & update/numeric tools)
    private let variantControl = NSSegmentedControl(labels: ["S2", "S1"], trackingMode: .selectOne, target: nil, action: nil)
    private let speedControl = NSSegmentedControl(labels: ["1×", "0.4×"], trackingMode: .selectOne, target: nil, action: nil)
    private let scrubSlider = NSSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let scrubLabel = NSTextField(labelWithString: "100%")
    private let updateMenu = NSPopUpButton()
    private let downloadSlider = NSSlider(value: 45, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let downloadLabel = NSTextField(labelWithString: "45%")
    private let offlineToggle = NSButton()
    private let numericDeltaButton = NSButton()

    private let row1 = NSStackView()
    private let row2Transition = NSStackView()
    private let row2Update = NSStackView()
    private let caption = NSTextField(labelWithString: "")

    public init() { super.init(nibName: nil, bundle: nil) }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func text(_ ko: String, _ en: String) -> String { korean ? ko : en }
    private var hint: String {
        text("시연 중 변경한 설정은 앱에 저장되지 않습니다.", "Changes apply only to this preview.")
    }

    static func flightExpansion(raw: Double, isHistory: Bool, collapsing: Bool) -> Float {
        let clamped = min(1, max(0, raw))
        let eased = isHistory ? clamped : (1 - pow(1 - clamped, 3))
        return Float(collapsing ? (1 - eased) : eased)
    }

    private func scenarioTitle(_ scenario: UpdateScenario) -> String {
        switch scenario {
        case .off: text("업데이트 끔", "Update off")
        case .playDemo: text("▶ 업데이트 시연", "▶ Play update")
        case .checking: text("확인중", "Checking")
        case .downloading: text("다운로드", "Downloading")
        case .offline: text("오프라인 제동", "Offline brake")
        case .verifyingDigest: text("검증 1 · SHA-256", "Verify 1 · SHA-256")
        case .verifyingSignature: text("검증 2 · DMG", "Verify 2 · DMG")
        case .verifyingBundle: text("검증 3 · Cydeck.app", "Verify 3 · Cydeck.app")
        case .verifyingGatekeeper: text("검증 4 · Gatekeeper", "Verify 4 · Gatekeeper")
        case .ready: text("설치 대기", "Ready to install")
        case .installing: text("설치 실장", "Installing")
        case .complete: text("완료 복귀", "Complete")
        }
    }

    public override func loadView() {
        _ = PanelFonts.shared
        let root = StudioSurface()
        root.setAccessibilityIdentifier("cydeck.studio")
        view = root
        root.windowChanged = { [weak self] in self?.observeWindow() }

        // Row 1
        targetMenu.removeAllItems()
        for target in DeusExPreviewTarget.allCases {
            targetMenu.addItem(withTitle: target.shortLabel)
        }
        targetMenu.target = self
        targetMenu.action = #selector(targetMenuChanged)
        targetMenu.setAccessibilityLabel(text("프리뷰 대상", "Preview target"))
        targetMenu.setAccessibilityIdentifier("studio.target")

        sizes.selectedSegment = 1
        sizes.target = self
        sizes.action = #selector(sizeChanged)
        sizes.setAccessibilityLabel(text("패널 너비", "Panel width"))
        sizes.setAccessibilityIdentifier("studio.width")

        play.target = self
        play.action = #selector(toggleTour)
        play.bezelStyle = .rounded
        play.setAccessibilityIdentifier("studio.tour")

        // Row 2: transition controls
        variantControl.setLabel(text("S2 경첩", "S2 Hinge"), forSegment: 0)
        variantControl.setLabel(text("S1 셔터", "S1 Shutter"), forSegment: 1)
        variantControl.selectedSegment = selectedVariant.shellStyle == .hingedFlap ? 0 : 1
        variantControl.target = self
        variantControl.action = #selector(variantChanged)
        variantControl.setAccessibilityLabel(text("전환 방식", "Transition style"))
        variantControl.setAccessibilityIdentifier("studio.variant")

        speedControl.selectedSegment = 0
        speedControl.target = self
        speedControl.action = #selector(speedChanged)
        speedControl.setAccessibilityLabel(text("전환 속도", "Transition speed"))
        speedControl.setAccessibilityIdentifier("studio.speed")

        scrubSlider.isContinuous = true
        scrubSlider.target = self
        scrubSlider.action = #selector(scrubSliderChanged)
        scrubSlider.setAccessibilityLabel(text("전환 스크럽", "Transition scrub"))
        scrubSlider.setAccessibilityIdentifier("studio.scrub")
        scrubSlider.translatesAutoresizingMaskIntoConstraints = false
        scrubSlider.widthAnchor.constraint(equalToConstant: 80).isActive = true

        scrubLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        scrubLabel.textColor = .secondaryLabelColor
        scrubLabel.alignment = .right
        scrubLabel.translatesAutoresizingMaskIntoConstraints = false
        scrubLabel.widthAnchor.constraint(equalToConstant: 34).isActive = true

        // Row 2: update & numeric delta controls
        updateMenu.addItems(withTitles: UpdateScenario.allCases.map { scenarioTitle($0) })
        updateMenu.target = self
        updateMenu.action = #selector(updateMenuChanged)
        updateMenu.setAccessibilityLabel(text("업데이트 시나리오", "Update scenario"))
        updateMenu.setAccessibilityIdentifier("studio.update")

        downloadSlider.isContinuous = true
        downloadSlider.target = self
        downloadSlider.action = #selector(downloadSliderChanged)
        downloadSlider.setAccessibilityLabel(text("다운로드 진행률", "Download progress"))
        downloadSlider.setAccessibilityIdentifier("studio.update.percent")
        downloadSlider.translatesAutoresizingMaskIntoConstraints = false
        downloadSlider.widthAnchor.constraint(equalToConstant: 64).isActive = true

        downloadLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        downloadLabel.textColor = .secondaryLabelColor
        downloadLabel.alignment = .right
        downloadLabel.translatesAutoresizingMaskIntoConstraints = false
        downloadLabel.widthAnchor.constraint(equalToConstant: 30).isActive = true

        offlineToggle.title = text("오프라인", "Offline")
        offlineToggle.setButtonType(.pushOnPushOff)
        offlineToggle.bezelStyle = .rounded
        offlineToggle.target = self
        offlineToggle.action = #selector(offlineToggled)
        offlineToggle.setAccessibilityIdentifier("studio.update.offline")

        numericDeltaButton.title = text("숫자 Δ", "Num Δ")
        numericDeltaButton.bezelStyle = .rounded
        numericDeltaButton.target = self
        numericDeltaButton.action = #selector(triggerNumericJump)
        numericDeltaButton.setAccessibilityIdentifier("studio.numericDelta")

        let allControls: [NSControl] = [
            targetMenu, sizes, play,
            variantControl, speedControl, scrubSlider,
            updateMenu, downloadSlider, offlineToggle, numericDeltaButton
        ]
        for control in allControls {
            control.controlSize = .small
            control.font = .systemFont(ofSize: 11)
        }

        for (stack, items) in [
            (row1, [targetMenu, sizes, play] as [NSView]),
            (row2Transition, [variantControl, speedControl, scrubSlider, scrubLabel] as [NSView]),
            (row2Update, [updateMenu, downloadSlider, downloadLabel, offlineToggle, numericDeltaButton] as [NSView])
        ] {
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = 6
            for item in items { stack.addArrangedSubview(item) }
            view.addSubview(stack)
        }

        caption.alignment = .center
        caption.font = .systemFont(ofSize: 12)
        caption.textColor = .secondaryLabelColor
        caption.lineBreakMode = .byTruncatingTail
        caption.setAccessibilityIdentifier("studio.caption")
        view.addSubview(caption)
        caption.stringValue = hint
        updateBar()
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        observeWindow()
    }

    private func observeWindow() {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        guard let window = view.window else { suspend(); return }
        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        visibilityChanged()
    }

    @objc private func visibilityChanged() {
        if view.window?.occlusionState.contains(.visible) == true { resume() }
        else { suspend() }
    }

    private func updateBar() {
        if let idx = DeusExPreviewTarget.allCases.firstIndex(of: activeTarget) {
            targetMenu.selectItem(at: idx)
        }
        play.title = tour == nil ? text("전체 시연", "Play tour") : text("중지", "Stop")
        syncBar()
        variantControl.selectedSegment = selectedVariant.shellStyle == .hingedFlap ? 0 : 1
        speedControl.selectedSegment = speedScale < 0.9 ? 1 : 0
        if let idx = UpdateScenario.allCases.firstIndex(of: selectedScenario) {
            updateMenu.selectItem(at: idx)
        }
        downloadSlider.doubleValue = Double(downloadPercent)
        downloadLabel.stringValue = "\(downloadPercent)%"
        offlineToggle.state = panel?.softwareUpdate?.phase == .offline ? .on : .off
        view.needsLayout = true
    }

    public override func viewDidLayout() {
        super.viewDidLayout()
        let bounds = view.bounds
        caption.frame = CGRect(x: 4, y: 6, width: max(1, bounds.width - 8), height: 20)

        let row1Size = row1.fittingSize
        let row2TSize = row2Transition.fittingSize
        let row2USize = row2Update.fittingSize

        let row1Y = bounds.height - row1Size.height - 8
        row1.frame = CGRect(
            x: floor((bounds.width - row1Size.width) / 2),
            y: row1Y,
            width: row1Size.width,
            height: row1Size.height
        )

        let combinedGap: CGFloat = 12
        let combinedWidth = row2TSize.width + combinedGap + row2USize.width
        if bounds.width >= 720 && combinedWidth <= bounds.width - 8 {
            let row2Height = max(row2TSize.height, row2USize.height)
            let row2Y = row1Y - row2Height - 8
            let startX = floor((bounds.width - combinedWidth) / 2)
            row2Transition.frame = CGRect(
                x: startX,
                y: floor(row2Y + (row2Height - row2TSize.height) / 2),
                width: row2TSize.width,
                height: row2TSize.height
            )
            row2Update.frame = CGRect(
                x: startX + row2TSize.width + combinedGap,
                y: floor(row2Y + (row2Height - row2USize.height) / 2),
                width: row2USize.width,
                height: row2USize.height
            )
        } else {
            let row2AY = max(bounds.height - Self.topClearance + 36, row1Y - row2TSize.height - 6)
            row2Transition.frame = CGRect(
                x: floor((bounds.width - row2TSize.width) / 2),
                y: row2AY,
                width: row2TSize.width,
                height: row2TSize.height
            )
            let row2BY = max(bounds.height - Self.topClearance + 4, row2AY - row2USize.height - 4)
            row2Update.frame = CGRect(
                x: floor((bounds.width - row2USize.width) / 2),
                y: row2BY,
                width: row2USize.width,
                height: row2USize.height
            )
        }

        let availableHeight = bounds.height - Self.topClearance - Self.bottomClearance
        let selection = sizes.selectedSegment
        let width = Self.panelWidths.indices.contains(selection) ? Self.panelWidths[selection] : S.panelWidth
        let next = CGSize(width: min(width, max(320, bounds.width - 12)),
                          height: min(S.panelHeight, max(300, availableHeight - Self.barHeight)))
        if next != viewport {
            viewport = next
            scrubTargets = nil
            if flight != nil { finishFlight() }
            panel?.resize(to: viewport)
            if compact { showHUD() }
        }
        placeDeck()
    }

    private func placeDeck() {
        guard let panel else { return }
        var size = viewport
        if compact, flight == nil, let hud = panel.deck.hud {
            size = .init(width: max(EmbeddedBar.minimumWidth, CGFloat(hud.viewport.width)),
                         height: CGFloat(hud.viewport.height))
        }
        // The in-view menu sits under the deck, inside the same surface.
        let bar = panel.embeddedBar?.height ?? 0
        let safeBottom = Self.bottomClearance
        let safeHeight = max(1, view.bounds.height - Self.topClearance - safeBottom)
        panel.controller.view.frame = CGRect(
            x: floor((view.bounds.width - size.width) / 2),
            y: floor(safeBottom + (safeHeight - size.height - bar) / 2),
            width: size.width,
            height: size.height + bar
        )
    }

    func resume() {
        guard !running else { return }
        running = true
        accessibility = DisplayOptions.observeChanges { [weak self] in
            guard let self else { return }
            theme.options = .current
            if flight != nil { finishFlight() }
            panel?.settings(theme)
            if compact { showHUD() } else { syncSurfaceForUpdate() }
        }
        source.unavailable = { [weak self] in self?.blocked() }
        subscription = source.screenUpdates.sink { [weak self] _ in
            guard let self else { return }
            updateBar()
            // The scripted Low Power stage locks the panel the way the app's power observer does.
            if mode == .lowLoad { panel?.lowPower = source.lowLoadStage?.lowPower ?? false }
            if compact, flight == nil { showHUD() }
            // The panel draws the sample after this sink returns. Read its pace for the caption after that.
            DispatchQueue.main.async { [weak self] in self?.syncBar() }
        }
        mount()
    }

    private func mount() {
        let actions = PanelHost.EmbeddedActions(collapse: { [weak self] in self?.toggleFold() },
                                                unavailable: { [weak self] in self?.blocked() })
        let panel = PanelHost(id: "studio", model: source, theme: theme, embedded: actions, standalone: true,
                              traceClose: { _ in }, openURL: { _ in }, starRepository: { _ in },
                              confirm: { [weak self] _, _ in self?.blocked() },
                              terminate: { [weak self] _, _ in self?.blocked() })
        panel.managesWindowSize = false
        self.panel = panel
        panel.onOpenPanel = { [weak self] in self?.setCompact(false) }
        panel.onCompactUpdate = { [weak self] in self?.showHUD() }
        panel.onUpdate = { [weak self] notice in self?.simulateInstall(notice) }
        panel.onEmbeddedChoice = { [weak self] row, index in self?.chooseInView(row: row, index: index) }
        syncBar()
        addChild(panel.controller)
        view.addSubview(panel.controller.view, positioned: .below, relativeTo: row1)
        placeDeck()
        source.start(mode)
        if compact { showHUD() } else { expandPanel() }
        syncSurfaceForUpdate()
        updateBar()
    }

    private func unmount() {
        flight?.invalidate()
        flight = nil
        cancelUpdateTasks()
        numericJumpTask?.cancel()
        numericJumpTask = nil
        isScrubbingTransition = false
        scrubTargets = nil
        source.stop()
        panel?.retireSurface()
        panel?.controller.view.removeFromSuperview()
        panel?.controller.removeFromParent()
        panel = nil
    }

    func suspend() {
        guard running else { return }
        running = false
        stopTour()
        subscription = nil
        accessibility = nil
        unmount()
    }

    private func blocked() {
        stopTour()
        caption.stringValue = text("이 작업은 시연에서 실행하지 않습니다.", "This action is disabled in the preview.")
    }

    // MARK: - In-view menu

    /// The preview's own selection menu. It is drawn inside the Swiftal surface, so a shared live view carries it.
    static let barHeight = EmbeddedBar.height(rows: 3)

    private func sourceTitle(_ mode: StudioSamples.Mode) -> String {
        switch mode {
        case .live: text("현재 Mac", "This Mac")
        case .recorded: text("일반 예시", "Sample")
        case .pressure: text("고부하 예시", "High load")
        case .lowLoad: text("저부하 시연", "Low load")
        }
    }

    private func lowLoadTitle(_ hold: StudioLowLoad.Hold) -> String {
        switch hold {
        case .cycle: text("자동", "Cycle")
        case .busy: text("높음", "Busy")
        case .medium: text("중간", "Medium")
        case .idle: text("유휴", "Idle")
        case .fanStopped: text("팬 정지", "Fan off")
        case .lowPower: text("저전력", "Low pwr")
        }
    }

    /// Source, low-load state, and theme/fold are available in every shared screen.
    private func syncBar() {
        guard let panel else { return }
        panel.embeddedBar = EmbeddedBar(caption: barCaption(panel), rows: [
            .init(choices: StudioSamples.Mode.allCases.map(sourceTitle),
                  selected: StudioSamples.Mode.allCases.firstIndex(of: mode)),
            .init(choices: StudioLowLoad.Hold.allCases.map(lowLoadTitle),
                  selected: mode == .lowLoad ? source.lowLoadHold.rawValue : nil),
            .init(choices: [PanelAppearance.dem.title, PanelAppearance.cydeck.title, compact ? text("펼치기", "Expand") : text("접기", "Fold")],
                  selected: source.screen.panelAppearance == .dem ? 0 : 1)
        ])
    }

    private func chooseInView(row: Int, index: Int) {
        stopTour()
        if row == 0 {
            let all = StudioSamples.Mode.allCases
            if all.indices.contains(index) { switchSource(all[index]) }
        } else if row == 1, let hold = StudioLowLoad.Hold(rawValue: index) {
            holdLowLoad(hold)
        } else if row == 2 {
            switch index {
            case 0: setAppearance(.dem)
            case 1: setAppearance(.cydeck)
            case 2: setCompact(!compact)
            default: break
            }
        }
    }

    /// Changes the source and keeps the host mounted, so a shared live view survives the change.
    func switchSource(_ next: StudioSamples.Mode) {
        guard let panel, running else { use(next); return }
        guard mode != next else { updateBar(); return }
        mode = next
        panel.lowPower = false
        source.stop()
        source.start(next)
        updateBar()
    }

    /// Holds one low-load screen state, or returns to the cycle. Switches to the low-load demo when needed.
    func holdLowLoad(_ hold: StudioLowLoad.Hold) {
        source.holdLowLoad(hold)
        if mode != .lowLoad { switchSource(.lowLoad) }
        updateBar()
    }

    func use(_ mode: StudioSamples.Mode) {
        // A guided tour or numeric demo may change sources during a live link.
        // Reset the scenario on the same host so its Swiftal lease stays valid.
        if running, panel != nil {
            if compact { setCompact(false, animated: false) }
            if selectedScenario != .off { selectUpdateScenario(.off) }
            switchSource(mode)
            return
        }
        self.mode = mode
        hudPace = LoadPace()
        hudPacedAt = nil
        compact = false
        selectedScenario = .off
        updateAttemptID = nil
        updateSignalAt = nil
        resume()
    }

    func setAppearance(_ next: PanelAppearance) {
        let previous = source.screen.panelAppearance
        guard previous != next else { updateBar(); return }
        source.setPanelAppearance(next)
        panel?.updateAppearanceChanged(from: previous)
        scrubTargets = nil
        if compact { showHUD() } else { syncSurfaceForUpdate() }
        updateBar()
    }

    /// Routes the preview host directly to a registered Deus Ex Machina detail panel (or default `panel`).
    public func applyPreviewTarget(_ target: DeusExPreviewTarget) {
        stopTour()
        exitScrubIfNeeded()
        if selectedScenario != .off { selectUpdateScenario(.off) }
        activeTarget = target
        view.window?.title = target.targetName
        if !running { resume() }

        let desiredBattery = target.needsBatterySample
        let batteryChanged = source.includeBattery != desiredBattery
        source.setIncludeBattery(desiredBattery)

        if target == .panel {
            if batteryChanged, mode != .live {
                source.stop()
                source.start(mode)
            }
            if compact { setCompact(false, animated: false) }
            if let panel {
                if panel.isSettingsSheetOpen { panel.toggleSettings() }
                if panel.memoryPanel != .closed { panel.memoryAction(.close) }
                panel.selectStratum(.system, animated: false)
            }
            updateBar()
            return
        }

        let desiredMode: StudioSamples.Mode = target.usesPressureFixture ? .pressure : .recorded
        if mode != desiredMode || batteryChanged {
            mode = desiredMode
            panel?.lowPower = false
            source.stop()
            source.start(desiredMode)
        }
        setAppearance(.dem)
        setCompact(target.isCompactHUD, animated: false)

        if let panel, !target.isCompactHUD {
            if panel.isSettingsSheetOpen != target.opensSettings {
                panel.toggleSettings()
            }
            if !target.opensSettings {
                if target.opensMemoryPress {
                    panel.selectStratum(.system, animated: false)
                    panel.selectMetric(.memory)
                    if panel.memoryPanel == .closed { panel.memoryAction(.open) }
                } else {
                    if panel.memoryPanel != .closed { panel.memoryAction(.close) }
                    panel.selectStratum(target.stratum, animated: false)
                    if let metric = target.metric {
                        panel.selectMetric(metric)
                    }
                }
            }
            _ = panel.swiftalHostView?.engine.buildSceneSync()
        } else if let panel, target.isCompactHUD {
            _ = panel.swiftalHostView?.engine.buildSceneSync()
        }
        updateBar()
    }

    @objc private func targetMenuChanged() {
        let index = targetMenu.indexOfSelectedItem
        guard DeusExPreviewTarget.allCases.indices.contains(index) else { return }
        applyPreviewTarget(DeusExPreviewTarget.allCases[index])
    }

    @objc private func sizeChanged() {
        view.needsLayout = true
    }

    @objc private func variantChanged() {
        setTransformVariant(variantControl.selectedSegment == 0 ? .hingedFlap : .splitShutter)
    }

    func setTransformVariant(_ style: HistoryTransformerVariant.ShellOpenStyle) {
        selectedVariant = HistoryTransformerVariant(shellStyle: style)
        if let panel, flight != nil || isScrubbingTransition {
            var layer = panel.deck
            layer.transformVariant = selectedVariant
            panel.setDeck(layer)
        }
        updateBar()
    }

    @objc private func speedChanged() {
        setSpeedScale(speedControl.selectedSegment == 0 ? 1.0 : 0.4)
    }

    func setSpeedScale(_ scale: Double) {
        speedScale = scale
        updateBar()
    }

    @objc private func scrubSliderChanged() {
        stopTour()
        scrubTransition(to: Float(scrubSlider.doubleValue / 100.0))
    }

    private func exitScrubIfNeeded() {
        guard isScrubbingTransition else { return }
        isScrubbingTransition = false
        scrubTargets = nil
        if let panel, !compact {
            panel.setDeck(SwiftalDeckLayer())
            placeDeck()
        }
    }

    func scrubTransition(to expansion: Float, isCollapsing: Bool? = nil) {
        let clamped = min(1, max(0, expansion))
        stopTour()
        flight?.invalidate()
        flight = nil
        if !running { resume() }
        guard let panel else { return }
        if compact || !panel.isExposed {
            compact = false
            placeDeck()
            expandPanel()
        }
        let collapsing = isCollapsing ?? (clamped < lastScrubExpansion)
        lastScrubExpansion = clamped
        isScrubbingTransition = true
        let targets = scrubTargets ?? panel.extractMorphTargets()
        scrubTargets = targets
        let hud = overlay(panel)
        let size = hud.viewport
        let rect = Rect2D(
            x: (Float(viewport.width) - size.width) / 2,
            y: (Float(viewport.height) - size.height) / 2,
            width: size.width,
            height: size.height
        )
        panel.setDeck(SwiftalDeckLayer(
            expansion: clamped,
            hud: hud,
            hudRectInPanel: rect,
            corner: source.screen.overlayOptions.corner,
            targets: targets,
            isCollapsing: collapsing,
            transformVariant: selectedVariant
        ))
        scrubSlider.doubleValue = Double(clamped) * 100
        scrubLabel.stringValue = "\(Int((clamped * 100).rounded()))%"
        let styleLabel = selectedVariant.shellStyle == .hingedFlap ? "S2" : "S1"
        let dirLabel = collapsing ? text("접기", "collapse") : text("펼치기", "expand")
        caption.stringValue = text("전환 스크럽 \(styleLabel) · \(dirLabel) · \(Int((clamped * 100).rounded()))%",
                                   "Scrub \(styleLabel) · \(dirLabel) · \(Int((clamped * 100).rounded()))%")
        updateBar()
    }

    private func toggleFold() {
        stopTour()
        setCompact(!compact)
    }

    private func expandPanel() {
        guard let panel else { return }
        panel.open(on: nil, suppressCRTTransition: true)
        panel.resize(to: viewport)
        panel.prepareForHUDExpand()
        panel.attachExposedContent()
        panel.swiftalHostView?.layer?.cornerRadius = panel.softwareUpdate == nil ? CydeckDeckPanel.cornerRadius : 0
        view.window?.makeFirstResponder(panel.swiftalHostView?.metalView)
    }

    private func overlay(_ panel: PanelHost) -> SwiftalOverlayState {
        func presentation(_ options: DisplayOptions) -> OverlayPresentation {
            OverlayPresentation(screen: source.screen, agentActiveRecently: !source.screen.recentCalls.isEmpty,
                                options: options, metric: panel.selectedMetric, panelWidth: viewport.width)
        }
        // Low-Load Visual Language: the HUD follows the strain like DeckHost, one pace step for each sample.
        var options = theme.options
        options.lowPower = panel.lowPower
        options.load = options.reduceMotion || panel.lowPower ? .stasis : .active
        let sampled = source.screen.sample?.timestamp
        if hudPace.level == nil || sampled != hudPacedAt {
            hudPace.update(score: presentation(options).strain.score, at: ProcessInfo.processInfo.systemUptime)
            hudPacedAt = sampled
        }
        options.pace = hudPace.level ?? LoadPace.nominal
        let p = presentation(options)
        let count = p.historyBoard?.fanCount ?? (p.style == .xray ? MacAnatomyLayout(p.formFactor).fans.count : 0)
        let bank = panel.hudFanRotors(fanCount: count, readings: p.cutaway, allowMotion: options.loops,
                                      blades: SwiftalMacSchematic.bladeCount(onBoard: p.historyBoard != nil))
        return SwiftalOverlayState(presentation: p, theme: Theme(options: options), fanRotors: bank,
                                   sparkPhaseOverride: (theme.options.reduceMotion || panel.lowPower) ? p.sparkPhase : nil,
                                   update: panel.softwareUpdate)
    }

    /// Says what the load is doing and how fast the works turn for it.
    private func barCaption(_ panel: PanelHost) -> String {
        guard let sample = source.screen.sample else { return sourceTitle(mode) }
        let stage = mode == .lowLoad ? source.lowLoadStage : nil
        let phase: String
        switch stage?.phase {
        case .busy: phase = text("부하 높음", "Busy")
        case .medium: phase = text("부하 중간", "Medium load")
        case .fanStopped: phase = text("유휴 · 팬 정지", "Idle · fan stopped")
        case .falling: phase = text("부하 하락", "Load falling")
        case .idle: phase = text("유휴", "Idle")
        case .rising: phase = text("부하 상승", "Load rising")
        case .lowPower: phase = text("저전력 · 잠금 정지", "Low Power · locked")
        case nil: phase = sourceTitle(mode)
        }
        var parts = [phase, "CPU \(Int(sample.cpu.usagePercent.rounded()))%"]
        if let rpm = sample.sensors?.fans.first?.rpm { parts.append(text("팬 \(Int(rpm.rounded())) RPM", "fan \(Int(rpm.rounded())) RPM")) }
        if source.screen.panelAppearance == .dem, panel.loadTier == .active, !theme.options.reduceMotion {
            func percent(_ level: Int) -> Int { Int((LoadPace.rate(level: level) * 100).rounded()) }
            let level = compact ? (hudPace.level ?? LoadPace.nominal) : panel.paceLevel
            let strain = OverlayPresentation(screen: source.screen, agentActiveRecently: false, options: theme.options).strain
            let target = LoadPace.target(score: strain.score)
            // While the works are still changing speed, show where they are heading.
            let speed = level == target ? "\(percent(level))%" : "\(percent(level))% → \(percent(target))%"
            parts.append(text("기어 \(speed)", "gears \(speed)"))
        }
        return parts.joined(separator: " · ")
    }

    private func syncSurfaceForUpdate() {
        guard let panel, !compact, let host = panel.swiftalHostView else { return }
        host.layer?.cornerRadius = (panel.softwareUpdate == nil || panel.lowPower) ? CydeckDeckPanel.cornerRadius : 0
        if panel.softwareUpdate != nil {
            let suspended = theme.options.reduceMotion || panel.lowPower
            host.animationSuspended = suspended
            host.frameRatePolicy = suspended ? .onDemand : .capped(60)
        }
    }

    private func showHUD() {
        guard let panel else { return }
        let hud = overlay(panel)
        panel.setDeck(SwiftalDeckLayer(expansion: 0, hud: hud, corner: source.screen.overlayOptions.corner,
                                       isCollapsing: false, transformVariant: selectedVariant))
        placeDeck()
        guard let host = panel.attachCompactSurface() else { return }
        let p = hud.presentation
        host.layer?.cornerRadius = (!p.isLowPower && p.historyBoard == nil && panel.softwareUpdate == nil) ? p.style.cornerRadius : 0
        host.setScreenEffect(!p.isLowPower && p.historyBoard == nil && source.screen.crtEffectEnabled
            ? .overlay(options: theme.options, launching: false, overdrive: p.strain.tier == .cyberpsychosis,
                       strain: p.strain, tearRect: p.style == .xray ? DeckHost.schematicTearRect(viewport: p.estimatedSize()) : .zero,
                       ice: source.screen.iceShield) : .off)
        let paused = theme.options.reduceMotion || panel.lowPower
        host.animationSuspended = paused
        host.frameRatePolicy = paused ? .onDemand : .capped(60)
    }

    func setCompact(_ value: Bool, animated: Bool = true) {
        guard let panel, flight == nil, compact != value || isScrubbingTransition else { return }
        isScrubbingTransition = false
        scrubTargets = nil
        if panel.isSettingsSheetOpen { panel.toggleSettings() }
        if value { panel.selectStratum(.system, animated: false) }
        compact = value
        lastScrubExpansion = value ? 0 : 1
        scrubSlider.doubleValue = value ? 0 : 100
        scrubLabel.stringValue = value ? "0%" : "100%"
        updateBar()
        if !value {
            placeDeck()
            expandPanel()
        }
        guard animated, !theme.options.reduceMotion, !panel.lowPower, let window = view.window else {
            finishFlight()
            return
        }
        let hud = overlay(panel)
        let isHistory = hud.presentation.historyBoard != nil
        let baseDuration = isHistory
            ? (value ? selectedVariant.collapseDuration : selectedVariant.expandDuration)
            : (value ? Motion.deckCollapse : Motion.deckExpand)
        flightDuration = baseDuration / max(0.1, speedScale)
        let size = hud.viewport
        let rect = Rect2D(x: (Float(viewport.width) - size.width) / 2,
                          y: (Float(viewport.height) - size.height) / 2, width: size.width, height: size.height)
        panel.setDeck(SwiftalDeckLayer(expansion: value ? 1 : 0, hud: hud, hudRectInPanel: rect,
                                       corner: source.screen.overlayOptions.corner,
                                       targets: panel.extractMorphTargets(),
                                       isCollapsing: value,
                                       transformVariant: selectedVariant))
        flightStart = GPUMotionClock.now()
        let link = window.displayLink(target: self, selector: #selector(stepFlight(_:)))
        flight = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func stepFlight(_ link: CADisplayLink) {
        guard let panel, flight === link else { return }
        let raw = (GPUMotionClock.now() - flightStart) / max(0.001, flightDuration)
        guard raw < 1 else { finishFlight(); return }
        var layer = panel.deck
        let expansion = Self.flightExpansion(
            raw: raw,
            isHistory: layer.hud?.presentation.historyBoard != nil,
            collapsing: compact
        )
        layer.expansion = expansion
        layer.isCollapsing = compact
        layer.transformVariant = selectedVariant
        panel.setDeck(layer)
        lastScrubExpansion = expansion
        scrubSlider.doubleValue = Double(expansion) * 100
        scrubLabel.stringValue = "\(Int((expansion * 100).rounded()))%"
    }

    private func finishFlight() {
        flight?.invalidate()
        flight = nil
        if compact {
            panel?.endExposureKeepingSurface()
            showHUD()
            lastScrubExpansion = 0
            scrubSlider.doubleValue = 0
            scrubLabel.stringValue = "0%"
        } else {
            panel?.setDeck(SwiftalDeckLayer())
            placeDeck()
            syncSurfaceForUpdate()
            lastScrubExpansion = 1
            scrubSlider.doubleValue = 100
            scrubLabel.stringValue = "100%"
        }
    }

    // MARK: - Synthetic Update Preview (strictly in-memory)

    private func cancelUpdateTasks() {
        updateDemoTask?.cancel()
        updateDemoTask = nil
        installTask?.cancel()
        installTask = nil
    }

    private func makeUpdateNotice(phase: UpdatePhase,
                                  inspection: UpdateInstaller.Check? = nil,
                                  percent: Int? = nil,
                                  transit: UpdateTransit? = nil) -> UpdateNotice {
        let release = StudioSamples.previewRelease
        let now = GPUMotionClock.now()
        if updateAttemptID == nil { updateAttemptID = UUID() }
        if updateSignalAt == nil { updateSignalAt = now }
        let signalAt = updateSignalAt ?? now

        let effectivePercent: Int
        switch phase {
        case .downloading(let p): effectivePercent = min(100, max(0, p))
        case .offline: effectivePercent = min(100, max(0, percent ?? downloadPercent))
        case .checking, .available: effectivePercent = 0
        case .verifying, .ready, .installing, .restarting, .complete: effectivePercent = 100
        default: effectivePercent = min(100, max(0, percent ?? downloadPercent))
        }

        let receivedBytes: Int64?
        switch phase {
        case .checking, .available:
            receivedBytes = nil
        default:
            receivedBytes = Int64((Double(release.bytes) * Double(effectivePercent) / 100.0).rounded())
        }

        let motion: UpdateMotion?
        switch phase {
        case .ready:
            motion = UpdateMotion(origin: now - UpdateEcho.assemblyDuration, limit: 1)
        case .checking, .available, .downloading, .offline, .verifying:
            motion = UpdateMotion(origin: signalAt, limit: UpdateMotion.limit(for: phase))
        default:
            motion = nil
        }

        let verifiedAt: Double? = (phase == .ready || transit != nil) ? (now - UpdateEcho.assemblyDuration) : nil
        let noticeSignalAt: Double? = (phase.isPreparing || phase == .ready || transit != nil) ? signalAt : nil
        let lastTransfer: Int? = phase == .offline ? effectivePercent : nil
        let effectiveInspection: UpdateInstaller.Check? = phase == .verifying ? (inspection ?? .digest) : nil

        return UpdateNotice(
            phase: phase,
            release: release,
            attemptID: updateAttemptID,
            verifiedAt: verifiedAt,
            transit: transit,
            diagnostic: nil,
            signalAt: noticeSignalAt,
            motion: motion,
            assembling: false,
            lastTransfer: lastTransfer,
            receivedBytes: receivedBytes,
            inspection: effectiveInspection
        )
    }

    func applyUpdateNotice(_ notice: UpdateNotice?) {
        exitScrubIfNeeded()
        if !running { resume() }
        if notice == nil {
            updateAttemptID = nil
            updateSignalAt = nil
        }
        panel?.softwareUpdate = notice
        if !compact {
            syncSurfaceForUpdate()
        }
        if let notice {
            caption.stringValue = text("업데이트 미리보기: \(notice.spokenStatus)",
                                       "Update preview: \(notice.spokenStatus)")
        } else {
            caption.stringValue = hint
        }
        updateBar()
    }

    @objc private func updateMenuChanged() {
        stopTour()
        let index = updateMenu.indexOfSelectedItem
        if UpdateScenario.allCases.indices.contains(index) {
            selectUpdateScenario(UpdateScenario.allCases[index])
        }
    }

    func selectUpdateScenario(_ scenario: UpdateScenario) {
        cancelUpdateTasks()
        selectedScenario = scenario
        switch scenario {
        case .off:
            applyUpdateNotice(nil)
        case .playDemo:
            startUpdateDemo()
        case .checking:
            applyUpdateNotice(makeUpdateNotice(phase: .checking))
        case .downloading:
            applyUpdateNotice(makeUpdateNotice(phase: .downloading(downloadPercent)))
        case .offline:
            applyUpdateNotice(makeUpdateNotice(phase: .offline, percent: downloadPercent))
        case .verifyingDigest:
            applyUpdateNotice(makeUpdateNotice(phase: .verifying, inspection: .digest))
        case .verifyingSignature:
            applyUpdateNotice(makeUpdateNotice(phase: .verifying, inspection: .signature))
        case .verifyingBundle:
            applyUpdateNotice(makeUpdateNotice(phase: .verifying, inspection: .bundle))
        case .verifyingGatekeeper:
            applyUpdateNotice(makeUpdateNotice(phase: .verifying, inspection: .gatekeeper))
        case .ready:
            applyUpdateNotice(makeUpdateNotice(phase: .ready))
        case .installing:
            let now = GPUMotionClock.now()
            applyUpdateNotice(makeUpdateNotice(phase: .installing, transit: .departing(commit: now, release: nil)))
        case .complete:
            applyUpdateNotice(makeUpdateNotice(phase: .complete))
        }
    }

    @objc private func downloadSliderChanged() {
        stopTour()
        cancelUpdateTasks()
        downloadPercent = min(100, max(0, Int(downloadSlider.doubleValue.rounded())))
        downloadLabel.stringValue = "\(downloadPercent)%"
        if panel?.softwareUpdate?.phase == .offline {
            selectedScenario = .offline
            applyUpdateNotice(makeUpdateNotice(phase: .offline, percent: downloadPercent))
        } else {
            selectedScenario = .downloading
            applyUpdateNotice(makeUpdateNotice(phase: .downloading(downloadPercent)))
        }
    }

    @objc private func offlineToggled() {
        stopTour()
        cancelUpdateTasks()
        if offlineToggle.state == .on {
            selectedScenario = .offline
            applyUpdateNotice(makeUpdateNotice(phase: .offline, percent: downloadPercent))
        } else {
            selectedScenario = .downloading
            applyUpdateNotice(makeUpdateNotice(phase: .downloading(downloadPercent)))
        }
    }

    func simulateInstall(_ notice: UpdateNotice) {
        guard panel?.softwareUpdate == notice, notice.canInstall || notice.phase == .ready else { return }
        cancelUpdateTasks()
        let commit = GPUMotionClock.now()
        selectedScenario = .installing
        applyUpdateNotice(makeUpdateNotice(phase: .installing, transit: .departing(commit: commit, release: nil)))
        installTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(1000))
                guard let self, !Task.isCancelled else { return }
                self.applyUpdateNotice(self.makeUpdateNotice(
                    phase: .restarting,
                    transit: .departing(commit: commit, release: GPUMotionClock.now())
                ))
                try await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }
                self.selectedScenario = .complete
                self.applyUpdateNotice(self.makeUpdateNotice(phase: .complete))
                try await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled else { return }
                self.selectedScenario = .off
                self.applyUpdateNotice(nil)
            } catch { return }
        }
    }

    func startUpdateDemo() {
        cancelUpdateTasks()
        updateAttemptID = UUID()
        updateSignalAt = GPUMotionClock.now()
        selectedScenario = .playDemo
        updateBar()
        updateDemoTask = Task { @MainActor [weak self] in
            do {
                guard let self else { return }
                self.applyUpdateNotice(self.makeUpdateNotice(phase: .checking))
                try await Task.sleep(for: .milliseconds(1000))
                guard !Task.isCancelled else { return }

                self.applyUpdateNotice(self.makeUpdateNotice(phase: .available))
                try await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }

                for pct in [0, 16, 33, 50, 66] {
                    self.downloadPercent = pct
                    self.applyUpdateNotice(self.makeUpdateNotice(phase: .downloading(pct)))
                    try await Task.sleep(for: .milliseconds(450))
                    guard !Task.isCancelled else { return }
                }

                self.downloadPercent = 66
                self.applyUpdateNotice(self.makeUpdateNotice(phase: .offline, percent: 66))
                try await Task.sleep(for: .milliseconds(1400))
                guard !Task.isCancelled else { return }

                for pct in [67, 80, 92, 100] {
                    self.downloadPercent = pct
                    self.applyUpdateNotice(self.makeUpdateNotice(phase: .downloading(pct)))
                    try await Task.sleep(for: .milliseconds(450))
                    guard !Task.isCancelled else { return }
                }

                for check in UpdateInstaller.Check.allCases {
                    self.applyUpdateNotice(self.makeUpdateNotice(phase: .verifying, inspection: check))
                    try await Task.sleep(for: .milliseconds(850))
                    guard !Task.isCancelled else { return }
                }

                self.applyUpdateNotice(self.makeUpdateNotice(phase: .ready))
                try await Task.sleep(for: .milliseconds(1600))
                guard !Task.isCancelled else { return }

                let commit = GPUMotionClock.now()
                self.applyUpdateNotice(self.makeUpdateNotice(phase: .installing, transit: .departing(commit: commit, release: nil)))
                try await Task.sleep(for: .milliseconds(1100))
                guard !Task.isCancelled else { return }

                self.applyUpdateNotice(self.makeUpdateNotice(phase: .restarting, transit: .departing(commit: commit, release: GPUMotionClock.now())))
                try await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }

                self.applyUpdateNotice(self.makeUpdateNotice(phase: .complete))
                try await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled else { return }

                self.selectedScenario = .off
                self.applyUpdateNotice(nil)
            } catch { return }
        }
    }

    // MARK: - Synthetic Numeric Change Δ (Deus Ex Numeric Change v1.0)

    @objc private func triggerNumericJump() {
        stopTour()
        cancelUpdateTasks()
        numericJumpTask?.cancel()
        numericJumpTask = nil
        if mode == .live { use(.recorded) }
        if selectedScenario != .off || panel?.softwareUpdate != nil {
            selectedScenario = .off
            applyUpdateNotice(nil)
        }
        panel?.historyAction(.live)
        let index = numericJumpIndex
        let jump = Self.numericJumps[index % Self.numericJumps.count]
        numericJumpIndex = (index + 1) % Self.numericJumps.count
        let currentCPU = source.screen.sample.map { Int($0.cpu.usagePercent.rounded()) }
        if currentCPU != jump.from {
            source.applySyntheticMetrics(cpu: Double(jump.from), gpu: Double(jump.from))
            _ = panel?.swiftalHostView?.engine.buildSceneSync()
            numericJumpTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.source.applySyntheticMetrics(cpu: Double(jump.to), gpu: Double(jump.to))
            }
        } else {
            source.applySyntheticMetrics(cpu: Double(jump.to), gpu: Double(jump.to))
        }
        caption.stringValue = text("숫자 Δ: \(jump.from)% → \(jump.to)%",
                                   "Numeric Δ: \(jump.from)% → \(jump.to)%")
    }

    func applyNumericJumpSync(_ index: Int) {
        stopTour()
        cancelUpdateTasks()
        numericJumpTask?.cancel()
        numericJumpTask = nil
        if mode == .live { use(.recorded) }
        if selectedScenario != .off || panel?.softwareUpdate != nil {
            selectedScenario = .off
            applyUpdateNotice(nil)
        }
        panel?.historyAction(.live)
        let jump = Self.numericJumps[index % Self.numericJumps.count]
        numericJumpIndex = (index + 1) % Self.numericJumps.count
        source.applySyntheticMetrics(cpu: Double(jump.from), gpu: Double(jump.from))
        _ = panel?.swiftalHostView?.engine.buildSceneSync()
        source.applySyntheticMetrics(cpu: Double(jump.to), gpu: Double(jump.to))
        caption.stringValue = text("숫자 Δ: \(jump.from)% → \(jump.to)%",
                                   "Numeric Δ: \(jump.from)% → \(jump.to)%")
    }

    // MARK: - Guided Tour

    enum Step: CaseIterable {
        case overview, history, processes, agents, memory, hud, pressure, settings, classic, implants,
             processList, trace, activity, backToSettings, restore, live
    }

    @objc func toggleTour() {
        if tour != nil { stopTour(); return }
        tour = Task { @MainActor [weak self] in
            for step in Step.allCases {
                guard !Task.isCancelled, self?.running == true else { return }
                self?.present(step)
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
            self?.stopTour()
        }
        updateBar()
    }

    private func stopTour() {
        tour?.cancel()
        tour = nil
        caption.stringValue = hint
        updateBar()
    }

    func present(_ step: Step) {
        if flight != nil { finishFlight() }
        exitScrubIfNeeded()
        func settings(_ open: Bool) {
            if panel?.isSettingsSheetOpen != open { panel?.toggleSettings() }
        }
        func label(_ ko: String, _ en: String) { caption.stringValue = text(ko, en) }
        switch step {
        case .overview:
            use(.recorded)
            if source.screen.panelAppearance != .dem {
                settings(true)
                panel?.chooseAppearance(.dem)
                settings(false)
            }
            label("부품 위에서 사용량과 온도를 확인합니다.", "Read utilization and temperatures on the components.")
        case .history:
            panel?.selectMetric(.gpu)
            panel?.historyAction(.step(-3))
            label("GPU 사용량과 같은 시점의 기록을 살펴봅니다.", "Inspect GPU usage alongside events from the same moment.")
        case .processes:
            panel?.selectStratum(.processes)
            label("선택한 시점의 프로세스를 확인합니다.", "Inspect processes at the selected time.")
        case .agents:
            panel?.selectStratum(.agents)
            label("같은 시간대의 에이전트 활동입니다.", "Review agent activity in the same interval.")
        case .memory:
            panel?.historyAction(.live)
            panel?.selectStratum(.system, animated: false)
            panel?.memoryAction(.open)
            label("메모리 압력과 대응 방법을 확인합니다.", "Inspect memory pressure and possible actions.")
        case .hud:
            panel?.memoryAction(.close)
            setCompact(true)
            label("접으면 기기만 남습니다.", "Fold the panel down to the device.")
        case .pressure:
            use(.pressure)
            label("고부하 예시에서 부품별 변화를 살펴봅니다.", "Compare the components under simulated load.")
        case .settings:
            settings(true)
            label("설정에서 테마를 바꿀 수 있습니다.", "Change the theme in Settings.")
        case .classic:
            panel?.chooseAppearance(.cydeck)
            settings(false)
            label("CYDECK 테마에서 같은 데이터를 봅니다.", "View the same data in the CYDECK theme.")
        case .implants:
            panel?.setAnatomyMode(.implants)
            label("연결된 외부 기기를 확인합니다.", "Inspect connected devices.")
        case .processList:
            panel?.selectStratum(.processes)
            label("프로세스별 부하를 비교합니다.", "Compare process load.")
        case .trace:
            panel?.processController.update { $0.tab = .trace }
            label("프로세스의 실행 경로를 추적합니다.", "Trace process ancestry.")
        case .activity:
            panel?.selectStratum(.agents)
            label("에이전트 호출 내역입니다.", "Review agent calls.")
        case .backToSettings:
            settings(true)
            label("CYDECK 테마의 설정입니다.", "Explore Settings in the CYDECK theme.")
        case .restore:
            panel?.chooseAppearance(.dem)
            label("설정도 Deus Ex Machina 테마로 돌아옵니다.", "Settings now uses the Deus Ex Machina theme.")
        case .live:
            use(.live)
            label("이제 현재 Mac의 데이터로 직접 살펴보세요.", "Explore live data from this Mac.")
        }
    }
}

@MainActor private final class StudioSurface: NSView {
    var windowChanged: (() -> Void)?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowChanged?()
    }
}
