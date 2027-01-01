import AppKit
import MetalKit

/// A picture that turns to dust: every few pixels of it drift off and fade, from left to right, as when Safari hides something distracting.
/// That one is Apple's own and can't be used, so this is drawn here. Takes about a second, on the graphics chip; then it's gone.
final class Dust: NSView {
    private static let most = 90_000, lasts = 1.15, around: CGFloat = 90
    private static let shared: (device: MTLDevice, queue: MTLCommandQueue, pipe: MTLRenderPipelineState)? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let code = try? device.makeLibrary(source: source, options: nil) else { return nil }
        let pipe = MTLRenderPipelineDescriptor()
        pipe.vertexFunction = code.makeFunction(name: "grain")
        pipe.fragmentFunction = code.makeFunction(name: "paint")
        pipe.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipe.colorAttachments[0].isBlendingEnabled = true   // colours come multiplied by how much is left
        pipe.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        pipe.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return (try? device.makeRenderPipelineState(descriptor: pipe)).map { (device, queue, $0) }
    }()

    /// Made ready before it's needed, so that the first click doesn't wait for it.
    static func prepare() { DispatchQueue.global(qos: .userInitiated).async { _ = shared } }
    /// Without motion: Reduce Motion. Tests say so themselves.
    static var isCalm = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// `rect`: where the picture was, in `view`. Without motion, or a graphics chip, it only fades.
    static func blow(_ picture: CGImage, from rect: CGRect, in view: NSView) {
        guard rect.width > 1, rect.height > 1 else { return }
        if isCalm() || shared == nil { return fade(picture, rect, view) }
        guard let dust = Dust(picture, rect) else { return fade(picture, rect, view) }
        view.addSubview(dust)
        dust.start()
    }
    private static func fade(_ picture: CGImage, _ rect: CGRect, _ view: NSView) {
        let still = NSImageView(frame: rect)
        still.imageScaling = .scaleAxesIndependently
        still.image = NSImage(cgImage: picture, size: rect.size)
        view.addSubview(still)
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; still.animator().alphaValue = 0 }) { still.removeFromSuperview() }
    }

    private struct Facts { var size: SIMD2<Float>, whole: SIMD2<Float>, offset: SIMD2<Float>, columns: UInt32, rows: UInt32, step: Float, time: Float }
    private let metal = CAMetalLayer(), texture: MTLTexture
    private var facts: Facts, link: CADisplayLink?, began: CFTimeInterval = 0
    /// Of its pictures, for the tests.
    private(set) var drawn = 0
    static weak var last: Dust?

    private init?(_ picture: CGImage, _ rect: CGRect) {
        guard let (device, _, _) = Self.shared, let texture = try? MTKTextureLoader(device: device).newTexture(cgImage: picture, options: [.SRGB: false]) else { return nil }
        self.texture = texture
        let step = max(2, (rect.width * rect.height / CGFloat(Self.most)).squareRoot()), frame = rect.insetBy(dx: -Self.around, dy: -Self.around)
        facts = Facts(size: SIMD2(Float(rect.width), Float(rect.height)), whole: SIMD2(Float(frame.width), Float(frame.height)), offset: SIMD2(Float(Self.around), Float(Self.around)),
                      columns: UInt32(max(1, rect.width / step)), rows: UInt32(max(1, rect.height / step)), step: Float(step), time: 0)
        super.init(frame: frame)
        metal.device = device
        metal.pixelFormat = .bgra8Unorm
        metal.isOpaque = false
        metal.framebufferOnly = true
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func makeBackingLayer() -> CALayer { metal }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func start() {
        let scale = window?.backingScaleFactor ?? 2
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        Self.last = self
        metal.presentsWithTransaction = true   // the first one, still whole, at the same moment as the part below it goes
        draw(0)
        metal.presentsWithTransaction = false
        link = displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }
    @objc private func tick(_ link: CADisplayLink) {
        if began == 0 { began = link.timestamp }
        let time = link.timestamp - began
        guard time < Self.lasts, window != nil else {
            link.invalidate()
            self.link = nil
            removeFromSuperview()
            return
        }
        draw(time)
    }
    private func draw(_ time: Double) {
        guard let (_, queue, pipe) = Self.shared, let drawable = metal.nextDrawable(), let work = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)   // black otherwise
        pass.colorAttachments[0].storeAction = .store
        guard let draw = work.makeRenderCommandEncoder(descriptor: pass) else { return }
        facts.time = Float(time / Self.lasts)
        var now = facts, scale = Float(metal.contentsScale)
        draw.setRenderPipelineState(pipe)
        draw.setVertexBytes(&now, length: MemoryLayout<Facts>.stride, index: 0)
        draw.setVertexBytes(&scale, length: 4, index: 1)
        draw.setVertexTexture(texture, index: 0)
        draw.drawPrimitives(type: .point, vertexStart: 0, vertexCount: Int(now.columns * now.rows))
        draw.endEncoding()
        if metal.presentsWithTransaction {
            work.commit()
            work.waitUntilScheduled()
            drawable.present()
        } else {
            work.present(drawable)
            work.commit()
        }
        drawn += 1
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Facts { float2 size, whole, offset; uint columns, rows; float step, time; };
    struct Grain { float4 place [[position]]; float size [[point_size]]; float4 colour; };
    static float chance(float2 p) { return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453); }
    vertex Grain grain(uint id [[vertex_id]], constant Facts &f [[buffer(0)]], constant float &scale [[buffer(1)]], texture2d<float> picture [[texture(0)]]) {
        float2 cell = float2(id % f.columns, id / f.columns), at = (cell + 0.5) / float2(f.columns, f.rows);
        float a = chance(cell), b = chance(cell + 7.1), c = chance(cell + 19.7);
        // The left goes first, in an uneven line.
        float start = at.x * 0.38 + a * 0.16, t = clamp((f.time - start) / (0.46 + b * 0.14), 0.0, 1.0), gone = t * t;
        float2 drift = float2(18 + 52 * a, -14 - 50 * b) * gone;
        drift += float2(sin(t * 7 + b * 6.3), cos(t * 6 + c * 6.3)) * 7 * t;
        float2 p = (f.offset + at * f.size + drift) / f.whole;
        constexpr sampler soft(filter::linear);
        float4 colour = picture.sample(soft, at, level(0));
        Grain g;
        g.place = float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1);
        g.size = f.step * scale * (1 - 0.55 * gone) + (t > 0 ? 0 : 0.6);   // no seams while it's whole
        g.colour = colour * (1 - smoothstep(0.35, 1.0, t));
        return g;
    }
    fragment float4 paint(Grain g [[stage_in]]) { return g.colour; }
    """
}
