#if PREVIEW
import AppKit

// A first-run choice inside the grid. It never takes over the search field or
// asks the user to change the Mac's trackpad settings.
final class GestureGuide: NSView {
    enum Step { case offer, unavailable, enabled }
    private(set) var step = Step.offer
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    let primary = NSButton(title: "", target: nil, action: nil)
    let secondary = NSButton(title: "", target: nil, action: nil)
    override var isFlipped: Bool { true }

    init(session: Session) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor(white: 0.06, alpha: 0.68).cgColor
        layer?.borderColor = NSColor(white: 1, alpha: 0.18).cgColor
        layer?.borderWidth = 1
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        detail.font = .systemFont(ofSize: 13)
        title.textColor = .white
        detail.textColor = NSColor.white.withAlphaComponent(0.84)
        for label in [title, detail] {
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        for button in [primary, secondary] {
            button.target = session
            button.bezelStyle = .rounded
            button.controlSize = .large
            addSubview(button)
        }
        // Make the action prominent without assigning Return to it. Return
        // belongs to the selected search result unless a button has focus.
        primary.isBordered = false
        primary.wantsLayer = true
        primary.layer?.cornerRadius = 14
        primary.layer?.backgroundColor = NSColor(srgbRed: 0.03, green: 0.39, blue: 0.86, alpha: 1).cgColor
        primary.contentTintColor = .white
        primary.font = .systemFont(ofSize: 14, weight: .semibold)
        present(.offer)
    }
    required init?(coder: NSCoder) { fatalError() }

    func present(_ next: Step) {
        step = next
        switch next {
        case .offer:
            title.stringValue = "用四指或五指捏合打开启动台"
            detail.stringValue = "张开就能收起。也可以直接点图标。"
        case .unavailable:
            title.stringValue = "暂时连不上触控板"
            detail.stringValue = "连接后再试，或点菜单栏九宫格打开。"
        case .enabled:
            title.stringValue = "捏合已开启，收起后捏一下试试"
            detail.stringValue = "如果系统也响应，可在「⋯」停用手势。"
        }
        primary.title = next == .enabled ? "收起试试" : next == .offer ? "开启捏合" : "重新连接"
        primary.action = next == .enabled ? #selector(Session.tryPinch) : #selector(Session.enableFromGuide)
        secondary.title = next == .enabled ? "停用手势" : "稍后"
        secondary.action = next == .enabled ? #selector(Session.disableGesture) : #selector(Session.deferPinch)
        needsLayout = true
    }

    // Reserve the same amount of space while enabling or retrying, so icons
    // do not move out from under the pointer when the connection changes.
    static func height(for width: CGFloat) -> CGFloat { width < 524 ? 104 : 66 }
    override func layout() {
        super.layout()
        let stacked = bounds.width < 524
        let edge: CGFloat = 14
        let right = bounds.width - edge
        let leftButton = stacked ? edge : right - 200
        let labelWidth = (stacked ? right : leftButton - 10) - edge
        title.frame = NSRect(x: edge, y: 10, width: labelWidth, height: 22)
        detail.frame = NSRect(x: edge, y: 34, width: labelWidth, height: 20)
        let y: CGFloat = stacked ? 59 : 15
        primary.frame = NSRect(x: leftButton, y: y+3, width: 100, height: 30)
        secondary.frame = NSRect(x: leftButton + 106, y: y, width: 94, height: 36)
    }
    // Do not forward clicks on empty space to Grid.mouseDown (dismissal).
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
}

extension Session {
    func offerPinchIfNeeded(hadLayout: Bool) {
        let defaults = UserDefaults.standard
        guard !hadLayout, defaults.object(forKey: "enablePinch") == nil,
              defaults.object(forKey: "instantGesture") == nil else { return }
        grid.setGuide(GestureGuide(session: self))
    }
    @objc func deferPinch() {
        grid.setGuide(nil)
        grid.notice("以后可在搜索框旁的「⋯」开启捏合")
    }
    @objc func enableFromGuide() {
        guard let guide = grid.guide else { return }
        guide.present(startGesture() ? .enabled : .unavailable)
        win.makeFirstResponder(grid.search)
    }
    @objc func tryPinch() {
        grid.setGuide(nil)
        hide()
    }
}
#endif
