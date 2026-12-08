import AppKit
import SwiftUI

extension View {
    /// Makes the dropdown's own background see-through glass. Only the
    /// blur behind the content changes, so macOS still places and closes the
    /// dropdown as usual.
    func glassBackground() -> some View {
        background { GlassBackdrop() }
    }
}

private struct GlassBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { Self.thin(view.window?.contentView?.superview) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    /// The dropdown draws its background with blur views behind the content.
    /// The HUD material lets more of the desktop show through.
    private static func thin(_ view: NSView?) {
        guard let view else { return }
        for subview in view.subviews {
            if let blur = subview as? NSVisualEffectView {
                blur.material = .hudWindow
                blur.blendingMode = .behindWindow
                blur.state = .active
            } else {
                thin(subview)
            }
        }
    }
}
