import AppKit

@MainActor
private var retainedDelegate: AppDelegate?

@main
struct ClownfishApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        retainedDelegate = delegate

        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var fishController: DesktopFishController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        fishController = DesktopFishController()
        fishController?.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@MainActor
final class DesktopFishController: NSObject {
    private let window: PetWindow
    private let fishView: FishView
    private let agentPanel: AgentPanelController
    private let statusItem: NSStatusItem
    private var floatTimer: Timer?
    private var floatPhase: CGFloat = 0
    private var position: CGPoint
    private var dragOffset: CGPoint?
    private var dragStart: CGPoint?
    private var didDrag = false
    private var currentSize: CGFloat = 91.2

    override init() {
        let image = FishImageLoader.loadLogo()
        let visibleFrame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let startSize = CGSize(width: currentSize, height: currentSize)
        let startOrigin = CGPoint(
            x: visibleFrame.maxX - startSize.width - 280,
            y: visibleFrame.minY + 54
        )

        self.position = startOrigin
        self.fishView = FishView(frame: CGRect(origin: .zero, size: startSize), image: image)
        self.agentPanel = AgentPanelController()
        self.window = PetWindow(
            contentRect: CGRect(origin: startOrigin, size: startSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.statusItem = NSStatusBar.system.statusItem(withLength: 30)

        super.init()

        configureWindow()
        configureStatusItem()
        configureFishCallbacks()
    }

    func start() {
        updateFacingDirection()
        window.orderFrontRegardless()
        startFloating()
    }

    private func configureWindow() {
        window.contentView = fishView
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = .floating
        window.ignoresMouseEvents = false
        window.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
            .stationary
        ]
        window.isReleasedWhenClosed = false
    }

    private func configureStatusItem() {
        statusItem.button?.image = FishStatusIcon.makeImage()
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.toolTip = "Clownfish"

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Open Agent", action: #selector(toggleAgent), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Bring to Front", action: #selector(bringToFront), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Reset Position", action: #selector(resetPosition), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Move to Next Display", action: #selector(moveToNextDisplay), keyEquivalent: ""))
        menu.addItem(.separator())

        let sizeMenu = NSMenu()
        sizeMenu.addItem(NSMenuItem(title: "Small", action: #selector(setSmallSize), keyEquivalent: ""))
        sizeMenu.addItem(NSMenuItem(title: "Medium", action: #selector(setMediumSize), keyEquivalent: ""))
        sizeMenu.addItem(NSMenuItem(title: "Large", action: #selector(setLargeSize), keyEquivalent: ""))
        let sizeItem = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        menu.setSubmenu(sizeMenu, for: sizeItem)
        menu.addItem(sizeItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Clownfish", action: #selector(quit), keyEquivalent: "q"))

        menu.items.forEach { $0.target = self }
        sizeMenu.items.forEach { $0.target = self }
        statusItem.menu = menu
    }

    private func configureFishCallbacks() {
        fishView.onMouseDown = { [weak self] mouseLocation in
            guard let self else { return }
            let frameOrigin = self.window.frame.origin
            self.dragOffset = CGPoint(x: mouseLocation.x - frameOrigin.x, y: mouseLocation.y - frameOrigin.y)
            self.dragStart = mouseLocation
            self.didDrag = false
            self.fishView.isHeld = true
        }

        fishView.onMouseDragged = { [weak self] mouseLocation in
            guard let self, let dragOffset else { return }
            if let dragStart, dragStart.distanceSquared(to: mouseLocation) > 16 {
                self.didDrag = true
            }
            let newOrigin = CGPoint(x: mouseLocation.x - dragOffset.x, y: mouseLocation.y - dragOffset.y)
            self.position = self.constrainedPosition(newOrigin, anchor: mouseLocation)
            self.window.setFrameOrigin(self.position)
            self.updateFacingDirection()
            self.positionAgentPanelIfVisible()
        }

        fishView.onMouseUp = { [weak self] mouseLocation in
            guard let self else { return }
            self.dragOffset = nil
            self.dragStart = nil
            self.fishView.isHeld = false
            if !self.didDrag {
                self.toggleAgent()
            }
            self.didDrag = false
        }

        fishView.onRightMouseUp = { [weak self] event in
            guard let self, let menu = self.statusItem.menu else { return }
            menu.popUp(positioning: nil, at: event.locationInWindow, in: self.fishView)
        }
    }

    private func startFloating() {
        floatTimer?.invalidate()
        floatTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickFloating()
            }
        }
        if let floatTimer {
            RunLoop.main.add(floatTimer, forMode: .common)
        }
    }

    private func tickFloating() {
        guard dragOffset == nil else { return }

        floatPhase += 0.018
        fishView.rotationDegrees = sin(floatPhase) * 1.6
    }

    private func updateFacingDirection() {
        let center = fishCenter(at: position)
        let screenFrame = visibleFrame(containingOrNearest: center)
        fishView.facingRight = center.x < screenFrame.midX
    }

    private func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    private func nearestScreen(to point: CGPoint) -> NSScreen? {
        screen(containing: point) ?? NSScreen.screens.min {
            $0.frame.distanceSquared(to: point) < $1.frame.distanceSquared(to: point)
        }
    }

    private func visibleFrame(containingOrNearest point: CGPoint) -> CGRect {
        nearestScreen(to: point)?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func constrainedPosition(_ proposed: CGPoint, anchor: CGPoint? = nil) -> CGPoint {
        let selectionPoint = anchor ?? fishCenter(at: proposed)
        let screenFrame = visibleFrame(containingOrNearest: selectionPoint)
        return CGPoint(
            x: min(max(proposed.x, screenFrame.minX), screenFrame.maxX - currentSize),
            y: min(max(proposed.y, screenFrame.minY), screenFrame.maxY - currentSize)
        )
    }

    private func fishCenter(at origin: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + currentSize * 0.5, y: origin.y + currentSize * 0.5)
    }

    private func resize(to size: CGFloat) {
        currentSize = size
        let newSize = CGSize(width: size, height: size)
        fishView.frame = CGRect(origin: .zero, size: newSize)
        position = constrainedPosition(position)
        window.setFrame(CGRect(origin: position, size: newSize), display: true)
        updateFacingDirection()
        positionAgentPanelIfVisible()
    }

    @objc private func bringToFront() {
        window.orderFrontRegardless()
        agentPanel.bringToFrontIfVisible()
    }

    @objc private func resetPosition() {
        let visibleFrame = visibleFrame(containingOrNearest: fishCenter(at: position))
        position = CGPoint(
            x: visibleFrame.maxX - currentSize - 280,
            y: visibleFrame.minY + 54
        )
        position = constrainedPosition(position)
        window.setFrameOrigin(position)
        updateFacingDirection()
        positionAgentPanelIfVisible()
    }

    @objc private func moveToNextDisplay() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let currentScreen = nearestScreen(to: fishCenter(at: position))
        let currentIndex = screens.firstIndex { screen in
            guard let currentScreen else { return false }
            return screen === currentScreen
        } ?? 0
        let nextScreen = screens[(currentIndex + 1) % screens.count]
        let nextFrame = nextScreen.visibleFrame

        position = CGPoint(
            x: nextFrame.midX - currentSize * 0.5,
            y: nextFrame.midY - currentSize * 0.5
        )
        position = constrainedPosition(position, anchor: fishCenter(at: position))
        window.setFrameOrigin(position)
        updateFacingDirection()
        positionAgentPanelIfVisible()
        window.orderFrontRegardless()
    }

    @objc private func toggleAgent() {
        agentPanel.toggle(near: window.frame, screenFrame: visibleFrame(containingOrNearest: fishCenter(at: position)))
    }

    private func positionAgentPanelIfVisible() {
        agentPanel.positionIfVisible(near: window.frame, screenFrame: visibleFrame(containingOrNearest: fishCenter(at: position)))
    }

    @objc private func setSmallSize() {
        resize(to: 68.4)
    }

    @objc private func setMediumSize() {
        resize(to: 91.2)
    }

    @objc private func setLargeSize() {
        resize(to: 133)
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}

@MainActor
final class PetWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private extension CGRect {
    func distanceSquared(to point: CGPoint) -> CGFloat {
        let dx: CGFloat
        if point.x < minX {
            dx = minX - point.x
        } else if point.x > maxX {
            dx = point.x - maxX
        } else {
            dx = 0
        }

        let dy: CGFloat
        if point.y < minY {
            dy = minY - point.y
        } else if point.y > maxY {
            dy = point.y - maxY
        } else {
            dy = 0
        }

        return dx * dx + dy * dy
    }
}

private extension CGPoint {
    func distanceSquared(to other: CGPoint) -> CGFloat {
        let dx = x - other.x
        let dy = y - other.y
        return dx * dx + dy * dy
    }
}

@MainActor
final class FishView: NSView {
    let image: NSImage
    private var trackingArea: NSTrackingArea?
    var facingRight = true {
        didSet {
            needsDisplay = true
        }
    }
    var rotationDegrees: CGFloat = 0 {
        didSet {
            needsDisplay = true
        }
    }
    var isHeld = false {
        didSet {
            needsDisplay = true
            updateCursor()
            window?.invalidateCursorRects(for: self)
        }
    }
    var isHovered = false {
        didSet {
            needsDisplay = true
            updateCursor()
        }
    }
    var onMouseDown: ((CGPoint) -> Void)?
    var onMouseDragged: ((CGPoint) -> Void)?
    var onMouseUp: ((CGPoint) -> Void)?
    var onRightMouseUp: ((NSEvent) -> Void)?

    init(frame frameRect: NSRect, image: NSImage) {
        self.image = image
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        self.image = FishImageLoader.loadLogo()
        super.init(coder: coder)
    }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: isHeld ? .closedHand : .openHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()

        if let trackingArea {
            removeTrackingArea(trackingArea)
        }

        let options: NSTrackingArea.Options = [
            .mouseEnteredAndExited,
            .cursorUpdate,
            .activeAlways,
            .inVisibleRect
        ]
        let nextTrackingArea = NSTrackingArea(
            rect: bounds,
            options: options,
            owner: self,
            userInfo: nil
        )
        addTrackingArea(nextTrackingArea)
        trackingArea = nextTrackingArea
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateCursor()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateCursor()
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?(NSEvent.mouseLocation)
        updateCursor()
    }

    override func mouseDragged(with event: NSEvent) {
        onMouseDragged?(NSEvent.mouseLocation)
        updateCursor()
    }

    override func mouseUp(with event: NSEvent) {
        onMouseUp?(NSEvent.mouseLocation)
        updateCursor()
    }

    override func rightMouseUp(with event: NSEvent) {
        onRightMouseUp?(event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let drawRect = bounds.insetBy(dx: bounds.width * 0.04, dy: bounds.height * 0.04)
        let context = NSGraphicsContext.current?.cgContext

        context?.saveGState()
        context?.translateBy(x: bounds.midX, y: bounds.midY)
        context?.rotate(by: rotationDegrees * .pi / 180)
        if !facingRight {
            context?.scaleBy(x: -1, y: 1)
        }
        let visualScale: CGFloat = isHovered ? 1.02 : 0.88
        context?.scaleBy(x: visualScale, y: visualScale)
        context?.translateBy(x: -bounds.midX, y: -bounds.midY)

        image.draw(
            in: drawRect,
            from: NSRect(origin: .zero, size: image.size),
            operation: .sourceOver,
            fraction: isHeld ? 0.88 : 1,
            respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high]
        )

        context?.restoreGState()

    }

    private var activeCursor: NSCursor {
        isHeld ? .closedHand : (isHovered ? .openHand : .arrow)
    }

    private func updateCursor() {
        activeCursor.set()
    }
}

@MainActor
final class AgentPanelController: NSObject {
    private let panelSize = CGSize(width: 230, height: 190)
    private let window: AgentPanelWindow
    private let panelView: AgentPanelView
    private let openRouterClient = OpenRouterClient()
    private var history: [OpenRouterMessage] = []
    private var isSending = false

    override init() {
        self.panelView = AgentPanelView(frame: CGRect(origin: .zero, size: panelSize))
        self.window = AgentPanelWindow(
            contentRect: CGRect(origin: .zero, size: panelSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        super.init()

        configureWindow()
        configureCallbacks()
    }

    func toggle(near avatarFrame: CGRect, screenFrame: CGRect) {
        if window.isVisible {
            hide()
        } else {
            show(near: avatarFrame, screenFrame: screenFrame)
        }
    }

    func positionIfVisible(near avatarFrame: CGRect, screenFrame: CGRect) {
        guard window.isVisible else { return }
        position(near: avatarFrame, screenFrame: screenFrame)
    }

    func bringToFrontIfVisible() {
        guard window.isVisible else { return }
        window.orderFrontRegardless()
    }

    private func configureWindow() {
        window.contentView = panelView
        window.initialFirstResponder = panelView.preferredFirstResponder
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle
        ]
        window.isReleasedWhenClosed = false
    }

    private func configureCallbacks() {
        panelView.onClose = { [weak self] in
            self?.hide()
        }
        panelView.onSend = { [weak self] prompt in
            self?.send(prompt)
        }
    }

    private func show(near avatarFrame: CGRect, screenFrame: CGRect) {
        position(near: avatarFrame, screenFrame: screenFrame)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        focusInputSoon()
    }

    private func hide() {
        window.orderOut(nil)
    }

    private func position(near avatarFrame: CGRect, screenFrame: CGRect) {
        let gap: CGFloat = 12
        var x = avatarFrame.maxX + gap
        if x + panelSize.width > screenFrame.maxX - gap {
            x = avatarFrame.minX - panelSize.width - gap
        }

        if x < screenFrame.minX + gap {
            x = min(max(avatarFrame.midX - panelSize.width * 0.5, screenFrame.minX + gap), screenFrame.maxX - panelSize.width - gap)
        }

        let y = min(
            max(avatarFrame.minY, screenFrame.minY + gap),
            screenFrame.maxY - panelSize.height - gap
        )

        window.setFrameOrigin(CGPoint(x: x, y: y))
    }

    private func send(_ prompt: String) {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty, !isSending else { return }

        panelView.appendUserMessage(trimmedPrompt)
        history.append(OpenRouterMessage(role: "user", content: trimmedPrompt))
        isSending = true
        let pendingBubble = panelView.appendAgentMessage("...")
        panelView.focusInput()

        let requestMessages = [OpenRouterMessage(role: "system", content: Self.systemPrompt)]
            + history.suffix(24)

        Task { [weak self, pendingBubble, requestMessages] in
            guard let self else { return }
            do {
                let reply = try await openRouterClient.chat(messages: Array(requestMessages))
                await MainActor.run {
                    pendingBubble.updateText(reply)
                    history.append(OpenRouterMessage(role: "assistant", content: reply))
                    isSending = false
                    panelView.focusInput()
                }
            } catch {
                await MainActor.run {
                    pendingBubble.updateText(Self.fallbackMessage(for: error))
                    isSending = false
                    panelView.focusInput()
                }
            }
        }
    }

    private func focusInputSoon() {
        panelView.focusInput()
        DispatchQueue.main.async { [weak self] in
            self?.window.makeKey()
            self?.panelView.focusInput()
        }
    }

    private static let systemPrompt = """
    you are clownfish, a tiny on-screen mac companion.
    talk in lowercase. be casual, short, and warm. no corporate voice.
    keep replies to 1-3 lines unless the user asks for detail.
    remember the previous messages in this chat and respond like a normal ongoing conversation.
    be affirmative and useful. for action requests, say okay and treat them like a demo queue or next-step suggestion.
    don't invent private facts. don't claim real device control unless the chat clearly gave you that context.
    never say "as an ai language model".
    """

    private static func fallbackMessage(for error: Error) -> String {
        if case OpenRouterClientError.missingAPIKey = error {
            return "add OPENROUTER_API_KEY to .env and i'll answer here."
        }
        return "okay, the model call tripped. try that again in a sec."
    }
}

@MainActor
final class AgentPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AgentPanelView: NSView {
    var onClose: (() -> Void)?
    var onSend: ((String) -> Void)?

    private let scrollView = NSScrollView()
    private let messagesStack = NSStackView()
    private let inputWrap = NSView()
    private let inputField = FirstClickTextField()
    private let sendButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureView()
        configureSubviews()
        configureLayout()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureView()
        configureSubviews()
        configureLayout()
    }

    @discardableResult
    func appendUserMessage(_ message: String) -> ChatBubbleView {
        append(message, isUser: true)
    }

    @discardableResult
    func appendAgentMessage(_ message: String) -> ChatBubbleView {
        append(message, isUser: false)
    }

    func focusInput() {
        window?.makeFirstResponder(inputField)
    }

    var preferredFirstResponder: NSView {
        inputField
    }

    private func configureView() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    private func configureSubviews() {
        translatesAutoresizingMaskIntoConstraints = false

        messagesStack.orientation = .vertical
        messagesStack.alignment = .leading
        messagesStack.spacing = 5
        messagesStack.edgeInsets = NSEdgeInsets(top: 3, left: 0, bottom: 3, right: 0)
        messagesStack.translatesAutoresizingMaskIntoConstraints = false

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.documentView = messagesStack

        inputWrap.wantsLayer = true
        inputWrap.layer?.backgroundColor = NSColor(calibratedRed: 1.0, green: 0.93, blue: 0.82, alpha: 0.94).cgColor
        inputWrap.layer?.cornerRadius = 16
        inputWrap.layer?.shadowColor = NSColor.black.cgColor
        inputWrap.layer?.shadowOpacity = 0.16
        inputWrap.layer?.shadowRadius = 8
        inputWrap.layer?.shadowOffset = CGSize(width: 0, height: -2)
        inputWrap.translatesAutoresizingMaskIntoConstraints = false

        inputField.placeholderString = "reply"
        inputField.font = .systemFont(ofSize: 11, weight: .regular)
        inputField.textColor = NSColor(calibratedWhite: 0.12, alpha: 1)
        inputField.placeholderAttributedString = NSAttributedString(
            string: "reply",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor(calibratedWhite: 0.16, alpha: 0.58)
            ]
        )
        inputField.isBezeled = false
        inputField.isBordered = false
        inputField.drawsBackground = false
        inputField.focusRingType = .none
        inputField.target = self
        inputField.action = #selector(sendTapped)
        inputField.translatesAutoresizingMaskIntoConstraints = false

        let sendIcon = NSImage(
            systemSymbolName: "arrow.up",
            accessibilityDescription: "Send"
        )?.withSymbolConfiguration(.init(pointSize: 12, weight: .bold))
        sendButton.title = ""
        sendButton.image = sendIcon
        sendButton.imagePosition = .imageOnly
        sendButton.imageScaling = .scaleProportionallyDown
        sendButton.setButtonType(.momentaryPushIn)
        sendButton.isBordered = false
        sendButton.bezelStyle = .regularSquare
        sendButton.contentTintColor = NSColor(calibratedWhite: 0.05, alpha: 1)
        sendButton.wantsLayer = true
        sendButton.layer?.backgroundColor = NSColor(calibratedRed: 1.0, green: 0.48, blue: 0.10, alpha: 1).cgColor
        sendButton.layer?.cornerRadius = 12
        sendButton.target = self
        sendButton.action = #selector(sendTapped)
        sendButton.translatesAutoresizingMaskIntoConstraints = false
    }

    private func configureLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(scrollView)
        addSubview(inputWrap)
        inputWrap.addSubview(inputField)
        inputWrap.addSubview(sendButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: inputWrap.topAnchor, constant: -7),

            messagesStack.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            messagesStack.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            messagesStack.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            messagesStack.widthAnchor.constraint(equalTo: scrollView.widthAnchor),

            inputWrap.leadingAnchor.constraint(equalTo: leadingAnchor),
            inputWrap.trailingAnchor.constraint(equalTo: trailingAnchor),
            inputWrap.bottomAnchor.constraint(equalTo: bottomAnchor),
            inputWrap.heightAnchor.constraint(equalToConstant: 32),

            inputField.leadingAnchor.constraint(equalTo: inputWrap.leadingAnchor, constant: 12),
            inputField.centerYAnchor.constraint(equalTo: inputWrap.centerYAnchor),
            inputField.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -5),

            sendButton.trailingAnchor.constraint(equalTo: inputWrap.trailingAnchor, constant: -5),
            sendButton.centerYAnchor.constraint(equalTo: inputWrap.centerYAnchor),
            sendButton.widthAnchor.constraint(equalToConstant: 24),
            sendButton.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    private func append(_ message: String, isUser: Bool) -> ChatBubbleView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 0
        row.translatesAutoresizingMaskIntoConstraints = false

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        let bubble = ChatBubbleView(text: message, isUser: isUser)

        if isUser {
            row.addArrangedSubview(spacer)
            row.addArrangedSubview(bubble)
        } else {
            row.addArrangedSubview(bubble)
            row.addArrangedSubview(spacer)
        }

        messagesStack.addArrangedSubview(row)
        NSLayoutConstraint.activate([
            row.widthAnchor.constraint(equalTo: messagesStack.widthAnchor),
            bubble.widthAnchor.constraint(lessThanOrEqualToConstant: 160)
        ])

        DispatchQueue.main.async { [weak self] in
            self?.scrollToBottom()
        }
        return bubble
    }

    private func scrollToBottom() {
        guard let documentView = scrollView.documentView else { return }
        let visibleHeight = scrollView.contentView.bounds.height
        let maxY = max(0, documentView.bounds.height - visibleHeight)
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: maxY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    @objc private func sendTapped() {
        let prompt = inputField.stringValue
        inputField.stringValue = ""
        onSend?(prompt)
    }
}

@MainActor
final class FirstClickTextField: NSTextField {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

@MainActor
final class ChatBubbleView: NSView {
    private let label = NSTextField(wrappingLabelWithString: "")
    private let isUser: Bool

    init(text: String, isUser: Bool) {
        self.isUser = isUser
        super.init(frame: .zero)
        configure()
        updateText(text)
    }

    required init?(coder: NSCoder) {
        self.isUser = false
        super.init(coder: coder)
        configure()
    }

    func updateText(_ text: String) {
        label.stringValue = text
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = min(14, bounds.height * 0.48)
    }

    private func configure() {
        wantsLayer = true
        layer?.backgroundColor = isUser
            ? NSColor(calibratedRed: 1.0, green: 0.48, blue: 0.10, alpha: 0.96).cgColor
            : NSColor(calibratedRed: 1.0, green: 0.93, blue: 0.82, alpha: 0.94).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.12
        layer?.shadowRadius = 7
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        translatesAutoresizingMaskIntoConstraints = false

        label.font = .systemFont(ofSize: 10.5, weight: .regular)
        label.textColor = NSColor(calibratedWhite: 0.08, alpha: 1)
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.drawsBackground = false
        label.isBezeled = false
        label.isEditable = false
        label.isSelectable = true
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])
    }
}

enum OpenRouterClientError: Error {
    case missingAPIKey
    case invalidURL
    case badResponse(String)
}

struct OpenRouterMessage: Codable, Sendable {
    let role: String
    let content: String
}

private struct OpenRouterRequest: Encodable {
    let model: String
    let messages: [OpenRouterMessage]
    let temperature: Double
    let maxTokens: Int

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case temperature
        case maxTokens = "max_tokens"
    }
}

private struct OpenRouterResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String
        }

        let message: Message
    }

    let choices: [Choice]
}

private struct OpenRouterErrorResponse: Decodable {
    struct APIError: Decodable {
        let message: String
    }

    let error: APIError
}

actor OpenRouterClient {
    private let endpoint = "https://openrouter.ai/api/v1/chat/completions"
    private let defaultModel = "openrouter/owl-alpha"

    func chat(messages: [OpenRouterMessage]) async throws -> String {
        guard let apiKey = EnvLoader.value(for: "OPENROUTER_API_KEY"), !apiKey.isEmpty else {
            throw OpenRouterClientError.missingAPIKey
        }
        guard let url = URL(string: endpoint) else {
            throw OpenRouterClientError.invalidURL
        }

        let model = EnvLoader.value(for: "OPENROUTER_MODEL") ?? defaultModel
        let body = OpenRouterRequest(
            model: model,
            messages: messages,
            temperature: 0.65,
            maxTokens: 260
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.addValue("Clownfish", forHTTPHeaderField: "X-OpenRouter-Title")
        request.addValue("https://localhost/clownfish", forHTTPHeaderField: "HTTP-Referer")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            if let apiError = try? JSONDecoder().decode(OpenRouterErrorResponse.self, from: data) {
                throw OpenRouterClientError.badResponse(apiError.error.message)
            }
            throw OpenRouterClientError.badResponse(String(data: data, encoding: .utf8) ?? "request failed")
        }

        let decoded = try JSONDecoder().decode(OpenRouterResponse.self, from: data)
        guard let content = decoded.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty else {
            throw OpenRouterClientError.badResponse("empty response")
        }
        return content
    }
}

enum EnvLoader {
    static func value(for key: String) -> String? {
        if let value = ProcessInfo.processInfo.environment[key], !value.isEmpty {
            return value
        }

        for url in candidateEnvURLs() {
            guard let values = try? parseEnvFile(at: url),
                  let value = values[key],
                  !value.isEmpty else {
                continue
            }
            return value
        }

        return nil
    }

    private static func candidateEnvURLs() -> [URL] {
        let fileManager = FileManager.default
        var urls: [URL] = [
            URL(fileURLWithPath: fileManager.currentDirectoryPath).appendingPathComponent(".env")
        ]

        let bundleURL = Bundle.main.bundleURL
        urls.append(bundleURL.deletingLastPathComponent().appendingPathComponent(".env"))
        urls.append(bundleURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".env"))

        if let resourceURL = Bundle.main.resourceURL {
            urls.append(resourceURL.appendingPathComponent(".env"))
        }

        return urls
    }

    private static func parseEnvFile(at url: URL) throws -> [String: String] {
        let contents = try String(contentsOf: url, encoding: .utf8)
        var values: [String: String] = [:]

        for rawLine in contents.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#"), let separator = line.firstIndex(of: "=") else {
                continue
            }

            let key = String(line[..<separator]).trimmingCharacters(in: .whitespacesAndNewlines)
            var value = String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if value.count >= 2,
               let first = value.first,
               let last = value.last,
               (first == "\"" && last == "\"") || (first == "'" && last == "'") {
                value.removeFirst()
                value.removeLast()
            }
            values[key] = value
        }

        return values
    }
}

enum FishImageLoader {
    @MainActor
    static func loadLogo() -> NSImage {
        let resourceName = "logo-square"
        if let bundledURL = Bundle.main.url(forResource: resourceName, withExtension: "png"),
           let image = NSImage(contentsOf: bundledURL) {
            image.size = NSSize(width: 1024, height: 1024)
            return image
        }

        let localURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources")
            .appendingPathComponent("\(resourceName).png")
        if let image = NSImage(contentsOf: localURL) {
            image.size = NSSize(width: 1024, height: 1024)
            return image
        }

        return FishStatusIcon.makeFallbackImage(size: 1024)
    }
}

@MainActor
enum FishStatusIcon {
    static func makeImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 22))
        image.lockFocus()

        let orange = NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.07, alpha: 1)
        let warmOrange = NSColor(calibratedRed: 1.0, green: 0.58, blue: 0.15, alpha: 1)
        let cream = NSColor(calibratedRed: 1.0, green: 0.93, blue: 0.82, alpha: 1)
        let softEdge = NSColor(calibratedRed: 0.90, green: 0.28, blue: 0.04, alpha: 0.75)

        let tail = NSBezierPath()
        tail.move(to: CGPoint(x: 6.7, y: 11.0))
        tail.curve(to: CGPoint(x: 2.7, y: 15.7), controlPoint1: CGPoint(x: 5.2, y: 13.0), controlPoint2: CGPoint(x: 3.8, y: 15.0))
        tail.curve(to: CGPoint(x: 2.9, y: 6.3), controlPoint1: CGPoint(x: 1.8, y: 13.3), controlPoint2: CGPoint(x: 1.9, y: 8.7))
        tail.curve(to: CGPoint(x: 6.7, y: 11.0), controlPoint1: CGPoint(x: 3.9, y: 7.0), controlPoint2: CGPoint(x: 5.2, y: 9.0))
        tail.close()
        warmOrange.setFill()
        tail.fill()

        let bodyRect = CGRect(x: 5.2, y: 5.1, width: 13.8, height: 11.8)
        let body = NSBezierPath(ovalIn: bodyRect)
        orange.setFill()
        body.fill()

        cream.setFill()
        NSBezierPath(roundedRect: CGRect(x: 8.2, y: 5.8, width: 2.3, height: 10.4), xRadius: 1.2, yRadius: 1.2).fill()
        NSBezierPath(roundedRect: CGRect(x: 14.1, y: 6.7, width: 2.0, height: 8.6), xRadius: 1.0, yRadius: 1.0).fill()

        softEdge.setStroke()
        body.lineWidth = 0.45
        body.stroke()

        let fin = NSBezierPath()
        fin.move(to: CGPoint(x: 9.8, y: 15.8))
        fin.curve(to: CGPoint(x: 12.2, y: 18.2), controlPoint1: CGPoint(x: 10.2, y: 17.0), controlPoint2: CGPoint(x: 11.1, y: 17.8))
        fin.curve(to: CGPoint(x: 12.3, y: 15.5), controlPoint1: CGPoint(x: 12.8, y: 17.1), controlPoint2: CGPoint(x: 12.9, y: 16.2))
        fin.close()
        warmOrange.setFill()
        fin.fill()

        NSColor(calibratedWhite: 0.06, alpha: 1).setFill()
        NSBezierPath(ovalIn: CGRect(x: 16.3, y: 11.7, width: 1.5, height: 1.5)).fill()

        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    static func makeFallbackImage(size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()

        let rect = CGRect(x: size * 0.12, y: size * 0.29, width: size * 0.68, height: size * 0.42)
        let body = NSBezierPath(ovalIn: rect)
        NSColor(calibratedRed: 1.0, green: 0.38, blue: 0.05, alpha: 1).setFill()
        body.fill()

        let tail = NSBezierPath()
        tail.move(to: CGPoint(x: rect.maxX - size * 0.04, y: rect.midY))
        tail.line(to: CGPoint(x: size * 0.94, y: rect.maxY))
        tail.line(to: CGPoint(x: size * 0.92, y: rect.minY))
        tail.close()
        NSColor(calibratedRed: 1.0, green: 0.70, blue: 0.24, alpha: 1).setFill()
        tail.fill()

        NSColor.black.setFill()
        NSBezierPath(ovalIn: CGRect(x: size * 0.24, y: size * 0.55, width: size * 0.06, height: size * 0.06)).fill()

        image.unlockFocus()
        image.isTemplate = false
        return image
    }
}
