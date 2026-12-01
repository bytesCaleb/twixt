import Cocoa

public protocol AnnotationToolbarDelegate: AnyObject {
    func toolbarDidSelectTool(_ tool: AnnotationToolType?)
    func toolbarDidChangeColor(_ color: NSColor)
    func toolbarDidChangeStrokeWidth(_ width: CGFloat)
    func toolbarDidChangeFontSize(_ size: CGFloat)
    func toolbarDidChangeTextStyle(_ style: TextStyleMode)
    func toolbarDidChangeTextBackground(_ style: TextBackgroundStyle)
    func toolbarDidChangeMosaicBlockSize(_ size: CGFloat)
    func toolbarDidChangeCounterStyle(_ style: CounterStyle)
    func toolbarDidResetCounter()
    func toolbarDidClickUndo()
    func toolbarDidClickRedo()
    func toolbarDidClickOCR()
    func toolbarDidClickTranslate()
    func toolbarDidClickRecordGIF()
    func toolbarDidClickScrollCapture()
    func toolbarDidClickPin()
    func toolbarDidClickSave()
    func toolbarDidClickCopy()
    func toolbarDidClickClose()
    func toolbarDidDrag(delta: CGPoint)
}

public extension AnnotationToolbarDelegate {
    func toolbarDidSelectTool(_ tool: AnnotationToolType?) {}
    func toolbarDidChangeColor(_ color: NSColor) {}
    func toolbarDidChangeStrokeWidth(_ width: CGFloat) {}
    func toolbarDidChangeFontSize(_ size: CGFloat) {}
    func toolbarDidChangeTextStyle(_ style: TextStyleMode) {}
    func toolbarDidChangeTextBackground(_ style: TextBackgroundStyle) {}
    func toolbarDidChangeMosaicBlockSize(_ size: CGFloat) {}
    func toolbarDidChangeCounterStyle(_ style: CounterStyle) {}
    func toolbarDidResetCounter() {}
    func toolbarDidClickUndo() {}
    func toolbarDidClickRedo() {}
    func toolbarDidClickOCR() {}
    func toolbarDidClickTranslate() {}
    func toolbarDidClickRecordGIF() {}
    func toolbarDidClickScrollCapture() {}
    func toolbarDidClickPin() {}
    func toolbarDidClickSave() {}
    func toolbarDidClickCopy() {}
    func toolbarDidClickClose() {}
    func toolbarDidDrag(delta: CGPoint) {}
}

public class AnnotationToolbarView: NSView, SecondaryPaletteDelegate {
    public weak var delegate: AnnotationToolbarDelegate?
    
    public private(set) var selectedTool: AnnotationToolType? = nil
    public var isFlippedAbove: Bool = false {
        didSet {
            if oldValue != isFlippedAbove {
                updateSubBubblePosition()
            }
        }
    }
    
    // Components
    private var toolButtons: [AnnotationToolType: ToolbarIconButton] = [:]
    
    // Independent Floating Sub-bubble
    public lazy var secondaryBubble = SecondaryPaletteBubbleView(delegate: self)
    
    // Layout
    private let mainRowStack = NSStackView()
    
    public static let standardHeight: CGFloat = 40.0
    /// As wide as its buttons, measured once from a real toolbar.
    public static let standardWidth: CGFloat = AnnotationToolbarView(delegate: nil).fittingWidth
    private var fittingWidth: CGFloat { ceil(mainRowStack.fittingSize.width + 12) }
    
    public init(delegate: AnnotationToolbarDelegate?) {
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: Self.standardHeight))
        self.delegate = delegate
        ToolbarPanelStyle.apply(to: self)
        setupViews()
        frame.size.width = fittingWidth
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }
    
    private func setupViews() {
        mainRowStack.orientation = .horizontal
        mainRowStack.alignment = .centerY
        mainRowStack.spacing = 2
        mainRowStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mainRowStack)
        
        NSLayoutConstraint.activate([
            mainRowStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            mainRowStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            mainRowStack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        
        // Marking up, as in WeChat's screenshot bar: shapes, arrow, pen, mosaic and text, then undo.
        addToolButton(.rectangle, icon: "square", tipKey: "toolbar.tool.rectangle", keycap: "R")
        addToolButton(.ellipse, icon: "circle", tipKey: "toolbar.tool.ellipse", keycap: "O")
        addToolButton(.arrow, icon: "arrow.up.right", tipKey: "toolbar.tool.arrow", keycap: "A")
        addToolButton(.brush, icon: "pencil", tipKey: "toolbar.tool.brush", keycap: "P")
        addToolButton(.mosaic, icon: "checkerboard.rectangle", tipKey: "toolbar.tool.mosaic", keycap: "M")
        addToolButton(.text, icon: "textformat", tipKey: "toolbar.tool.text", keycap: "T")
        addActionButton(icon: "arrow.uturn.backward", tipKey: "toolbar.action.undo", keycap: "⌘Z", action: #selector(btnUndoClicked))
        mainRowStack.addArrangedSubview(makeDivider(height: 18))

        // Reading the selection, the reason this tool exists, named rather than only drawn.
        addActionButton(icon: "translate", tipKey: "toolbar.action.translate", title: L10n("toolbar.action.translate"),
                        action: #selector(btnTranslateClicked))
        addActionButton(icon: "text.viewfinder", tipKey: "toolbar.action.extract_text", title: L10n("toolbar.action.extract_text"),
                        action: #selector(btnOCRClicked))
        mainRowStack.addArrangedSubview(makeDivider(height: 18))

        addActionButton(icon: "arrow.up.and.down.square", tipKey: "toolbar.action.scroll_capture", action: #selector(btnScrollCaptureClicked))
        addActionButton(icon: "pin", tipKey: "toolbar.action.pin", keycap: "F3", action: #selector(btnPinClicked))
        addActionButton(icon: "square.and.arrow.down", tipKey: "toolbar.action.save", keycap: "⌘S", action: #selector(btnSaveClicked))
        mainRowStack.addArrangedSubview(makeDivider(height: 18))

        // Leaving: cancel, or finish and copy.
        addActionButton(icon: "xmark", tipKey: "toolbar.action.cancel", keycap: "Esc", action: #selector(btnCloseClicked))
        addActionButton(icon: "checkmark", tipKey: "toolbar.action.copy", keycap: "↩", title: L10n("toolbar.action.done"),
                        style: .primary, action: #selector(btnCopyClicked))
    }
    
    // MARK: - UI Helpers
    
    private func makeDivider(height: CGFloat = 16) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        
        let line = NSView()
        line.translatesAutoresizingMaskIntoConstraints = false
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        line.layer?.cornerRadius = 0.5
        container.addSubview(line)
        
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 8),
            container.heightAnchor.constraint(equalToConstant: 24),
            line.widthAnchor.constraint(equalToConstant: 1.0),
            line.heightAnchor.constraint(equalToConstant: height),
            line.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            line.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        return container
    }
    
    private func addToolButton(_ tool: AnnotationToolType, icon: String, tipKey: String, keycap: String) {
        let btn = ToolbarIconButton(icon: icon, tipKey: tipKey, keycap: keycap, target: self, action: #selector(toolButtonClicked(_:)))
        toolButtons[tool] = btn
        mainRowStack.addArrangedSubview(btn)
    }
    
    private func addActionButton(icon: String, tipKey: String, keycap: String? = nil, title: String? = nil,
                                 style: ToolbarIconButton.Style = .plain, action: Selector) {
        let btn = ToolbarIconButton(icon: icon, tipKey: tipKey, keycap: keycap, title: title, style: style, target: self, action: action)
        mainRowStack.addArrangedSubview(btn)
    }
    
    // MARK: - Tool Selection & Sub-bubble Presentation
    
    public func selectTool(_ tool: AnnotationToolType?) {
        for (_, btn) in toolButtons {
            btn.isToolActive = false
        }
        
        selectedTool = tool
        
        guard let active = tool, let superview = self.superview else {
            secondaryBubble.hide()
            delegate?.toolbarDidSelectTool(nil)
            return
        }
        
        toolButtons[active]?.isToolActive = true
        secondaryBubble.show(for: active, underToolbar: self, isFlippedAbove: isFlippedAbove, in: superview)
        delegate?.toolbarDidSelectTool(active)
    }
    
    public func updateSubBubblePosition() {
        guard selectedTool != nil, let superview = self.superview else {
            return
        }
        secondaryBubble.updatePosition(underToolbar: self, isFlippedAbove: isFlippedAbove, in: superview)
    }
    
    // MARK: - Reflecting Vector Element Properties
    
    public func reflectElementProperties(_ elem: AnnotationElement?) {
        guard let elem = elem else {
            if selectedTool == nil {
                secondaryBubble.hide()
            }
            return
        }
        
        secondaryBubble.updateProperties(
            color: elem.strokeColor,
            width: elem.strokeWidth,
            fontSize: elem.fontSize,
            textStyle: elem.textStyleMode,
            mosaicSize: elem.mosaicBlockSize,
            counterStyle: elem.counterStyle
        )
        
        if let superview = self.superview {
            secondaryBubble.show(for: elem.type, underToolbar: self, isFlippedAbove: isFlippedAbove, in: superview)
        }
    }
    
    // MARK: - SecondaryPaletteDelegate Forwarding
    
    public func secondaryPaletteDidChangeColor(_ color: NSColor) {
        delegate?.toolbarDidChangeColor(color)
    }
    
    public func secondaryPaletteDidChangeStrokeWidth(_ width: CGFloat) {
        delegate?.toolbarDidChangeStrokeWidth(width)
    }
    
    public func secondaryPaletteDidChangeFontSize(_ size: CGFloat) {
        delegate?.toolbarDidChangeFontSize(size)
    }
    
    public func secondaryPaletteDidChangeTextStyle(_ style: TextStyleMode) {
        delegate?.toolbarDidChangeTextStyle(style)
        delegate?.toolbarDidChangeTextBackground(style)
    }
    
    public func secondaryPaletteDidChangeTextBackground(_ style: TextBackgroundStyle) {
        delegate?.toolbarDidChangeTextBackground(style)
    }
    
    public func secondaryPaletteDidChangeMosaicBlockSize(_ size: CGFloat) {
        delegate?.toolbarDidChangeMosaicBlockSize(size)
    }
    
    public func secondaryPaletteDidChangeCounterStyle(_ style: CounterStyle) {
        delegate?.toolbarDidChangeCounterStyle(style)
    }
    
    public func secondaryPaletteDidResetCounter() {
        delegate?.toolbarDidResetCounter()
    }
    
    // MARK: - Actions
    
    @objc private func toolButtonClicked(_ sender: ToolbarIconButton) {
        guard let (tool, _) = toolButtons.first(where: { $0.value == sender }) else { return }
        if selectedTool == tool {
            selectTool(nil)
        } else {
            selectTool(tool)
        }
    }
    
    @objc private func btnUndoClicked() { delegate?.toolbarDidClickUndo() }
    @objc private func btnRedoClicked() { delegate?.toolbarDidClickRedo() }
    @objc private func btnOCRClicked() { delegate?.toolbarDidClickOCR() }
    @objc private func btnTranslateClicked() { delegate?.toolbarDidClickTranslate() }
    @objc private func btnRecordGIFClicked() { delegate?.toolbarDidClickRecordGIF() }
    @objc private func btnScrollCaptureClicked() { delegate?.toolbarDidClickScrollCapture() }
    @objc private func btnPinClicked() { delegate?.toolbarDidClickPin() }
    @objc private func btnSaveClicked() { delegate?.toolbarDidClickSave() }
    @objc private func btnCloseClicked() { delegate?.toolbarDidClickClose() }
    @objc private func btnCopyClicked() { delegate?.toolbarDidClickCopy() }
}
