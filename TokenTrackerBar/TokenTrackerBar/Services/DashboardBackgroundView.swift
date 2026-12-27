import AppKit

/// 仪表盘窗口底层：跟随窗口外观（浅色/深色）的普通系统底色，不使用毛玻璃或原生玻璃材质。
/// 上层的透明 WKWebView 让侧栏、标题栏透出该纯色背景。
@MainActor
enum DashboardBackgroundView {

    /// 铺满 contentView 的纯色底层（透明 WKWebView 叠在上面）。
    static func makeFullWindowBackground() -> NSView {
        let view = DashboardSystemBackgroundView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }
}

private final class DashboardSystemBackgroundView: NSView {
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
