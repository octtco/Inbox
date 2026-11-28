import AppKit
import QuartzCore

/// Pure-graphic monochrome Sakuga VFX overlay engine for ZhixiCenter.
///
/// - Press feel: a window-wide mouse monitor squashes any button / segment / card the instant the
///   mouse goes down (like sakuga-vfx `pointerdown`) and springs it back with overshoot on release,
///   so every control feels bouncy even before its action runs.
/// - Latency: effects are drawn on the very same runloop turn they are triggered, then driven by the
///   view's display link (no Timer + Task hop), redrawing only the dirty area around live effects.
/// - Position: effects resolve the exact sub-control under the cursor (e.g. the clicked segment of a
///   segmented bar) and the real text caret for typing dust.
@MainActor
final class SakugaFX {
    static let shared = SakugaFX()

    private var pressMonitor: Any?
    private weak var pressedView: NSView?
    private var impactedAt: [ObjectIdentifier: CFTimeInterval] = [:]
    private var lastTypeAt: CFTimeInterval = 0
    private var typingHeat: CGFloat = 0
    private var lastTypeLength = 0
    private var overlayWindows: [ObjectIdentifier: SakugaOverlayWindow] = [:]

    private init() {}

    // MARK: - Install

    /// Installs the global press/release squash once. Safe to call repeatedly.
    func install() {
        guard pressMonitor == nil else { return }
        pressMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.handleMouseDown(event) }
            return event
        }
    }

    private func handleMouseDown(_ event: NSEvent) {
        guard let window = event.window, let content = window.contentView,
              let hit = content.hitTest(content.convert(event.locationInWindow, from: nil)),
              let target = pressable(from: hit) else { return }
        let mild = target is NSTableRowView || target.superview is NSCollectionView
        press(target, mild: mild)
        if let overlay = overlay(for: target), !mild {
            let r = rect(of: target, in: overlay)
            overlay.emit(around: r) {
                overlay.addTicks(at: CGPoint(x: r.midX, y: r.minY - 4), dir: -.pi / 2, count: 3, r: 2, len: 9, fan: 0.5, life: 0.22)
            }
        }
        // NSButton tracks the mouse in a nested loop (event-tracking mode). A block scheduled for the
        // default mode runs right after the mouse is released and the action has fired.
        RunLoop.main.perform(inModes: [.default]) { [weak self, weak target] in
            MainActor.assumeIsolated {
                guard let self, let target else { return }
                self.release(target, mild: mild)
            }
        }
    }

    private func pressable(from view: NSView) -> NSView? {
        var v: NSView? = view
        while let cur = v {
            if cur is NSTextView || cur is NSTextField && (cur as? NSTextField)?.isEditable == true { return nil }
            if let control = cur as? NSControl, cur is NSButton || cur is NSPopUpButton || cur is NSSegmentedControl {
                return control.isEnabled ? control : nil
            }
            if cur is NSTableRowView { return cur }
            if cur.superview is NSCollectionView { return cur }
            v = cur.superview
        }
        return nil
    }

    // MARK: - Public Component Reactions (Pure Graphic, No Text SFX)

    func buttonDown(on view: NSView) {
        press(view, mild: false)
    }

    func buttonImpact(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        let center = CGPoint(x: r.midX, y: r.midY)
        spring(target, from: (1.2, 0.82, -3.5), damping: 11)
        flashInvert(target, duration: 0.09)

        overlay.emit(around: r) {
            overlay.addBurst(at: center, r: min(60, max(40, r.width * 0.42)), spikes: 13, life: 0.30, behind: r)
            overlay.addShards(at: center, count: 8, speed: 185, size: 5.6, life: 0.62)
            for (dx, dy) in [(-1.0, -0.5), (1.0, -0.85), (-1.0, 0.8), (1.0, 0.85)] as [(CGFloat, CGFloat)] {
                overlay.addPuff(at: CGPoint(x: center.x + dx * (r.width / 2 + 3), y: center.y + dy * 12),
                                count: 4, size: CGFloat.random(in: 6.5...9.5), vx: dx * 32, vy: dy * 18 - 5,
                                life: Double.random(in: 0.45...0.62))
            }
        }
        overlay.schedule(after: 0.13) { [weak overlay] in
            guard let overlay else { return }
            overlay.emit(around: r.insetBy(dx: -20, dy: -40)) {
                overlay.addDonut(at: CGPoint(x: center.x + 8, y: r.minY - 10), r: 11, vx: 18, vy: -28, life: 0.62)
            }
        }
    }

    func buttonSecondary(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        spring(target, from: (1.1, 0.86, 0), damping: 12)
        flashInvert(target, duration: 0.07)
        overlay.emit(around: r) {
            overlay.addTicks(at: CGPoint(x: r.maxX - 3, y: r.minY - 2), dir: -0.95, count: 3, r: 3, len: 11, fan: 0.4, life: 0.3)
        }
    }

    func tabLand(on view: NSView, direction: CGFloat = 1) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        spring(target, from: (1.14, 0.86, 0), damping: 12)
        let edgeX = direction > 0 ? r.minX - 3 : r.maxX + 3
        overlay.emit(around: r) {
            overlay.addTicks(at: CGPoint(x: r.midX, y: r.minY - 3), dir: -.pi / 2, count: 3, r: 2, len: 9, fan: 0.45, life: 0.28)
            overlay.addPuff(at: CGPoint(x: edgeX, y: r.midY), count: 4, size: 6.5, vx: -direction * 26, vy: -8, life: 0.42)
            overlay.addLines(at: CGPoint(x: direction > 0 ? r.minX - 8 : r.maxX + 8, y: r.midY), count: 3,
                             dir: direction > 0 ? 0 : .pi, len: 16, spread: 10, life: 0.22)
        }
    }

    func checkBurst(on view: NSView, checked: Bool = true) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        let center = CGPoint(x: r.midX, y: r.midY)
        if checked {
            spring(target, from: (1.22, 0.8, 0), damping: 10)
            flashInvert(target, duration: 0.08)
            overlay.emit(around: r) {
                overlay.addSlash(at: center, r: max(14, min(22, r.height * 0.9)), life: 0.3)
                overlay.addShards(at: center, count: 7, speed: 150, size: 5, life: 0.55)
                overlay.addKira(at: CGPoint(x: r.maxX + 4, y: r.minY - 3), r: 11, life: 0.42)
            }
        } else {
            spring(target, from: (0.9, 1.08, 0), damping: 13)
            overlay.emit(around: r) {
                overlay.addPuff(at: center, count: 4, size: 7, vx: 0, vy: -12, life: 0.42)
            }
        }
    }

    func toggleSplash(on view: NSView, isOn: Bool) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        let sx = isOn ? r.maxX - 8 : r.minX + 8
        spring(target, from: (1.12, 0.88, 0), damping: 12)
        overlay.emit(around: r) {
            overlay.addTicks(at: CGPoint(x: sx, y: r.midY), dir: isOn ? 0 : .pi, count: 4, r: 4, len: 11, fan: 0.48, life: 0.28)
            overlay.addPuff(at: CGPoint(x: sx, y: r.midY - 3), count: 4, size: 7, vx: isOn ? 24 : -24, vy: -14, life: 0.46)
        }
    }

    func panelFocus(on view: NSView) {
        guard let overlay = overlay(for: view) else { return }
        let r = rect(of: view, in: overlay)
        overlay.emit(around: r) {
            overlay.addTicks(at: CGPoint(x: r.maxX - 14, y: r.minY + 8), dir: -0.78, count: 3, r: 3, len: 11, fan: 0.42, life: 0.28)
            overlay.addLines(at: CGPoint(x: r.minX + 16, y: r.minY + 14), count: 3, dir: -0.25, len: 20, spread: 9, life: 0.2)
        }
    }

    func inputDust(on textField: NSTextField) {
        guard let overlay = overlay(for: textField), let fxWindow = overlay.window else { return }
        var caret: CGPoint
        if let editor = textField.currentEditor() as? NSTextView {
            let screenRect = editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil)
            let winRect = fxWindow.convertFromScreen(screenRect)
            let local = overlay.convert(winRect, from: nil)
            caret = CGPoint(x: local.maxX, y: local.maxY)
        } else {
            let r = rect(of: textField, in: overlay)
            caret = CGPoint(x: r.minX + 8, y: r.maxY - 3)
        }
        let fieldRect = rect(of: textField, in: overlay)
        caret.x = min(fieldRect.maxX - 4, max(fieldRect.minX + 4, caret.x))
        caret.y = fieldRect.maxY + 1   // tailpipe: puffs emerge cleanly from under the field's bottom edge
        // Typing fast builds up "throttle": longer, thicker exhaust and speed streaks behind the caret.
        let now = CACurrentMediaTime()
        typingHeat = now - lastTypeAt < 0.22 ? min(1, typingHeat + 0.25) : 0.2
        lastTypeAt = now
        let heat = typingHeat
        let deleting = (textField.stringValue.count < lastTypeLength)
        lastTypeLength = textField.stringValue.count
        let dir: CGFloat = deleting ? 1 : -1   // exhaust blows out behind the direction of travel
        overlay.emit(around: CGRect(origin: caret, size: .zero).insetBy(dx: -60, dy: -20)) {
            let puffs = 2 + Int(heat * 2)
            for i in 0..<puffs {
                overlay.addExhaust(at: CGPoint(x: caret.x + dir * CGFloat(i) * 3, y: caret.y + CGFloat.random(in: -1...3)),
                                   vx: dir * CGFloat.random(in: 26...42) * (1 + heat),
                                   vy: CGFloat.random(in: 3...9),
                                   from: 2, to: CGFloat.random(in: 4.5...6.5) + heat * 3,
                                   life: Double.random(in: 0.38...0.55) + Double(heat) * 0.15)
            }
            if heat > 0.4 {
                overlay.addLines(at: CGPoint(x: caret.x + dir * 4, y: caret.y + 7), count: 2 + Int(heat * 2),
                                 dir: deleting ? 0 : .pi, len: 14 + heat * 16, spread: 8, life: 0.2)
            }
        }
    }

    func popoverPop(on anchorView: NSView) {
        guard let overlay = overlay(for: anchorView) else { return }
        let r = rect(of: anchorView, in: overlay)
        spring(anchorView, from: (1.08, 0.9, 0), damping: 12)
        overlay.emit(around: r) {
            overlay.addPuff(at: CGPoint(x: r.maxX + 6, y: r.midY), count: 4, size: 7, vx: 16, vy: -8, life: 0.44)
            overlay.addTicks(at: CGPoint(x: r.maxX + 4, y: r.minY), dir: -0.6, count: 3, r: 3, len: 9, fan: 0.45, life: 0.28)
        }
    }

    func progressStep(on trackView: NSView, fraction: CGFloat) {
        guard let overlay = overlay(for: trackView) else { return }
        let r = rect(of: trackView, in: overlay)
        let tip = CGPoint(x: r.minX + r.width * min(0.98, max(0.06, fraction)), y: r.midY)
        overlay.emit(around: CGRect(origin: tip, size: .zero)) {
            overlay.addLines(at: CGPoint(x: tip.x - 10, y: tip.y), count: 3, dir: 0, len: 18, spread: 10, life: 0.24)
            overlay.addTicks(at: CGPoint(x: tip.x + 2, y: r.minY - 3), dir: -1.1, count: 3, r: 2, len: 9, fan: 0.42, life: 0.28)
            overlay.addPuff(at: CGPoint(x: tip.x - 4, y: tip.y - 2), count: 3, size: 5.5, vx: -18, vy: -12, life: 0.4)
        }
    }

    func progressComplete(on trackView: NSView) {
        guard let overlay = overlay(for: trackView) else { return }
        let r = rect(of: trackView, in: overlay)
        let tip = CGPoint(x: r.maxX - 4, y: r.midY)
        overlay.emit(around: CGRect(origin: tip, size: .zero)) {
            overlay.addBurst(at: tip, r: 28, spikes: 11, life: 0.32)
            overlay.addShards(at: tip, count: 6, speed: 135, size: 5, life: 0.56)
            overlay.addKira(at: CGPoint(x: tip.x + 8, y: tip.y - 12), r: 11, life: 0.42)
        }
    }

    // MARK: - Distinct reactions per action (so buttons don't all feel the same)

    /// 执行 / 启动：向前冲刺——按钮前倾，后方拖出速度线和尾气，前端楔形指向前方。
    func launch(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        spring(target, from: (1.16, 0.88, -4), damping: 10)
        flashInvert(target, duration: 0.07)
        overlay.emit(around: r) {
            overlay.addLines(at: CGPoint(x: r.minX - 6, y: r.midY), count: 5, dir: .pi, len: 30, spread: r.height * 0.9, life: 0.32)
            for i in 0..<3 {
                overlay.addExhaust(at: CGPoint(x: r.minX - 2, y: r.midY + CGFloat(i - 1) * 6),
                                   vx: -CGFloat.random(in: 40...64), vy: CGFloat.random(in: -10...2),
                                   from: 3, to: CGFloat.random(in: 8...11), life: Double.random(in: 0.5...0.7))
            }
            overlay.addTicks(at: CGPoint(x: r.maxX + 3, y: r.midY), dir: 0, count: 3, r: 3, len: 12, fan: 0.42, life: 0.3)
        }
    }

    /// 暂停：急刹——按钮竖向一顿，两侧抖动弧，底角扬起刹车尘，碎屑往下掉。
    func halt(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        spring(target, from: (0.86, 1.14, 0), damping: 9)
        overlay.emit(around: r) {
            overlay.addWobble(at: CGPoint(x: r.minX - 5, y: r.midY), dir: -1, r: 8, life: 0.3)
            overlay.addWobble(at: CGPoint(x: r.maxX + 5, y: r.midY), dir: 1, r: 8, life: 0.3)
            overlay.addPuff(at: CGPoint(x: r.minX + 4, y: r.maxY), count: 3, size: 6, vx: -22, vy: 2, life: 0.45)
            overlay.addPuff(at: CGPoint(x: r.maxX - 4, y: r.maxY), count: 3, size: 6, vx: 22, vy: 2, life: 0.45)
            overlay.addDirectedShards(at: CGPoint(x: r.midX, y: r.maxY), dir: .pi / 2, arc: 1.4, count: 5,
                                      speed: 60, size: 4.5, gravity: 420, life: 0.5)
        }
    }

    /// 采用更新：单选式“扇形楔 + 空心圈 + 闪光”。
    func approve(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        let c = CGPoint(x: r.midX, y: r.midY)
        spring(target, from: (1.18, 0.84, 0), damping: 10)
        flashInvert(target, duration: 0.08)
        overlay.emit(around: r) {
            overlay.addTicks(at: CGPoint(x: c.x, y: r.minY - 2), dir: -.pi / 2, count: 5, r: 4, len: 13, fan: 0.38, life: 0.34)
            overlay.addRing(at: CGPoint(x: r.maxX + 4, y: r.minY - 2), from: 3, to: 16, life: 0.45)
            overlay.addKira(at: CGPoint(x: r.minX - 4, y: r.minY), r: 10, life: 0.4)
            overlay.addPuff(at: CGPoint(x: r.minX, y: r.maxY), count: 3, size: 5.5, vx: -18, vy: 6, life: 0.4)
            overlay.addPuff(at: CGPoint(x: r.maxX, y: r.maxY), count: 3, size: 5.5, vx: 18, vy: 6, life: 0.4)
        }
    }

    /// 忽略 / 取消：泄气——轻轻一“噗”，碎屑往下掉落。
    func dismiss(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        spring(target, from: (0.92, 0.92, 2), damping: 14)
        overlay.emit(around: r) {
            overlay.addPuff(at: CGPoint(x: r.midX, y: r.minY + 2), count: 4, size: 7, vx: 0, vy: -10, life: 0.4)
            overlay.addDirectedShards(at: CGPoint(x: r.midX, y: r.maxY - 2), dir: .pi / 2, arc: 0.9, count: 4,
                                      speed: 40, size: 4, gravity: 380, life: 0.5)
        }
    }

    /// 还原：逆时针回卷的环绕箭头。
    func rewind(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        spring(target, from: (1.1, 0.9, 4), damping: 11)
        overlay.emit(around: r) { overlay.addOrbit(around: r, clockwise: false, turns: 0.9, life: 0.5) }
    }

    /// 刷新：顺时针环绕箭头 + 顶部楔形。
    func spin(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        spring(target, from: (1.1, 0.9, -6), damping: 10)
        overlay.emit(around: r) {
            overlay.addOrbit(around: r, clockwise: true, turns: 1.2, life: 0.55)
            overlay.addTicks(at: CGPoint(x: r.midX, y: r.minY - 6), dir: -.pi / 2, count: 3, r: 2, len: 8, fan: 0.5, life: 0.26)
        }
    }

    /// 全部已读：从左到右一串闪光扫过按钮。
    func sparkleSweep(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        spring(target, from: (1.14, 0.86, 0), damping: 11)
        for i in 0..<4 {
            let x = r.minX + r.width * (0.1 + CGFloat(i) * 0.27)
            let y = i.isMultiple(of: 2) ? r.minY - 3 : r.maxY + 3
            overlay.schedule(after: Double(i) * 0.05) { [weak overlay] in
                overlay?.emit(around: r) { overlay?.addKira(at: CGPoint(x: x, y: y), r: 8 + CGFloat(i), life: 0.36) }
            }
        }
    }

    /// 更多 / 弹出菜单：像气泡提示一样从按钮下方“噗”出。
    func menuPop(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        spring(target, from: (1.1, 0.88, 0), damping: 11)
        overlay.emit(around: r) {
            overlay.addPuff(at: CGPoint(x: r.minX - 2, y: r.maxY + 2), count: 3, size: 5.5, vx: -14, vy: 10, life: 0.4)
            overlay.addPuff(at: CGPoint(x: r.maxX + 2, y: r.maxY + 2), count: 3, size: 5.5, vx: 14, vy: 10, life: 0.4)
            overlay.addRing(at: CGPoint(x: r.midX, y: r.maxY + 4), from: 2, to: 12, life: 0.35, width: 2.4)
        }
    }

    /// 查看完整进度 / 打开原页面：月牙向前飞出，原地留下两团烟（滑块松手）。
    func forward(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        spring(target, from: (1.12, 0.9, -2), damping: 11)
        overlay.emit(around: r.insetBy(dx: -60, dy: 0)) {
            overlay.addCrescent(at: CGPoint(x: r.maxX + 2, y: r.midY), dir: -0.35, distance: 70, r: 9, life: 0.45)
            overlay.addLines(at: CGPoint(x: r.maxX + 4, y: r.midY), count: 3, dir: .pi - 0.35, len: 18, spread: 8, life: 0.24)
            overlay.addPuff(at: CGPoint(x: r.maxX - 4, y: r.maxY), count: 3, size: 5, vx: -10, vy: 4, life: 0.4)
        }
    }

    /// 选择日期：盖章——方框脉冲 + 底边扬起小石子。
    func stamp(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        spring(target, from: (0.9, 0.9, 0), damping: 10)
        overlay.emit(around: r) {
            overlay.addRectPulse(around: r, grow: 7, life: 0.38)
            overlay.addDirectedShards(at: CGPoint(x: r.midX, y: r.maxY), dir: -.pi / 2, arc: 1.6, count: 4,
                                      speed: 90, size: 3.5, gravity: 520, life: 0.45)
        }
    }

    /// 侧栏切换：从左侧抹过来的速度线，右侧落地一团烟。
    func navSmear(on view: NSView) {
        let target = resolve(view)
        guard let overlay = overlay(for: target) else { return }
        let r = rect(of: target, in: overlay)
        spring(target, from: (1.12, 0.9, 0), damping: 11)
        overlay.emit(around: r.insetBy(dx: -30, dy: 0)) {
            overlay.addLines(at: CGPoint(x: r.minX + 6, y: r.midY), count: 4, dir: 0, len: 22, spread: r.height * 0.7, life: 0.24)
            overlay.addPuff(at: CGPoint(x: r.maxX + 2, y: r.maxY - 4), count: 3, size: 5, vx: 12, vy: -4, life: 0.38)
        }
    }

    /// 自定义弹层出现：弹簧放大 + 两侧烟团。
    func cardPop(on view: NSView) {
        guard let overlay = overlay(for: view) else { return }
        let r = rect(of: view, in: overlay)
        spring(view, from: (0.9, 0.86, 0), damping: 12)
        overlay.emit(around: r) {
            overlay.addPuff(at: CGPoint(x: r.minX, y: r.maxY), count: 4, size: 9, vx: -26, vy: 6, life: 0.5)
            overlay.addPuff(at: CGPoint(x: r.maxX, y: r.maxY), count: 4, size: 9, vx: 26, vy: 6, life: 0.5)
            overlay.addTicks(at: CGPoint(x: r.maxX - 10, y: r.minY - 4), dir: -0.8, count: 3, r: 3, len: 12, fan: 0.42, life: 0.3)
        }
    }

    /// Public spring for views that appear (menus, panels).
    func appear(_ view: NSView) { spring(view, from: (0.94, 0.86, 0), damping: 13) }

    // MARK: - Targeting

    /// If the effect was triggered by a click inside `view`, return the deepest button under the cursor
    /// (e.g. the clicked segment rather than the whole segmented bar).
    private func resolve(_ view: NSView) -> NSView {
        guard let event = NSApp.currentEvent, event.window === view.window,
              [.leftMouseDown, .leftMouseUp].contains(event.type) else { return view }
        let p = view.convert(event.locationInWindow, from: nil)
        guard view.bounds.contains(p) else { return view }
        func deepest(_ v: NSView, _ pt: NSPoint) -> NSView? {
            for sub in v.subviews.reversed() where !sub.isHidden {
                let sp = sub.convert(pt, from: v)
                guard sub.bounds.contains(sp) else { continue }
                if let found = deepest(sub, sp) { return found }
                if sub is NSButton { return sub }
            }
            return nil
        }
        return deepest(view, p) ?? view
    }

    private func overlay(for view: NSView) -> SakugaOverlayView? {
        guard let parent = view.window else { return nil }
        let key = ObjectIdentifier(parent)
        if let existing = overlayWindows[key] {
            existing.syncFrame(to: parent)
            if existing.parent !== parent {
                parent.addChildWindow(existing, ordered: .above)
            }
            return existing.overlayView
        }
        let fxWindow = SakugaOverlayWindow(attachedTo: parent)
        overlayWindows[key] = fxWindow
        return fxWindow.overlayView
    }

    private func rect(of view: NSView, in overlay: SakugaOverlayView) -> CGRect {
        guard let srcWin = view.window, let dstWin = overlay.window else {
            return overlay.convert(view.bounds, from: view)
        }
        let winRect = view.convert(view.bounds, to: nil)
        let screenRect = srcWin.convertToScreen(winRect)
        let dstWinRect = dstWin.convertFromScreen(screenRect)
        return overlay.convert(dstWinRect, from: nil)
    }

    // MARK: - Squash & Stretch

    private func transform(for view: NSView, sx: CGFloat, sy: CGFloat, tiltDeg: CGFloat) -> CATransform3D {
        let c = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        var t = CATransform3DMakeTranslation(c.x, c.y, 0)
        if tiltDeg != 0 { t = CATransform3DRotate(t, tiltDeg * .pi / 180, 0, 0, 1) }
        t = CATransform3DScale(t, sx, sy, 1)
        return CATransform3DTranslate(t, -c.x, -c.y, 0)
    }

    /// Instant press-down squash that holds while the mouse is down.
    private func press(_ view: NSView, mild: Bool) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        pressedView = view
        let held = mild ? transform(for: view, sx: 0.985, sy: 0.97, tiltDeg: 0)
                        : transform(for: view, sx: 1.07, sy: 0.84, tiltDeg: 0)
        let anim = CABasicAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: layer.presentation()?.transform ?? CATransform3DIdentity)
        anim.toValue = NSValue(caTransform3D: held)
        anim.duration = 0.06
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        anim.fillMode = .forwards
        anim.isRemovedOnCompletion = false
        layer.removeAnimation(forKey: "sakuga-squash")
        layer.add(anim, forKey: "sakuga-press")
        CATransaction.flush()
    }

    /// Spring back from the pressed pose with overshoot (skipped if an impact already took over).
    private func release(_ view: NSView, mild: Bool) {
        guard let layer = view.layer, layer.animation(forKey: "sakuga-press") != nil else { return }
        let current = layer.presentation()?.transform ?? CATransform3DIdentity
        layer.removeAnimation(forKey: "sakuga-press")
        if let t = impactedAt[ObjectIdentifier(view)], CACurrentMediaTime() - t < 0.25 { return }
        let anim = CASpringAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: mild ? current : transform(for: view, sx: 0.95, sy: 1.1, tiltDeg: 0))
        anim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        anim.mass = 0.6
        anim.stiffness = 520
        anim.damping = mild ? 20 : 11
        anim.initialVelocity = mild ? 0 : 6
        anim.duration = anim.settlingDuration
        layer.add(anim, forKey: "sakuga-squash")
    }

    /// Big reaction spring used by impacts/tabs/checks. Takes over from a held press.
    private func spring(_ view: NSView, from pose: (CGFloat, CGFloat, CGFloat), damping: CGFloat) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        impactedAt[ObjectIdentifier(view)] = CACurrentMediaTime()
        layer.removeAnimation(forKey: "sakuga-press")
        let anim = CASpringAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: transform(for: view, sx: pose.0, sy: pose.1, tiltDeg: pose.2))
        anim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        anim.mass = 0.6
        anim.stiffness = 520
        anim.damping = damping
        anim.initialVelocity = 4
        anim.duration = anim.settlingDuration
        layer.add(anim, forKey: "sakuga-squash")
        CATransaction.flush()
    }

    /// One-frame ink inversion (sakuga impact frame).
    private func flashInvert(_ view: NSView, duration: TimeInterval) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let flash = CALayer()
        flash.frame = layer.bounds
        flash.backgroundColor = NSColor.black.cgColor
        flash.compositingFilter = "differenceBlendMode"
        layer.addSublayer(flash)
        CATransaction.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { flash.removeFromSuperlayer() }
    }
}

// MARK: - Full-Window Click-Through VFX Overlay Window & View

/// Transparent, click-through borderless child window pinned 1:1 over the parent window so
/// WindowServer always composites Sakuga VFX above every text field, field editor, scroll view,
/// collection view, and in-window modal.
@MainActor
private final class SakugaOverlayWindow: NSWindow {
    let overlayView: SakugaOverlayView
    private weak var hostWindow: NSWindow?
    private var observers: [NSObjectProtocol] = []

    init(attachedTo parent: NSWindow) {
        let view = SakugaOverlayView(frame: NSRect(origin: .zero, size: parent.frame.size))
        view.autoresizingMask = [.width, .height]
        self.overlayView = view
        self.hostWindow = parent
        super.init(contentRect: parent.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = parent.collectionBehavior
        contentView = view
        parent.addChildWindow(self, ordered: .above)

        let nc = NotificationCenter.default
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification] {
            observers.append(nc.addObserver(forName: name, object: parent, queue: .main) { [weak self, weak parent] _ in
                MainActor.assumeIsolated {
                    guard let self, let parent else { return }
                    self.syncFrame(to: parent)
                }
            })
        }
    }

    deinit {
        for obs in observers { NotificationCenter.default.removeObserver(obs) }
    }

    func syncFrame(to parent: NSWindow) {
        if frame != parent.frame {
            setFrame(parent.frame, display: false)
            overlayView.frame = NSRect(origin: .zero, size: parent.frame.size)
        }
    }
}

@MainActor
private final class SakugaOverlayView: NSView {
    private struct Particle {
        var age: Double = 0
        let life: Double
        let area: CGRect
        let draw: (CGContext, CGFloat, Double) -> Void
    }

    private struct ScheduledAction {
        var remaining: Double
        let action: () -> Void
    }

    private var particles: [Particle] = []
    private var scheduled: [ScheduledAction] = []
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var emitArea: CGRect = .null
    private var lastDirty: CGRect = .null

    private let inkColor = NSColor(calibratedWhite: 0.06, alpha: 1).cgColor
    private let paperColor = NSColor.white.cgColor
    private let shadeColor = NSColor(calibratedWhite: 0.82, alpha: 1).cgColor

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Emit effects around `rect`; effects are clipped/redrawn only within a generous margin of it.
    func emit(around rect: CGRect, _ body: () -> Void) {
        emitArea = rect.insetBy(dx: -150, dy: -150)
        body()
        emitArea = .null
        // Draw the first frame now, on the same runloop turn as the click.
        invalidateLive()
        displayIfNeeded()
        CATransaction.flush()
    }

    func schedule(after seconds: Double, action: @escaping () -> Void) {
        scheduled.append(ScheduledAction(remaining: seconds, action: action))
        ensureRunning()
    }

    private func add(life: Double, draw: @escaping (CGContext, CGFloat, Double) -> Void) {
        particles.append(Particle(life: life, area: emitArea.isNull ? bounds : emitArea, draw: draw))
        ensureRunning()
    }

    private func ensureRunning() {
        guard link == nil else { return }
        lastTick = CACurrentMediaTime()
        let l = displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ sender: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = min(0.034, max(0.001, now - lastTick))
        lastTick = now

        if !scheduled.isEmpty {
            var remainingActions: [ScheduledAction] = []
            var due: [() -> Void] = []
            for var item in scheduled {
                item.remaining -= dt
                if item.remaining <= 0 { due.append(item.action) } else { remainingActions.append(item) }
            }
            scheduled = remainingActions
            for fn in due { fn() }
        }

        for i in particles.indices { particles[i].age += dt }
        particles.removeAll { $0.age >= $0.life }
        invalidateLive()

        if particles.isEmpty && scheduled.isEmpty {
            link?.invalidate()
            link = nil
        }
    }

    private func invalidateLive() {
        let live = particles.reduce(CGRect.null) { $0.union($1.area) }
        let dirty = live.union(lastDirty)
        if !dirty.isNull { setNeedsDisplay(dirty.intersection(bounds)) }
        lastDirty = live
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, !particles.isEmpty else { return }
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        for p in particles where p.area.intersects(dirtyRect) {
            ctx.saveGState()
            let k = CGFloat(min(1, max(0, p.age / p.life)))
            p.draw(ctx, k, p.age)
            ctx.restoreGState()
        }
    }

    // MARK: - Easing

    private static func easeOut(_ k: CGFloat) -> CGFloat {
        let u = 1 - k
        return 1 - u * u * u
    }

    private static func easeIn(_ k: CGFloat) -> CGFloat {
        k * k * k
    }

    private static func easeOutBack(_ k: CGFloat) -> CGFloat {
        let c: CGFloat = 1.70158
        let u = k - 1
        return 1 + (c + 1) * u * u * u + c * u * u
    }

    // MARK: - Primitive Effects

    func addPuff(at origin: CGPoint, count: Int, size: CGFloat, vx: CGFloat, vy: CGFloat, life: Double) {
        struct Lobe { let a: CGFloat; let d: CGFloat; let r: CGFloat; let ph: CGFloat; let sp: CGFloat }
        var lobes: [Lobe] = [Lobe(a: 0, d: 0, r: size, ph: 0, sp: 1)]
        for i in 0..<count {
            let a = (CGFloat(i) / CGFloat(max(1, count))) * .pi * 2 + CGFloat.random(in: 0...0.6)
            lobes.append(Lobe(
                a: a,
                d: CGFloat.random(in: 0.25...0.9) * size,
                r: CGFloat.random(in: 0.55...1.0) * size,
                ph: CGFloat.random(in: 0...(.pi * 2)),
                sp: CGFloat.random(in: 0.6...1.3)
            ))
        }

        let ink = inkColor, paper = paperColor, shade = shadeColor
        add(life: life) { ctx, k, t in
            let grow = Self.easeOutBack(min(1, CGFloat(t / 0.20)))
            let die = 1 - Self.easeIn(max(0, min(1, (k - 0.52) / 0.48)))
            let px = origin.x + vx * Self.easeOut(k) * CGFloat(life)
            let py = origin.y + vy * Self.easeOut(k) * CGFloat(life)

            let union = CGMutablePath()
            var circles: [(CGPoint, CGFloat)] = []
            for l in lobes {
                let ang = l.a + CGFloat(t) * 0.9 * l.sp
                let dist = l.d * (0.5 + Self.easeOut(k) * 0.9)
                let cx = px + cos(ang) * dist
                let cy = py + sin(ang) * dist - Self.easeOut(k) * 4.5 * l.sp
                let rad = l.r * grow * die * (1 + sin(CGFloat(t) * 9 + l.ph) * 0.05)
                if rad > 0.4 {
                    union.addEllipse(in: CGRect(x: cx - rad, y: cy - rad, width: rad * 2, height: rad * 2))
                    circles.append((CGPoint(x: cx, y: cy), rad))
                }
            }
            guard !circles.isEmpty else { return }

            // Outer ink stroke
            ctx.saveGState()
            ctx.addPath(union)
            ctx.setLineWidth(2.8)
            ctx.setStrokeColor(ink)
            ctx.strokePath()
            ctx.restoreGState()

            // Clipped cel-shading: shade base + offset paper highlight
            ctx.saveGState()
            ctx.addPath(union)
            ctx.clip()
            ctx.setFillColor(shade)
            ctx.fill(CGRect(x: px - size * 4, y: py - size * 4, width: size * 8, height: size * 8))

            let r0 = circles[0].1
            ctx.saveGState()
            ctx.translateBy(x: r0 * 0.14, y: -r0 * 0.32)
            ctx.addPath(union)
            ctx.setFillColor(paper)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.restoreGState()
        }
    }

    func addBurst(at center: CGPoint, r: CGFloat, spikes: Int, life: Double, behind exclude: CGRect? = nil) {
        let count = spikes * 2
        let jitter: [CGFloat] = (0..<count).map { $0 % 2 == 1 ? CGFloat.random(in: 0.34...0.52) : CGFloat.random(in: 0.78...1.15) }
        let rot = CGFloat.random(in: 0...(.pi * 2))
        let pins: [(CGFloat, CGFloat, CGFloat)] = (0..<8).map { i in
            (CGFloat(i) / 8 * .pi * 2 + CGFloat.random(in: 0...0.45), CGFloat.random(in: 1.2...1.65), CGFloat.random(in: 0.025...0.048))
        }
        let ink = inkColor, paper = paperColor

        func makeStar(radius: CGFloat, turn: CGFloat, innerScale: CGFloat) -> CGPath {
            let path = CGMutablePath()
            for i in 0..<count {
                let a = rot + turn + (CGFloat(i) / CGFloat(count)) * .pi * 2
                let rad = radius * jitter[i] * (i % 2 == 1 ? innerScale : 1)
                let pt = CGPoint(x: center.x + cos(a) * rad, y: center.y + sin(a) * rad)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.closeSubpath()
            return path
        }

        add(life: life) { ctx, k, _ in
            let s = Self.easeOut(min(1, k / 0.22))
            let fade = 1 - Self.easeIn(max(0, min(1, (k - 0.35) / 0.65)))
            let R = r * (0.45 + 0.65 * s)
            ctx.setAlpha(fade)
            if let exclude {
                // Leave the button itself uncovered so the burst reads as exploding *behind* it.
                let clip = CGMutablePath()
                clip.addRect(CGRect(x: center.x - R * 2, y: center.y - R * 2, width: R * 4, height: R * 4))
                clip.addRect(exclude.insetBy(dx: -1, dy: -1))
                ctx.addPath(clip)
                ctx.clip(using: .evenOdd)
            }

            // Radial ink needles
            ctx.setFillColor(ink)
            for (ang, mult, w) in pins {
                let a = rot + ang
                let r0 = R * 0.55
                let r1 = R * mult * (0.7 + 0.4 * Self.easeOut(k))
                ctx.beginPath()
                ctx.move(to: CGPoint(x: center.x + cos(a - w) * r0, y: center.y + sin(a - w) * r0))
                ctx.addLine(to: CGPoint(x: center.x + cos(a) * r1, y: center.y + sin(a) * r1))
                ctx.addLine(to: CGPoint(x: center.x + cos(a + w) * r0, y: center.y + sin(a + w) * r0))
                ctx.closePath()
                ctx.fillPath()
            }

            let outer = makeStar(radius: R, turn: 0, innerScale: 0.9 + 0.1 * (1 - fade))
            ctx.addPath(outer)
            ctx.setFillColor(ink)
            ctx.fillPath()

            let core = makeStar(radius: R * 0.72, turn: 0.08, innerScale: 0.85)
            ctx.addPath(core)
            ctx.setFillColor(paper)
            ctx.fillPath()
            ctx.addPath(core)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(1.5)
            ctx.strokePath()
        }
    }

    func addTicks(at origin: CGPoint, dir: CGFloat, count: Int, r: CGFloat, len: CGFloat, fan: CGFloat, life: Double) {
        let ink = inkColor
        add(life: life) { ctx, k, _ in
            let slide = Self.easeOut(k)
            let shrink = 1 - Self.easeIn(max(0, min(1, (k - 0.35) / 0.65)))
            ctx.setFillColor(ink)
            for i in 0..<count {
                let a = dir + (CGFloat(i) - CGFloat(count - 1) / 2) * fan
                let d0 = r + slide * len * 0.55
                let d1 = d0 + len * shrink
                let w = 2.5 * shrink
                let nx = -sin(a) * w
                let ny = cos(a) * w
                ctx.beginPath()
                ctx.move(to: CGPoint(x: origin.x + cos(a) * d0, y: origin.y + sin(a) * d0))
                ctx.addLine(to: CGPoint(x: origin.x + cos(a) * d1 + nx, y: origin.y + sin(a) * d1 + ny))
                ctx.addLine(to: CGPoint(x: origin.x + cos(a) * d1 - nx, y: origin.y + sin(a) * d1 - ny))
                ctx.closePath()
                ctx.fillPath()
            }
        }
    }

    func addWobble(at origin: CGPoint, dir: CGFloat, r: CGFloat, life: Double) {
        let ink = inkColor
        add(life: life) { ctx, k, _ in
            let alpha = 1 - k
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(2.0 * alpha)
            let base: CGFloat = dir > 0 ? 0 : .pi
            let spread: CGFloat = 0.65
            for i in 0..<2 {
                let rr = r + CGFloat(i) * 4.5 + Self.easeOut(k) * 4.5
                ctx.beginPath()
                ctx.addArc(center: CGPoint(x: origin.x - dir * r * 0.5, y: origin.y), radius: rr, startAngle: base - spread, endAngle: base + spread, clockwise: false)
                ctx.strokePath()
            }
        }
    }

    func addShards(at origin: CGPoint, count: Int, speed: CGFloat, size: CGFloat, life: Double) {
        struct Shard { let vx: CGFloat; let vy: CGFloat; let sz: CGFloat; let rot: CGFloat; let vr: CGFloat; let solid: Bool }
        let items: [Shard] = (0..<count).map { _ in
            let a = CGFloat.random(in: 0...(.pi * 2))
            let sp = speed * CGFloat.random(in: 0.45...1.15)
            return Shard(
                vx: cos(a) * sp,
                vy: sin(a) * sp - CGFloat.random(in: 18...64),
                sz: size * CGFloat.random(in: 0.55...1.2),
                rot: CGFloat.random(in: 0...(.pi * 2)),
                vr: CGFloat.random(in: -9...9),
                solid: Bool.random()
            )
        }
        let ink = inkColor, paper = paperColor
        add(life: life) { ctx, k, t in
            let shrink = 1 - Self.easeIn(max(0, min(1, (k - 0.5) / 0.5)))
            let tf = CGFloat(t)
            for s in items {
                let px = origin.x + s.vx * tf * 0.85
                let py = origin.y + s.vy * tf * 0.85 + 0.5 * 300 * tf * tf
                let rad = s.sz * shrink
                if rad < 0.5 { continue }
                ctx.saveGState()
                ctx.translateBy(x: px, y: py)
                ctx.rotate(by: s.rot + s.vr * tf)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: 0, y: -rad))
                ctx.addLine(to: CGPoint(x: rad * 0.68, y: 0))
                ctx.addLine(to: CGPoint(x: 0, y: rad * 0.9))
                ctx.addLine(to: CGPoint(x: -rad * 0.6, y: rad * 0.15))
                ctx.closePath()
                ctx.setFillColor(s.solid ? ink : paper)
                ctx.fillPath()
                ctx.setStrokeColor(ink)
                ctx.setLineWidth(1.3)
                ctx.strokePath()
                ctx.restoreGState()
            }
        }
    }

    func addDonut(at origin: CGPoint, r: CGFloat, vx: CGFloat, vy: CGFloat, life: Double) {
        let ink = inkColor, paper = paperColor
        add(life: life) { ctx, k, _ in
            let px = origin.x + vx * Self.easeOut(k) * CGFloat(life)
            let py = origin.y + vy * Self.easeOut(k) * CGFloat(life)
            let rr = r * (0.45 + 0.7 * Self.easeOut(k))
            let fade = 1 - Self.easeIn(max(0, min(1, (k - 0.3) / 0.7)))
            ctx.saveGState()
            ctx.setAlpha(fade)
            ctx.translateBy(x: px, y: py)
            ctx.scaleBy(x: 1, y: 0.58)
            let rect = CGRect(x: -rr, y: -rr, width: rr * 2, height: rr * 2)
            ctx.setLineWidth(5.0 * fade + 1.2)
            ctx.setStrokeColor(ink)
            ctx.strokeEllipse(in: rect)
            ctx.setLineWidth(2.4 * fade)
            ctx.setStrokeColor(paper)
            ctx.strokeEllipse(in: rect)
            ctx.restoreGState()
        }
    }

    func addLines(at origin: CGPoint, count: Int, dir: CGFloat, len: CGFloat, spread: CGFloat, life: Double) {
        let items: [(CGFloat, CGFloat, CGFloat)] = (0..<count).map { i in
            let off = (CGFloat(i) - CGFloat(count - 1) / 2) * (spread / max(1, CGFloat(count - 1))) + CGFloat.random(in: -2...2)
            return (off, len * CGFloat.random(in: 0.7...1.25), CGFloat.random(in: -5...5))
        }
        let ink = inkColor
        add(life: life) { ctx, k, _ in
            let slide = Self.easeOut(k) * 16
            let fade = 1 - k
            ctx.saveGState()
            ctx.translateBy(x: origin.x, y: origin.y)
            ctx.rotate(by: dir)
            ctx.setStrokeColor(ink)
            ctx.setAlpha(fade)
            for (off, l, shift) in items {
                ctx.setLineWidth(2.0 * fade + 0.6)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: shift + slide, y: off))
                ctx.addLine(to: CGPoint(x: shift + slide - l * (0.5 + 0.5 * fade), y: off))
                ctx.strokePath()
            }
            ctx.restoreGState()
        }
    }

    func addSlash(at center: CGPoint, r: CGFloat, life: Double) {
        let ink = inkColor
        add(life: life) { ctx, k, _ in
            let a0 = -2.4 + Self.easeOut(k) * 2.8
            let span = 1.55 * (1 - k)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(3.8 * (1 - k) + 0.8)
            ctx.beginPath()
            ctx.addArc(center: center, radius: r * (0.8 + 0.32 * Self.easeOut(k)), startAngle: a0, endAngle: a0 + span, clockwise: false)
            ctx.strokePath()
            ctx.beginPath()
            ctx.addArc(center: center, radius: r * (0.9 + 0.32 * Self.easeOut(k)), startAngle: a0 + .pi, endAngle: a0 + .pi + span * 0.85, clockwise: false)
            ctx.strokePath()
        }
    }

    // MARK: - Extra primitives (variety)

    /// Cel-shaded exhaust puff: starts small at the caret and swells as it drifts away, like engine exhaust.
    func addExhaust(at origin: CGPoint, vx: CGFloat, vy: CGFloat, from s0: CGFloat, to s1: CGFloat, life: Double, outside exclude: CGRect? = nil) {
        let lobes: [(CGFloat, CGFloat, CGFloat)] = (0..<3).map { _ in
            (CGFloat.random(in: 0...(.pi * 2)), CGFloat.random(in: 0.3...0.75), CGFloat.random(in: 0.6...0.95))
        }
        let ink = inkColor, paper = paperColor, shade = shadeColor
        add(life: life) { ctx, k, _ in
            let travel = Self.easeOut(k)
            let p = CGPoint(x: origin.x + vx * travel, y: origin.y + vy * travel)
            let shrink = 1 - Self.easeIn(max(0, min(1, (k - 0.6) / 0.4)))
            let size = (s0 + (s1 - s0) * Self.easeOut(min(1, k / 0.7))) * shrink
            guard size > 0.4 else { return }
            if let exclude {
                let clip = CGMutablePath()
                clip.addRect(CGRect(x: p.x - 60, y: p.y - 60, width: 120, height: 120))
                clip.addRect(exclude)
                ctx.addPath(clip); ctx.clip(using: .evenOdd)
            }
            let union = CGMutablePath()
            union.addEllipse(in: CGRect(x: p.x - size, y: p.y - size, width: size * 2, height: size * 2))
            for (a, d, r) in lobes {
                let c = CGPoint(x: p.x + cos(a) * d * size, y: p.y + sin(a) * d * size)
                union.addEllipse(in: CGRect(x: c.x - r * size, y: c.y - r * size, width: r * size * 2, height: r * size * 2))
            }
            ctx.addPath(union); ctx.setLineWidth(2.2); ctx.setStrokeColor(ink); ctx.strokePath()
            ctx.saveGState()
            ctx.addPath(union); ctx.clip()
            ctx.setFillColor(shade); ctx.fill(CGRect(x: p.x - size * 3, y: p.y - size * 3, width: size * 6, height: size * 6))
            ctx.translateBy(x: size * 0.18, y: -size * 0.3)
            ctx.addPath(union); ctx.setFillColor(paper); ctx.fillPath()
            ctx.restoreGState()
        }
    }

    /// Hollow ink ring that expands and thins out (radio "ポン" ring / tooltip ring).
    func addRing(at c: CGPoint, from r0: CGFloat, to r1: CGFloat, life: Double, width: CGFloat = 3) {
        let ink = inkColor
        add(life: life) { ctx, k, _ in
            let r = r0 + (r1 - r0) * Self.easeOut(k)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(width * (1 - k) + 0.4)
            ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        }
    }

    /// Double rectangular ink pulse around a control (stamp / seal landing).
    func addRectPulse(around rect: CGRect, grow: CGFloat, life: Double) {
        let ink = inkColor
        add(life: life) { ctx, k, _ in
            ctx.setStrokeColor(ink)
            for (i, lag) in [0.0, 0.18].enumerated() {
                let kk = max(0, min(1, (k - CGFloat(lag)) / (1 - CGFloat(lag))))
                guard kk > 0 else { continue }
                let g = grow * Self.easeOut(kk) + CGFloat(i) * 2
                ctx.setLineWidth((i == 0 ? 2.6 : 1.4) * (1 - kk) + 0.3)
                ctx.stroke(rect.insetBy(dx: -g, dy: -g))
            }
        }
    }

    /// Two arcs orbiting a control on an ellipse with arrowheads (refresh / rewind).
    func addOrbit(around rect: CGRect, clockwise: Bool, turns: CGFloat, life: Double) {
        let ink = inkColor
        let a = rect.width / 2 + 9, b = rect.height / 2 + 9
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let start = CGFloat.random(in: 0...(.pi * 2))
        add(life: life) { ctx, k, _ in
            let dir: CGFloat = clockwise ? 1 : -1
            let head = start + dir * turns * .pi * 2 * Self.easeOut(k)
            let span: CGFloat = 1.1 * (1 - k * 0.6)
            ctx.setStrokeColor(ink); ctx.setFillColor(ink)
            ctx.setLineWidth(3.2 * (1 - k) + 0.7)
            for offset in [0, CGFloat.pi] {
                let h = head + offset
                ctx.beginPath()
                for i in 0...16 {
                    let t = h - dir * span * CGFloat(i) / 16
                    let pt = CGPoint(x: c.x + cos(t) * a, y: c.y + sin(t) * b)
                    if i == 0 { ctx.move(to: pt) } else { ctx.addLine(to: pt) }
                }
                ctx.strokePath()
                // arrowhead along the tangent at the leading end
                let tip = CGPoint(x: c.x + cos(h) * a, y: c.y + sin(h) * b)
                let tangent = atan2(cos(h) * b * dir, -sin(h) * a * dir)
                let s = 6 * (1 - k * 0.5)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: tip.x + cos(tangent) * s, y: tip.y + sin(tangent) * s))
                ctx.addLine(to: CGPoint(x: tip.x + cos(tangent + 2.5) * s, y: tip.y + sin(tangent + 2.5) * s))
                ctx.addLine(to: CGPoint(x: tip.x + cos(tangent - 2.5) * s, y: tip.y + sin(tangent - 2.5) * s))
                ctx.closePath(); ctx.fillPath()
            }
        }
    }

    /// Shards thrown in a chosen direction cone (falling chips, pebbles lifting).
    func addDirectedShards(at origin: CGPoint, dir: CGFloat, arc: CGFloat, count: Int, speed: CGFloat,
                           size: CGFloat, gravity: CGFloat, life: Double) {
        let items: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, Bool)] = (0..<count).map { _ in
            let a = dir + CGFloat.random(in: -arc / 2...arc / 2)
            let sp = speed * CGFloat.random(in: 0.5...1.1)
            return (cos(a) * sp, sin(a) * sp, size * CGFloat.random(in: 0.55...1.15), CGFloat.random(in: 0...6), CGFloat.random(in: -8...8), Bool.random())
        }
        let ink = inkColor, paper = paperColor
        add(life: life) { ctx, k, t in
            let shrink = 1 - Self.easeIn(max(0, min(1, (k - 0.5) / 0.5)))
            let tf = CGFloat(t)
            for (vx, vy, sz, rot, vr, solid) in items {
                let rad = sz * shrink
                guard rad > 0.5 else { continue }
                ctx.saveGState()
                ctx.translateBy(x: origin.x + vx * tf, y: origin.y + vy * tf + 0.5 * gravity * tf * tf)
                ctx.rotate(by: rot + vr * tf)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: 0, y: -rad)); ctx.addLine(to: CGPoint(x: rad * 0.68, y: 0))
                ctx.addLine(to: CGPoint(x: 0, y: rad * 0.9)); ctx.addLine(to: CGPoint(x: -rad * 0.6, y: rad * 0.15))
                ctx.closePath()
                ctx.setFillColor(solid ? ink : paper); ctx.fillPath()
                ctx.setStrokeColor(ink); ctx.setLineWidth(1.2)
                ctx.move(to: CGPoint(x: 0, y: -rad)); ctx.addLine(to: CGPoint(x: rad * 0.68, y: 0))
                ctx.addLine(to: CGPoint(x: 0, y: rad * 0.9)); ctx.addLine(to: CGPoint(x: -rad * 0.6, y: rad * 0.15))
                ctx.closePath(); ctx.strokePath()
                ctx.restoreGState()
            }
        }
    }

    /// A solid ink crescent that flies off in a direction (slider release).
    func addCrescent(at origin: CGPoint, dir: CGFloat, distance: CGFloat, r: CGFloat, life: Double) {
        let ink = inkColor
        add(life: life) { ctx, k, _ in
            let d = distance * Self.easeOut(k)
            let p = CGPoint(x: origin.x + cos(dir) * d, y: origin.y + sin(dir) * d)
            let rr = r * (1 - Self.easeIn(max(0, min(1, (k - 0.45) / 0.55))))
            guard rr > 0.5 else { return }
            let outer = CGMutablePath()
            outer.addArc(center: p, radius: rr, startAngle: dir - 1.25, endAngle: dir + 1.25, clockwise: false)
            let back = CGPoint(x: p.x - cos(dir) * rr * 0.55, y: p.y - sin(dir) * rr * 0.55)
            outer.addArc(center: back, radius: rr * 0.95, startAngle: dir + 1.05, endAngle: dir - 1.05, clockwise: true)
            outer.closeSubpath()
            ctx.addPath(outer); ctx.setFillColor(ink); ctx.fillPath()
        }
    }

    func addKira(at center: CGPoint, r: CGFloat, life: Double) {
        let ink = inkColor, paper = paperColor
        add(life: life) { ctx, k, _ in
            let R = r * sin(k * .pi)
            guard R > 0.5 else { return }
            let inner = R * 0.22
            ctx.saveGState()
            ctx.translateBy(x: center.x, y: center.y)
            ctx.rotate(by: k * 0.5)
            ctx.beginPath()
            for i in 0..<8 {
                let a = (CGFloat(i) / 8) * .pi * 2
                let rad = i % 2 == 0 ? R : inner
                let pt = CGPoint(x: cos(a) * rad, y: sin(a) * rad)
                if i == 0 { ctx.move(to: pt) } else { ctx.addLine(to: pt) }
            }
            ctx.closePath()
            ctx.setFillColor(paper)
            ctx.fillPath()
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(1.6)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }
}
