import AppKit

/// 仪表盘窗口底层：始终使用原生系统磨砂玻璃（`NSVisualEffectView`），不再区分
/// macOS 26 的 Liquid Glass / 经典纯色。透明 WKWebView 叠在上面，让侧栏、标题栏
/// 与外框透出磨砂背景；内容卡片本身保持不透明。
@MainActor
enum DashboardBackgroundView {

    /// 铺满 contentView 的磨砂材质底层（透明 WKWebView 叠在上面）。
    static func makeFullWindowBackground() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let effect = NSVisualEffectView()
        effect.translatesAutoresizingMaskIntoConstraints = false
        // `.sidebar` 是主窗口最接近原生磨砂玻璃的材质；`.behindWindow` 模糊窗口
        // 后面的桌面/其他窗口，浅色与深色随 effectiveAppearance 自动切换。
        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        effect.state = .active
        container.addSubview(effect)

        // 低透明度覆盖层：保持磨砂观感但让背景更稳、文字更清晰。
        let tint = DashboardGlassLegibilityView()
        tint.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(tint)

        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            effect.topAnchor.constraint(equalTo: container.topAnchor),
            effect.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            tint.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            tint.topAnchor.constraint(equalTo: container.topAnchor),
            tint.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }
}

private final class DashboardGlassLegibilityView: NSView {
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // 65% 透明：覆盖层只保留 35% 不透明底色，让桌面/后方窗口透出来。
        let alpha: CGFloat = 0.35
        NSColor.windowBackgroundColor.withAlphaComponent(alpha).setFill()
        dirtyRect.fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
