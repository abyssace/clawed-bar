// The mascot inside the menu bar button.
import AppKit

/// Replacing `button.image` on every frame makes macOS rebuild the whole menu bar item, which costs far more
/// than drawing the mascot. This view owns its layer and only swaps the picture inside it.
final class MascotView: NSView {
    private var canvas: CGContext?

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()      // set before wantsLayer: the layer is ours and AppKit leaves its contents alone
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks belong to the button

    func show(_ scene: Scene) {
        let scale = window?.backingScaleFactor ?? 2
        let w = Int((bounds.width * scale).rounded()), h = Int((bounds.height * scale).rounded())
        guard w > 0, h > 0 else { return }
        if canvas?.width != w || canvas?.height != h {
            canvas = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        }
        guard let c = canvas else { return }
        c.saveGState()
        c.clear(CGRect(x: 0, y: 0, width: w, height: h))
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: scale, y: -scale)
        Renderer.draw(c, bounds: CGRect(origin: .zero, size: bounds.size), scene: scene, compact: false, props: true)
        c.restoreGState()
        CATransaction.begin()
        CATransaction.setDisableActions(true)   // no cross-fade between frames
        layer?.contentsScale = scale
        layer?.contents = c.makeImage()
        CATransaction.commit()
    }
}
