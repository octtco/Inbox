import AppKit

/// Tankobon Manga Manuscript visual tokens & slanted koma-wari (分镜) drawing helpers.
/// 1:1 native AppKit implementation of the approved Style B (黑白单行本原稿 + 平行斜切分镜 + 正圆网点纸).
enum TankobonPalette {
    static let desk = NSColor(calibratedRed: 0.914, green: 0.902, blue: 0.871, alpha: 1)      // #e9e6de
    static let paper = NSColor(calibratedRed: 0.980, green: 0.976, blue: 0.961, alpha: 1)     // #faf9f5
    static let surface = NSColor.white
    static let ink = NSColor(calibratedWhite: 0.067, alpha: 1)                                // #111111
    static let inkSoft = NSColor(calibratedWhite: 0.35, alpha: 1)                             // #595959
    static let hairline = NSColor(calibratedRed: 0.831, green: 0.820, blue: 0.788, alpha: 1)  // #d4d1c9
    static let rowDivider = NSColor(calibratedRed: 0.925, green: 0.918, blue: 0.894, alpha: 1) // #eceae4

    static func serifFont(size: CGFloat, bold: Bool = true) -> NSFont {
        if bold, let f = NSFont(name: "Hiragino Mincho ProN W6", size: size) { return f }
        if let f = NSFont(name: "Hiragino Mincho ProN W3", size: size) { return f }
        return .systemFont(ofSize: size, weight: bold ? .bold : .regular)
    }

    /// Perfectly circular 45-degree Ben-Day halftone screentone pattern (never stretched).
    static let dotScreentone: NSColor = {
        let size = NSSize(width: 6, height: 6)
        let img = NSImage(size: size, flipped: false) { _ in
            NSColor(calibratedWhite: 0.067, alpha: 0.20).setFill()
            NSBezierPath(ovalIn: NSRect(x: 0.65, y: 0.65, width: 1.7, height: 1.7)).fill()
            NSBezierPath(ovalIn: NSRect(x: 3.65, y: 3.65, width: 1.7, height: 1.7)).fill()
            return true
        }
        return NSColor(patternImage: img)
    }()

    /// Fine diagonal speedline pattern for active/running manga panels.
    static let speedlineTone: NSColor = {
        let size = NSSize(width: 12, height: 12)
        let img = NSImage(size: size, flipped: false) { _ in
            NSColor(calibratedWhite: 0.067, alpha: 0.055).setStroke()
            let path = NSBezierPath()
            path.lineWidth = 1.15
            path.move(to: NSPoint(x: -2, y: 12))
            path.line(to: NSPoint(x: 10, y: 0))
            path.move(to: NSPoint(x: 10, y: 12))
            path.line(to: NSPoint(x: 14, y: 8))
            path.stroke()
            return true
        }
        return NSColor(patternImage: img)
    }()
}

enum MangaKomaKind: Equatable {
    case wide
    case left
    case right
    case leftFlip
    case rightFlip
    case stack(index: Int, count: Int)
    case rect
}

enum MangaKomaTone: Equatable {
    case plain
    case dots
    case speedlines
}

/// Draws a pixel-accurate slanted manga panel with exact parallel diagonal gutters,
/// circular screentone fill, crisp ink stroke, and unclipped hard offset shadow when selected.
enum MangaKomaRenderer {
    static let horizontalSlant: CGFloat = 18
    static let parallelGutter: CGFloat = 11
    static let verticalStackDrop: CGFloat = 9
    static let shadowOffset: CGFloat = 3.5

    static func draw(
        in view: NSView,
        bounds: NSRect,
        kind: MangaKomaKind,
        tone: MangaKomaTone = .plain,
        selected: Bool = false,
        hovering: Bool = false,
        featured: Bool = false
    ) {
        // Reserve 4pt on right/bottom so the hard ink shadow is never clipped by view bounds
        let drawBounds = NSRect(
            x: bounds.minX,
            y: view.isFlipped ? bounds.minY : bounds.minY + 4,
            width: max(20, bounds.width - 4),
            height: max(20, bounds.height - 4)
        )
        let points = polygonPoints(in: drawBounds, kind: kind, isFlipped: view.isFlipped)
        guard points.count == 4 else { return }

        let mainPath = path(from: points)

        if selected {
            let dy: CGFloat = view.isFlipped ? shadowOffset : -shadowOffset
            let shadowPts = points.map { NSPoint(x: $0.x + shadowOffset, y: $0.y + dy) }
            TankobonPalette.ink.setFill()
            path(from: shadowPts).fill()
        }

        TankobonPalette.surface.setFill()
        mainPath.fill()

        if tone != .plain {
            NSGraphicsContext.saveGraphicsState()
            mainPath.addClip()
            switch tone {
            case .dots: TankobonPalette.dotScreentone.setFill()
            case .speedlines: TankobonPalette.speedlineTone.setFill()
            case .plain: break
            }
            drawBounds.fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        TankobonPalette.ink.setStroke()
        mainPath.lineWidth = selected ? 2.6 : (hovering || featured ? 2.2 : 1.85)
        mainPath.lineJoinStyle = .miter
        mainPath.stroke()
    }

    private static func path(from points: [NSPoint]) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: points[0])
        for pt in points.dropFirst() { p.line(to: pt) }
        p.close()
        return p
    }

    private static func polygonPoints(in bounds: NSRect, kind: MangaKomaKind, isFlipped: Bool) -> [NSPoint] {
        let w = bounds.width
        let h = bounds.height
        let pad: CGFloat = 1.5
        let S = horizontalSlant
        let halfG = parallelGutter / 2

        var pts: [NSPoint]
        switch kind {
        case .wide:
            pts = [
                NSPoint(x: pad, y: pad),
                NSPoint(x: w - pad, y: pad),
                NSPoint(x: w - pad, y: h - 12),
                NSPoint(x: pad, y: h - pad),
            ]
        case .left:
            pts = [
                NSPoint(x: pad, y: pad),
                NSPoint(x: w - halfG, y: pad),
                NSPoint(x: w - halfG - S, y: h - pad),
                NSPoint(x: pad, y: h - pad),
            ]
        case .right:
            pts = [
                NSPoint(x: S + halfG, y: pad),
                NSPoint(x: w - pad, y: pad),
                NSPoint(x: w - pad, y: h - pad),
                NSPoint(x: halfG, y: h - pad),
            ]
        case .leftFlip:
            pts = [
                NSPoint(x: pad, y: pad),
                NSPoint(x: w - halfG - S, y: pad),
                NSPoint(x: w - halfG, y: h - pad),
                NSPoint(x: pad, y: h - pad),
            ]
        case .rightFlip:
            pts = [
                NSPoint(x: halfG, y: pad),
                NSPoint(x: w - pad, y: pad),
                NSPoint(x: w - pad, y: h - pad),
                NSPoint(x: S + halfG, y: h - pad),
            ]
        case let .stack(index, count):
            let V = verticalStackDrop
            let topFlat = index == 0 || count <= 1
            let botFlat = index == count - 1 || count <= 1
            let topLeft = topFlat ? pad : (index % 2 == 1 ? pad : V + pad)
            let topRight = topFlat ? pad : (index % 2 == 1 ? V + pad : pad)
            let botLeft = botFlat ? h - pad : (index % 2 == 0 ? h - V - pad : h - pad)
            let botRight = botFlat ? h - pad : (index % 2 == 0 ? h - pad : h - V - pad)
            pts = [
                NSPoint(x: pad, y: topLeft),
                NSPoint(x: w - pad, y: topRight),
                NSPoint(x: w - pad, y: botRight),
                NSPoint(x: pad, y: botLeft),
            ]
        case .rect:
            pts = [
                NSPoint(x: pad, y: pad),
                NSPoint(x: w - pad, y: pad),
                NSPoint(x: w - pad, y: h - pad),
                NSPoint(x: pad, y: h - pad),
            ]
        }

        if !isFlipped {
            pts = pts.map { NSPoint(x: bounds.minX + $0.x, y: bounds.maxY - $0.y) }
        } else {
            pts = pts.map { NSPoint(x: bounds.minX + $0.x, y: bounds.minY + $0.y) }
        }
        return pts
    }
}

/// Crisp solid ink divider line (2pt / 1.5pt) matching manga page frame lines.
final class MangaInkRule: NSView {
    private let color: NSColor
    init(_ color: NSColor = TankobonPalette.ink) {
        self.color = color
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// Draggable NSSplitView whose 2pt divider IS the crisp black manga ink line.
final class MangaSplitView: NSSplitView {
    override var dividerThickness: CGFloat { 2 }
    override var dividerColor: NSColor { TankobonPalette.ink }
}

/// Outer Japanese manga manuscript sheet (漫画原稿用紙) with corner crop marks (トンボ),
/// crisp 2pt inner page frame (内枠), and folio footer.
final class MangaManuscriptSheetView: NSView {
    let pageContainer = NSView()
    private let pageInsets = NSEdgeInsets(top: 16, left: 20, bottom: 24, right: 20)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        pageContainer.wantsLayer = true
        pageContainer.layer?.backgroundColor = TankobonPalette.paper.cgColor
        pageContainer.layer?.borderColor = TankobonPalette.ink.cgColor
        pageContainer.layer?.borderWidth = 2.0
        addSubview(pageContainer)
        pageContainer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pageContainer.topAnchor.constraint(equalTo: topAnchor, constant: pageInsets.top),
            pageContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pageInsets.left),
            pageContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pageInsets.right),
            pageContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pageInsets.bottom),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        TankobonPalette.paper.setFill()
        bounds.fill()

        TankobonPalette.hairline.setStroke()
        let outer = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        outer.lineWidth = 1
        outer.stroke()

        // Corner registration crop marks (トンボ)
        TankobonPalette.ink.withAlphaComponent(0.45).setStroke()
        let mark = NSBezierPath()
        mark.lineWidth = 1.0
        let mx: CGFloat = 10
        let my: CGFloat = 9
        let l: CGFloat = 11

        mark.move(to: NSPoint(x: mx, y: bounds.maxY - my - l))
        mark.line(to: NSPoint(x: mx + l, y: bounds.maxY - my - l))
        mark.line(to: NSPoint(x: mx + l, y: bounds.maxY - my))

        mark.move(to: NSPoint(x: bounds.maxX - mx, y: bounds.maxY - my - l))
        mark.line(to: NSPoint(x: bounds.maxX - mx - l, y: bounds.maxY - my - l))
        mark.line(to: NSPoint(x: bounds.maxX - mx - l, y: bounds.maxY - my))

        mark.move(to: NSPoint(x: mx, y: my + l))
        mark.line(to: NSPoint(x: mx + l, y: my + l))
        mark.line(to: NSPoint(x: mx + l, y: my))

        mark.move(to: NSPoint(x: bounds.maxX - mx, y: my + l))
        mark.line(to: NSPoint(x: bounds.maxX - mx - l, y: my + l))
        mark.line(to: NSPoint(x: bounds.maxX - mx - l, y: my))
        mark.stroke()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: TankobonPalette.serifFont(size: 9.5, bold: false),
            .foregroundColor: TankobonPalette.inkSoft,
        ]
        ("知悉中心 · 漫画原稿用紙 B4" as NSString).draw(at: NSPoint(x: pageInsets.left + 2, y: 6), withAttributes: attrs)
        let folio = "P.014" as NSString
        let fw = folio.size(withAttributes: attrs).width
        folio.draw(at: NSPoint(x: bounds.maxX - pageInsets.right - fw - 2, y: 6), withAttributes: attrs)
    }
}

/// Square 20x20 manga checkbox button matching demo-tankobon.html.
final class MangaCheckboxButton: NSButton {
    var isChecked: Bool = false { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        (isChecked ? TankobonPalette.ink : TankobonPalette.surface).setFill()
        NSBezierPath(rect: r).fill()

        TankobonPalette.ink.setStroke()
        let border = NSBezierPath(rect: r)
        border.lineWidth = 1.8
        border.stroke()

        if isChecked {
            NSColor.white.setStroke()
            let tick = NSBezierPath()
            tick.lineWidth = 2.4
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            let w = bounds.width, h = bounds.height
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: w * x, y: isFlipped ? h * (1 - y) : h * y) }
            tick.move(to: p(0.22, 0.48))
            tick.line(to: p(0.43, 0.27))
            tick.line(to: p(0.80, 0.72))
            tick.stroke()
        }
    }
}

/// Crisp monochrome mini progress bar for active/running manga panels.
final class MangaMiniProgressBar: NSView {
    var progress: CGFloat = 0 { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.75, dy: 0.75)
        TankobonPalette.paper.setFill()
        NSBezierPath(rect: r).fill()

        let pct = min(1, max(0, progress))
        let fillW = r.width * pct
        if fillW > 0 {
            TankobonPalette.ink.setFill()
            NSBezierPath(rect: NSRect(x: r.minX, y: r.minY, width: fillW, height: r.height)).fill()
        }

        TankobonPalette.ink.setStroke()
        let border = NSBezierPath(rect: r)
        border.lineWidth = 1.5
        border.stroke()
    }
}

/// Right-pane detail header box: warm paper fill, 1.8pt ink border, 5pt bold left ink bar, corner slash.
final class MangaDetailHeaderBox: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        TankobonPalette.paper.setFill()
        NSBezierPath(rect: r).fill()

        // Bold 5pt left ink bar
        TankobonPalette.ink.setFill()
        NSBezierPath(rect: NSRect(x: r.minX, y: r.minY, width: 5, height: r.height)).fill()

        // Subtle bottom-right diagonal corner slash
        let tri = NSBezierPath()
        let c: CGFloat = 18
        if isFlipped {
            tri.move(to: NSPoint(x: r.maxX - c, y: r.maxY))
            tri.line(to: NSPoint(x: r.maxX, y: r.maxY - c))
            tri.line(to: NSPoint(x: r.maxX, y: r.maxY))
        } else {
            tri.move(to: NSPoint(x: r.maxX - c, y: r.minY))
            tri.line(to: NSPoint(x: r.maxX, y: r.minY + c))
            tri.line(to: NSPoint(x: r.maxX, y: r.minY))
        }
        tri.close()
        TankobonPalette.ink.withAlphaComponent(0.14).setFill()
        tri.fill()

        TankobonPalette.ink.setStroke()
        let border = NSBezierPath(rect: r)
        border.lineWidth = 1.8
        border.stroke()
    }
}

/// Crisp bordered meta cell for 安排日期 / 截止日期.
final class MangaMetaCellBox: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.75, dy: 0.75)
        TankobonPalette.paper.setFill()
        NSBezierPath(rect: r).fill()
        TankobonPalette.ink.setStroke()
        let b = NSBezierPath(rect: r)
        b.lineWidth = 1.5
        b.stroke()
    }
}

/// Double-bordered manga monologue caption box (モノローグ枠) for detail sections.
final class MangaCaptionBoxView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let outer = bounds.insetBy(dx: 1, dy: 1)
        TankobonPalette.surface.setFill()
        NSBezierPath(rect: outer).fill()

        TankobonPalette.ink.setStroke()
        let border = NSBezierPath(rect: outer)
        border.lineWidth = 1.6
        border.stroke()

        let inner = outer.insetBy(dx: 3.5, dy: 3.5)
        if inner.width > 8 && inner.height > 8 {
            let innerPath = NSBezierPath(rect: inner)
            innerPath.lineWidth = 0.8
            TankobonPalette.ink.withAlphaComponent(0.45).setStroke()
            innerPath.stroke()
        }
    }
}

// MARK: - Manga floating panel (replaces NSMenu / NSPopover chrome)

/// Panel frame: crisp ink border with a hard offset shadow (no system rounded bubble).
final class MangaPanelFrameView: NSView {
    static let shadow: CGFloat = 5
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let s = Self.shadow
        let card = NSRect(x: 1, y: 1, width: bounds.width - s - 2, height: bounds.height - s - 2)
        TankobonPalette.ink.setFill()
        NSBezierPath(rect: card.offsetBy(dx: s, dy: s)).fill()
        TankobonPalette.surface.setFill()
        NSBezierPath(rect: card).fill()
        TankobonPalette.ink.setStroke()
        let b = NSBezierPath(rect: card)
        b.lineWidth = 2
        b.stroke()
    }
}

/// One row inside a manga menu: plain paper at rest, inverts to solid ink on hover.
final class MangaMenuButton: NSButton {
    private var hovering = false { didSet { needsDisplay = true } }
    var showsDivider = true

    convenience init(title: String, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.title = title; self.target = target; self.action = action
        isBordered = false
        font = .systemFont(ofSize: 12.5, weight: .semibold)
        setButtonType(.momentaryChange)
    }
    override var intrinsicContentSize: NSSize { NSSize(width: 168, height: 32) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { if isEnabled { hovering = true } }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func draw(_ dirtyRect: NSRect) {
        if hovering && isEnabled {
            TankobonPalette.ink.setFill()
            NSBezierPath(rect: bounds).fill()
        }
        let color: NSColor = !isEnabled ? TankobonPalette.inkSoft.withAlphaComponent(0.5) : (hovering ? .white : TankobonPalette.ink)
        let text = NSAttributedString(string: title, attributes: [.font: font ?? .systemFont(ofSize: 12.5), .foregroundColor: color])
        let sz = text.size()
        text.draw(at: NSPoint(x: 14, y: (bounds.height - sz.height) / 2))
        if hovering && isEnabled {
            let arrow = NSAttributedString(string: "→", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: NSColor.white])
            arrow.draw(at: NSPoint(x: bounds.width - 24, y: (bounds.height - arrow.size().height) / 2))
        }
        if showsDivider && !hovering {
            TankobonPalette.rowDivider.setFill()
            NSBezierPath(rect: NSRect(x: 10, y: isFlipped ? bounds.height - 1 : 0, width: bounds.width - 20, height: 1)).fill()
        }
    }
}

/// Borderless floating panel anchored to a control; closes when it loses focus or Esc is pressed.
final class MangaFloatingPanel: NSPanel {
    enum Edge { case below, right }
    private static var current: MangaFloatingPanel?

    override var canBecomeKey: Bool { true }
    override func resignKey() { super.resignKey(); dismiss() }
    override func cancelOperation(_ sender: Any?) { dismiss() }

    func dismiss() {
        guard isVisible else { return }
        parent?.removeChildWindow(self)
        orderOut(nil)
        if Self.current === self { Self.current = nil }
    }

    static func closeCurrent() { current?.dismiss() }

    /// Shows `content` inside a manga frame next to `anchor`. `content` should use Auto Layout.
    @discardableResult
    static func show(_ content: NSView, anchoredTo anchor: NSView, edge: Edge = .below) -> MangaFloatingPanel? {
        closeCurrent()
        guard let parent = anchor.window else { return nil }
        let frameView = MangaPanelFrameView()
        frameView.wantsLayer = true
        frameView.addSubview(content); content.translatesAutoresizingMaskIntoConstraints = false
        let s = MangaPanelFrameView.shadow
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: frameView.topAnchor, constant: 3),
            content.leadingAnchor.constraint(equalTo: frameView.leadingAnchor, constant: 3),
            content.trailingAnchor.constraint(equalTo: frameView.trailingAnchor, constant: -(s + 3)),
            content.bottomAnchor.constraint(equalTo: frameView.bottomAnchor, constant: -(s + 3)),
        ])
        let size = frameView.fittingSize
        let anchorRect = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        var origin: NSPoint
        switch edge {
        case .below: origin = NSPoint(x: anchorRect.minX, y: anchorRect.minY - size.height - 6)
        case .right: origin = NSPoint(x: anchorRect.maxX + 10, y: anchorRect.midY - size.height + 20)
        }
        if let screen = parent.screen?.visibleFrame {
            origin.x = min(max(screen.minX + 4, origin.x), screen.maxX - size.width - 4)
            origin.y = max(screen.minY + 4, origin.y)
        }
        let panel = MangaFloatingPanel(contentRect: NSRect(origin: origin, size: size),
                                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.contentView = frameView
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        current = panel
        SakugaFX.shared.appear(frameView)
        return panel
    }
}

// MARK: - Manga modal card (replaces NSAlert sheets)

/// In-window modal: dim backdrop + ink card with title, message, a text field and two actions.
@MainActor
final class MangaModal: NSObject, NSTextFieldDelegate {
    private static var current: MangaModal?
    private let backdrop = MangaModalBackdrop()
    private let card = MangaPanelFrameView()
    private let field = NSTextField()
    private let onConfirm: (String) -> Void
    private weak var confirmButton: NSButton?

    private init(onConfirm: @escaping (String) -> Void) { self.onConfirm = onConfirm }

    static func present(in window: NSWindow, title: String, message: String, placeholder: String,
                        confirmTitle: String = "创建", cancelTitle: String = "取消",
                        makeButton: (String, Bool) -> NSButton,
                        onConfirm: @escaping (String) -> Void) {
        current?.close()
        guard let host = window.contentView else { return }
        let modal = MangaModal(onConfirm: onConfirm)
        current = modal
        modal.build(in: host, title: title, message: message, placeholder: placeholder,
                    confirm: makeButton(confirmTitle, true), cancel: makeButton(cancelTitle, false))
    }

    private func build(in host: NSView, title: String, message: String, placeholder: String, confirm: NSButton, cancel: NSButton) {
        backdrop.onClick = { [weak self] in self?.close() }
        host.addSubview(backdrop, positioned: .above, relativeTo: nil)
        backdrop.frame = host.bounds
        backdrop.autoresizingMask = [.width, .height]

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = TankobonPalette.serifFont(size: 18, bold: true)
        titleLabel.textColor = TankobonPalette.ink
        let rule = MangaInkRule()
        let messageLabel = NSTextField(wrappingLabelWithString: message)
        messageLabel.font = .systemFont(ofSize: 12)
        messageLabel.textColor = TankobonPalette.inkSoft

        let fieldBox = NSView()
        fieldBox.wantsLayer = true
        fieldBox.layer?.borderColor = TankobonPalette.ink.cgColor
        fieldBox.layer?.borderWidth = 1.5
        fieldBox.layer?.backgroundColor = TankobonPalette.paper.cgColor
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: 14, weight: .medium)
        field.placeholderString = placeholder
        field.delegate = self
        field.target = self; field.action = #selector(confirmPressed)
        fieldBox.addSubview(field); field.translatesAutoresizingMaskIntoConstraints = false

        confirm.target = self; confirm.action = #selector(confirmPressed)
        cancel.target = self; cancel.action = #selector(cancelPressed)
        confirmButton = confirm
        let buttons = NSStackView(views: [confirm, cancel]); buttons.spacing = 8

        let stack = NSStackView(views: [titleLabel, rule, messageLabel, fieldBox, buttons])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.setCustomSpacing(8, after: titleLabel)
        card.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(card, positioned: .above, relativeTo: nil)
        card.translatesAutoresizingMaskIntoConstraints = false
        let s = MangaPanelFrameView.shadow
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: host.centerYAnchor, constant: -40),
            card.widthAnchor.constraint(equalToConstant: 420),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -(22 + s)),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -(20 + s)),
            rule.widthAnchor.constraint(equalTo: stack.widthAnchor), rule.heightAnchor.constraint(equalToConstant: 2),
            messageLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            fieldBox.widthAnchor.constraint(equalTo: stack.widthAnchor), fieldBox.heightAnchor.constraint(equalToConstant: 38),
            field.leadingAnchor.constraint(equalTo: fieldBox.leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: fieldBox.trailingAnchor, constant: -12),
            field.centerYAnchor.constraint(equalTo: fieldBox.centerYAnchor),
        ])
        host.layoutSubtreeIfNeeded()
        card.wantsLayer = true
        backdrop.alphaValue = 0
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; backdrop.animator().alphaValue = 1 }
        SakugaFX.shared.cardPop(on: card)
        card.window?.makeFirstResponder(field)
    }

    @objc private func confirmPressed() {
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            SakugaFX.shared.halt(on: field.superview ?? field)   // shake "no" when empty
            return
        }
        if let confirmButton { SakugaFX.shared.buttonImpact(on: confirmButton) }
        let done = onConfirm
        close()
        done(text)
    }

    @objc private func cancelPressed() {
        close()
    }

    func controlTextDidChange(_ obj: Notification) { SakugaFX.shared.inputDust(on: field) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
        return false
    }

    private func close() {
        let card = self.card, backdrop = self.backdrop
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            card.animator().alphaValue = 0
            backdrop.animator().alphaValue = 0
        }, completionHandler: {
            card.removeFromSuperview(); backdrop.removeFromSuperview()
        })
        if MangaModal.current === self { MangaModal.current = nil }
    }
}

private final class MangaModalBackdrop: NSView {
    var onClick: (() -> Void)?
    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.07, alpha: 0.32).setFill()
        bounds.fill()
    }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) { onClick?() }
}
