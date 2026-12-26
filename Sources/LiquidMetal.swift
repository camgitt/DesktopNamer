import AppKit
import QuartzCore

// One flexible body. The leading end is pulled toward the tab first.
// Motion is measured in strip points, in the same space as the tab anchors.
struct Pool: Equatable {
    var left, right, y, naturalWidth: CGFloat
    var leftSpeed: CGFloat = 0
    var rightSpeed: CGFloat = 0
    var lift: CGFloat = 0
    var flow: CGFloat = 0
    var slosh: CGFloat = 0
    var curl: CGFloat = 0
    var angularSpeed: CGFloat = 0
    // Pressure samples advect along the body, carrying the impact of a
    // turn into the next transition. The ends reflect incoming waves.
    static let count = 17
    var surface = [CGFloat](repeating: 0, count: count)
    var velocity = [CGFloat](repeating: 0, count: count)

    mutating func stepSurface(acceleration: CGFloat, impact: CGFloat, dt: CGFloat) {
        let last = Self.count - 1
        var sum: CGFloat = 0
        for i in surface.indices {
            let neighbor = surface[max(0, i - 1)] + surface[min(last, i + 1)]
            let curvature = neighbor - 2 * surface[i]
            let lever = 2 * CGFloat(i) / CGFloat(last) - 1
            let restoring = 3300 * curvature - 96 * surface[i]
            // Braking piles up material at the advancing end. Pressure
            // travels back through the pool rather than moving both ends at once.
            let distance = CGFloat(impact > 0 ? last - i : i)
            let crest = abs(impact) / (1 + 0.48 * distance * distance)
            velocity[i] += dt * (restoring - 9 * velocity[i] - lever * acceleration + crest)
            sum += velocity[i]
        }
        // Keep the mean displacement zero so waves redistribute material.
        let mean = sum / CGFloat(Self.count)
        for i in surface.indices {
            velocity[i] -= mean
            surface[i] += velocity[i] * dt
        }
    }

    func settled(toward rest: Pool, weight w: CGFloat) -> Pool {
        var out = self
        out.left = rest.left + (left - rest.left) * w
        out.right = rest.right + (right - rest.right) * w
        out.y = rest.y + (y - rest.y) * w
        out.naturalWidth = rest.naturalWidth + (naturalWidth - rest.naturalWidth) * w
        out.leftSpeed *= w
        out.rightSpeed *= w
        out.lift *= w
        out.flow *= w
        out.slosh *= w
        out.curl *= w
        out.angularSpeed *= w
        for i in surface.indices {
            out.surface[i] *= w
            out.velocity[i] *= w
        }
        return out
    }

    var width: CGFloat { right - left }
    var strain: CGFloat { min(1, max(0, (width - naturalWidth) / max(26, naturalWidth * 0.39))) }

    init(_ rect: CGRect) {
        left = rect.minX
        right = rect.maxX
        y = rect.midY
        naturalWidth = rect.width
    }
}

struct Pour {
    static let duration = 0.94
    static let hz = 240
    let start: TimeInterval
    private let samples: [Pool]

    init(from source: Pool, to rect: CGRect, in size: CGSize, start: TimeInterval) {
        self.start = start
        let destination = Pool(rect)
        var p = source
        var frames = [p]
        let dt: CGFloat = 1 / CGFloat(Self.hz)
        let rightward = rect.midX > (p.left + p.right) * 0.5
        let travel = abs(rect.midX - (p.left + p.right) * 0.5)
        let lag = 10.1 + 5 * max(0, 1 - 160 / max(160, travel))
        let lead: CGFloat = 15.4
        for tick in 0..<Int(ceil(Self.duration * Double(Self.hz))) {
            // Trailing material remains cohesive until the advancing front
            // has drawn it into a neck. Ease the release to avoid a jerk.
            let release = min(1, CGFloat(tick) * dt / 0.245)
            let rear = lag * (0.25 + 0.75 * release * release * (3 - 2 * release))
            let kl = rightward ? rear : lead
            let kr = rightward ? lead : rear
            let speed = p.leftSpeed + p.rightSpeed + 0.9 * p.lift
            // Increasing tension limits the length of the neck on long jumps.
            let front = rightward ? p.rightSpeed : -p.leftSpeed
            let extensionLength = max(0, p.width - p.naturalWidth)
            let tension = extensionLength * (16 + 0.009 * extensionLength * extensionLength)
            p.leftSpeed += dt * (kl * kl * (destination.left - p.left) - 1.53 * kl * p.leftSpeed + tension)
            p.rightSpeed += dt * (kr * kr * (destination.right - p.right) - 1.53 * kr * p.rightSpeed - tension)
            p.lift += dt * (324 * (destination.y - p.y) - 31 * p.lift)
            p.naturalWidth += dt * 15 * (destination.width - p.naturalWidth)
            p.y += dt * p.lift
            if p.y < 16 { p.y = 16; p.lift = max(0, p.lift) }
            if p.y > size.height - 16 { p.y = size.height - 16; p.lift = min(0, p.lift) }
            p.left += dt * p.leftSpeed
            p.right += dt * p.rightSpeed
            if p.left < 18 { p.left = 18; p.leftSpeed = max(0, p.leftSpeed) }
            if p.right > size.width - 1.5 { p.right = size.width - 1.5; p.rightSpeed = min(0, p.rightSpeed) }
            if p.width < 38 {
                let mid = min(size.width - 21, max(37, (p.left + p.right) / 2))
                p.left = mid - 19
                p.right = mid + 19
                p.leftSpeed = (p.leftSpeed + p.rightSpeed) / 2
                p.rightSpeed = p.leftSpeed
            }
            let drive = tanh((p.leftSpeed + p.rightSpeed) / 760)
            p.slosh += dt * (390 * (drive - p.flow) - 21 * p.slosh)
            p.flow += dt * p.slosh
            let dv = p.leftSpeed + p.rightSpeed + 0.9 * p.lift - speed
            // Signed horizontal momentum rolls the neck downward as the
            // pool runs right and upward as it runs left. A small inertial
            // delay and rebound carry the bend through a quick reversal.
            let momentum = tanh((p.leftSpeed + p.rightSpeed) / 610)
            let torque = 540 * (momentum - p.curl) - 25 * p.angularSpeed
            p.angularSpeed += torque * dt
            p.curl += p.angularSpeed * dt
            let braking = max(0, front - (rightward ? p.rightSpeed : -p.leftSpeed))
            let impact = 660 * tanh(braking / (dt * 4000)) * tanh(max(0, front) / 165)
            p.stepSurface(acceleration: 290 * tanh(dv / (dt * 9200)), impact: rightward ? impact : -impact, dt: dt)

            // Smoothly hand the residual motion back to the shared idle
            // phase. Apply the envelope to the output, never the integrator.
            let u = min(1, max(0, (Self.duration - Double(tick + 1) * dt) / 0.16))
            frames.append(u == 1 ? p : p.settled(toward: destination, weight: u * u * (3 - 2 * u)))
        }
        frames[frames.count - 1] = destination
        samples = frames
    }

    func sample(at time: TimeInterval) -> Pool {
        let elapsed = max(0, time - start)
        if elapsed >= Self.duration { return samples.last! }
        return samples[Int(elapsed * Double(Self.hz))]
    }
}

// The pointer pushes a shallow trough with two raised shoulders. The
// wake trails the last direction of travel, then rebounds and dissipates.
struct Wake {
    let point: CGPoint
    let speed: CGFloat
    let strength: CGFloat
    let start: TimeInterval
    static let lifetime = 0.46

    init(_ point: CGPoint, at now: TimeInterval, previous: Wake?, pressed: Bool = false) {
        self.point = point
        start = now
        if let previous, now - previous.start < 0.12 {
            let dx = (point.x - previous.point.x) / max(0.008, now - previous.start)
            speed = previous.speed * 0.6 + tanh(dx / 560) * 0.4
        } else { speed = 0 }
        strength = pressed ? 1.22 : 0.48 + abs(speed) * 0.60
    }

    func envelope(at time: TimeInterval) -> CGFloat {
        let t = min(1, max(0, (time - start) / Self.lifetime))
        return (1 - t) * (1 - t) * (1 + 2 * t)
    }

    func displacement(_ x: CGFloat, at time: TimeInterval) -> Float {
        let age = max(0, time - start)
        let dx = x - point.x + speed * (6 + 42 * age)
        let u = dx / (7.5 + 18 * age)
        // Negative second derivative of a Gaussian integrates to zero.
        return Float(strength * envelope(at: time) * cos(19 * age) * (u * u - 1) * exp(-0.5 * u * u))
    }
}

// Time is continuous across transfers and idle motion. Compute the phases
// in Double so long machine uptimes do not turn gentle waves into steps.
enum MirrorPool {
    struct Section {
        let center, radius, tilt, twist: Float
    }
    struct Tile {
        let image: CGImage
        let rect: CGRect
    }
    static let period: Double = 5
    private struct Waves {
        let drift, swell, float, roll: Float
        init(_ time: Double) {
            let phase = Float(time.truncatingRemainder(dividingBy: period) * (2 * .pi / period))
            drift = phase
            swell = 2 * phase + 0.20 * sin(phase)
            float = phase + 0.45 * cos(phase)
            roll = phase + 0.32 * sin(phase + 0.8)
        }
    }

    // Resolve surface pressure between adjacent simulation samples. Waves
    // travel in opposite directions at different speeds even while at rest.
    private static func section(_ t: Float, pool: Pool, waves w: Waves) -> Section {
        let u = min(1, max(0, t)) * Float(Pool.count - 1)
        let i = min(Pool.count - 2, Int(u))
        let a = Float(pool.surface[i]), b = Float(pool.surface[i + 1])
        // Cubic interpolation keeps the surface normal continuous at each
        // simulation node, removing little steps in the reflected lights.
        let slopeA = (b - Float(pool.surface[max(0, i - 1)])) * 0.5
        let slopeB = (Float(pool.surface[min(Pool.count - 1, i + 2)]) - a) * 0.5
        let v = u - Float(i)
        let pressure = tanh(a + (b - a) * ramp(v) + v * (1 - v) * ((1 - v) * slopeA - v * slopeB))
        let flow = Float(pool.flow), strain = Float(pool.strain)
        let phi = t * 2 * .pi
        let primary = sin(phi - w.drift + flow * 1.4)
        let cross = cos(1.74 * phi + w.swell - 0.9 * flow)
        let swell = sin(0.87 * phi + w.roll + 0.74 * cross)
        let curl = tanh(1.9 * Float(pool.curl))
        let q = t + 0.15 * flow * sin(.pi * t)
        let wave = sin(.pi * q)
        let waist = wave * wave
        let neck = waist * waist * strain
        let offset = 0.67 * primary + 0.42 * cross + 0.52 * pressure
        // A small gravity bias stays constant while the bow and the crest
        // reverse. The rest pose depends only on the shared wave phase.
        let sag = neck * (0.52 + 6.75 * curl + 1.04 * swell)
        let wake = 1.1 * curl * sin(phi) * waist
        let center = offset + sag + wake + 0.84 * sin(w.float)
        let crest = 0.82 * swell - 0.58 * cross + 1.60 * pressure
        let belly = 12.6 + crest + flow * (t - 0.5) * 2.2
        let radius = min(15.55 - abs(center), max(2.45, belly * (1 - 0.80 * neck)))
        let tilt = 0.38 * primary + 0.17 * swell + 0.36 * flow + 0.23 * pressure - 0.28 * curl * waist
        let twist = 0.32 * cross + 0.24 * sin(phi * 0.6 - w.swell) + 0.18 * pressure + 0.48 * curl * waist
        return Section(center: center, radius: radius, tilt: tilt, twist: twist)
    }

    // Estimate the volume of the revolved silhouette, including end caps.
    // Return excess to the shoulders, protecting the thin connecting neck
    // and the 32-point envelope. A wider destination has a larger rest volume.
    private static func balance(_ profile: inout [Section], pool: Pool, waves: Waves) {
        let rest = Pool(CGRect(x: 0, y: 0, width: pool.naturalWidth, height: 24))
        let width = Float(pool.width), normal = Float(pool.naturalWidth)
        let samples = 48
        var target: Float = 0, volume: Float = 0, derivative: Float = 0
        for i in 0..<samples {
            let t = (Float(i) + 0.5) / Float(samples)
            let base = section(t, pool: rest, waves: waves).radius
            let r = profile[Int(t * Float(profile.count - 2)) + 1].radius
            let end = min(t, 1 - t)
            let a = max(0, base - end * normal), b = max(0, r - end * width)
            target += base * base - a * a
            volume += r * r - b * b
            derivative += 2 * (r - b) * ramp((r - 2.45) / 8)
        }
        let change = (target * normal / width - volume) / max(1, derivative)
        let correction = max(-2.5, min(2.5, change))
        for i in profile.indices {
            let c = profile[i]
            let r = c.radius + correction * ramp((c.radius - 2.45) / 8)
            profile[i] = Section(center: c.center, radius: min(15.55 - abs(c.center), max(2.45, r)),
                                 tilt: c.tilt, twist: c.twist)
        }
    }

    @inline(__always) private static func ramp(_ x: Float) -> Float {
        let u = min(1, max(0, x))
        return u * u * (3 - 2 * u)
    }

    // Reflected rays pass through a broad overhead softbox, a dark studio
    // horizon and two narrow side lights. All lighting is procedural.
    @inline(__always) private static func reflect(_ x: Float, _ y: Float, _ z: Float) -> Float {
        let horizon = 0.67 * y - 0.5 * z + 0.33 * x + 0.26 * x * y
        let sky = ramp((0.06 - horizon) * 5)
        let panel = ramp((0.245 - abs(horizon + 0.59 + 0.18 * x)) * 5)
        let floor = ramp((horizon - 0.28) * 1.7)
        let silk = ramp((0.12 - abs(horizon - 0.38)) * 14)
        let window = ramp((0.30 - abs(x + 0.66 - 0.2 * y)) * 3.8)
        let flag = ramp((0.14 - abs(x - 0.49 + 0.39 * y)) * 8)
        let base = 0.045 + 0.41 * sky + 0.48 * floor - 0.38 * flag
        return min(1, max(0.035, base + 0.52 * panel + 0.91 * silk + 0.43 * window))
    }

    static func draw(_ pool: Pool, scale: CGFloat, light: CGPoint?, time: Double, supersample: Bool = false, wake: Wake? = nil) -> Tile? {
        guard pool.width >= 30 && pool.width <= 8192 else { return nil }
        let density = max(2, min(3, scale))
        let width = Float(pool.width)
        let pixelWidth = Int(ceil(density * pool.width)), pixelHeight = Int(32 * density)
        let factor = supersample ? 2 : 1
        let w = pixelWidth * factor, h = pixelHeight * factor
        let rect = CGRect(x: pool.left, y: pool.y - 16, width: pool.width, height: 32)
        let dx = width / Float(w), dy = 32 / Float(h)
        let top = Float(rect.minY)
        let sun = Float((light?.x ?? -1000) - pool.left)
        let tilt = Float(((light?.y ?? pool.y) - pool.y) / 38)
        let waves = Waves(time)
        let strength = Float(wake?.envelope(at: time) ?? 1)
        var sections = (-1...w).map { i in
            let t = (Float(i) + 0.5) / Float(w)
            let c = section(t, pool: pool, waves: waves)
            guard let wake else { return c }
            let dent = wake.displacement(pool.left + CGFloat(t * width), at: time)
            let radius = min(15.55 - abs(c.center), max(2.45, c.radius + dent))
            return Section(center: c.center, radius: radius, tilt: c.tilt - 0.09 * dent, twist: c.twist)
        }
        if pool.strain > 0 || abs(pool.flow) > 0.0001 {
            balance(&sections, pool: pool, waves: waves)
        }
        // Write the live image directly into its own Core Graphics storage.
        // Only the supersampling pass needs a larger temporary buffer.
        guard let bitmap = CGContext(data: nil, width: pixelWidth, height: pixelHeight,
                    bitsPerComponent: 8, bytesPerRow: pixelWidth * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
              let data = bitmap.data else { return nil }
        let output = data.bindMemory(to: UInt32.self, capacity: pixelWidth * pixelHeight)
        let pixels = supersample ? UnsafeMutablePointer<UInt32>.allocate(capacity: w * h) : output
        defer { if supersample { pixels.deallocate() } }
        pixels.initialize(repeating: 0, count: w * h)
        let legibility = (0..<h).map { j in
            let v = (Float(j) + 0.5) * dy
            return 1 - ramp((abs((top + v - 16).remainder(dividingBy: 28)) - 5.1) / 4.4)
        }
        for i in 0..<w {
            let x = (Float(i) + 0.5) * dx
            let c = sections[i + 1], a = sections[i], b = sections[i + 2]
            let dr = (b.radius - a.radius) / (2 * dx), dc = (b.center - a.center) / (2 * dx)
            let cap = min(0, x - c.radius) + max(0, x - width + c.radius)
            let hand: Float = light == nil ? 0 : strength / (1 + (x - sun) * (x - sun) / 800)
            let r2 = c.radius * c.radius
            let lean = c.tilt + 0.30 * hand
            for j in 0..<h {
                let v = (Float(j) + 0.5) * dy
                let y = v - 16 - c.center
                let radial = cap * cap + y * y
                let inside = r2 - radial
                guard inside > -c.radius * dy else { continue }
                let coverage = ramp(0.5 + inside / (2 * c.radius * dy))
                let z = sqrt(max(0, inside))
                let slide = y / c.radius
                let nx = cap - (c.radius - abs(cap)) * dr - y * dc + z * (lean + c.twist * slide)
                let ny = y + z * (c.twist + c.tilt * 0.35 - tilt * hand + slide * slide * c.tilt)
                let norm = 2 * z / max(0.001, nx * nx + ny * ny + z * z)
                // Broaden glints at grazing angles for a stable subpixel rim.
                let specular = reflect(nx * norm, ny * norm, z * norm - 1)
                let bevel = ramp(inside / (3.5 * c.radius * dy * Float(factor)))
                let value = 0.56 + (specular - 0.56) * bevel
                // Keep real silver under every glyph. Compress the darkest
                // reflections behind the text without cutting a hole in it.
                let shade = value + legibility[j] * 0.535 * (1 - value)
                let tint = 0.083 * (1 - abs(2 * shade - 1))
                let opacity = (255 * coverage).rounded()
                let red = UInt32(max(0, shade - 0.42 * tint) * opacity)
                let green = UInt32(shade * opacity)
                let blue = UInt32(min(1, shade + tint) * opacity)
                pixels[j * w + i] = UInt32(opacity) << 24 | red << 16 | green << 8 | blue
            }
        }
        // On the background cache pass integrate four premultiplied
        // samples per output pixel. Store only the final Retina image.
        if supersample {
            // Two channels per lane. Each sum fits within ten bits, so no
            // carry can spill between lanes. Rounding matches the scalar pass.
            let mask: UInt32 = 0x00ff00ff
            for row in 0..<pixelHeight {
                for col in 0..<pixelWidth {
                    let i = 2 * (row * w + col)
                    let a = pixels[i], b = pixels[i + 1], c = pixels[i + w], d = pixels[i + w + 1]
                    let rb = (a & mask) &+ (b & mask) &+ (c & mask) &+ (d & mask) &+ 0x00020002
                    let ga = ((a >> 8) & mask) &+ ((b >> 8) & mask) &+ ((c >> 8) & mask) &+ ((d >> 8) & mask) &+ 0x00020002
                    output[row * pixelWidth + col] = ((rb >> 2) & mask) | (((ga >> 2) & mask) << 8)
                }
            }
        }
        guard let image = bitmap.makeImage() else { return nil }
        return Tile(image: image, rect: rect)
    }
}

// One cropped loop per visible strip. Only bare metal is cached. The text
// is a separate stationary layer, so a rename never enters the frame cache.
struct SilverLoop: Sendable {
    struct Key: Hashable, Sendable {
        let width: CGFloat
        let scale: CGFloat
        // One transparent texel between frames avoids sampling the next
        // frame when the window is between backing pixels.
        var pitch: Int { Int(ceil(2 * width)) + 1 }
        var count: Int {
            // Keep exactly the old cadence at every width. Budget the
            // isolation gutter and up to two empty slots separately.
            let frameBytes = (pitch - 1) * 64 * 4
            return min(150, 10 * 1024 * 1024 / max(1, frameBytes))
        }
    }
    let key: Key
    let atlas: CGImage

    func region(_ index: Int) -> CGRect {
        let sx = CGFloat(atlas.width), sy = CGFloat(atlas.height)
        return CGRect(x: CGFloat((index % 3) * key.pitch) / sx, y: CGFloat(index / 3 * 65) / sy,
                      width: CGFloat(key.pitch - 1) / sx, height: 64 / sy)
    }

    static func build(_ key: Key) -> Self? {
        guard key.width >= 30, key.width <= 256, key.count >= 3 else { return nil }
        let pool = Pool(CGRect(x: 0, y: 4, width: key.width, height: 24))
        let width = key.pitch * 3, height = ((key.count + 2) / 3) * 65
        let row = width * 4
        guard let buffer = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue |
                                        CGImageAlphaInfo.premultipliedFirst.rawValue),
              let storage = buffer.data else { return nil }
        storage.initializeMemory(as: UInt8.self, repeating: 0, count: row * height)
        for n in 0..<key.count {
            guard !Task.isCancelled else { return nil }
            let time = Double(n) * MirrorPool.period / Double(key.count)
            guard let tile = MirrorPool.draw(pool, scale: 2, light: nil, time: time, supersample: true),
                  let data = tile.image.dataProvider?.data, let source = CFDataGetBytePtr(data) else { return nil }
            let offset = n / 3 * 65 * row + n % 3 * key.pitch * 4
            withExtendedLifetime(data) {
                for y in 0..<64 {
                    (storage + offset + y * row).copyMemory(from: source + y * tile.image.bytesPerRow,
                                                            byteCount: (key.pitch - 1) * 4)
                }
            }
        }
        guard let atlas = buffer.makeImage() else { return nil }
        return Self(key: key, atlas: atlas)
    }
}

// Inactive labels and interaction stay on the native buttons. These layers
// never take clicks. The matching dark label pass sits above the metal.
@MainActor
final class PlaybackView: NSView {
    let silver = CALayer()
    let lettering = CALayer()
    private let stencil = CALayer()
    private var current: SilverLoop.Key?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(false)
        silver.shadowColor = NSColor.black.cgColor
        silver.shadowOpacity = 0.36
        silver.shadowRadius = 1.6
        silver.shadowOffset = CGSize(width: 0, height: 1.25)
        silver.contentsScale = 2
        layer?.addSublayer(silver)
        layer?.addSublayer(lettering)
    }
    required init?(coder: NSCoder) { nil }

    func setInk(_ image: CGImage, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lettering.contentsScale = scale
        lettering.contents = image
        CATransaction.commit()
    }

    private func place(_ rect: CGRect) {
        silver.frame = rect
        lettering.frame = rect
        // Crop a stationary text image in strip coordinates. Only the
        // crop changes as the fluid stretches, never the glyph geometry.
        lettering.contentsRect = CGRect(x: rect.minX / bounds.width, y: rect.minY / bounds.height,
                                       width: rect.width / bounds.width, height: rect.height / bounds.height)
    }

    func show(_ tile: MirrorPool.Tile) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if current != nil {
            silver.removeAnimation(forKey: "flow")
            current = nil
            silver.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        place(tile.rect)
        silver.contents = tile.image
        stencil.frame = lettering.bounds
        stencil.contents = tile.image
        if lettering.mask == nil { lettering.mask = stencil }
    }

    func play(_ loop: SilverLoop, at target: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        place(CGRect(x: target.minX, y: target.midY - 16, width: target.width, height: 32))
        lettering.mask = nil
        stencil.contents = nil
        if current == loop.key, silver.animation(forKey: "flow") != nil { return }
        current = loop.key
        let now = CACurrentMediaTime()
        let offset = now.truncatingRemainder(dividingBy: MirrorPool.period)
        let index = Int(offset * Double(loop.key.count) / MirrorPool.period)
        silver.contents = loop.atlas
        silver.contentsRect = loop.region(min(index, loop.key.count - 1))
        let movement = CAKeyframeAnimation(keyPath: "contentsRect")
        movement.values = (0..<loop.key.count).map { NSValue(rect: loop.region($0)) }
        movement.calculationMode = .discrete
        movement.duration = MirrorPool.period
        movement.beginTime = silver.convertTime(now, from: nil)
        movement.timeOffset = offset
        movement.repeatCount = .infinity
        silver.add(movement, forKey: "flow")
    }

    func stop() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        current = nil
        silver.removeAnimation(forKey: "flow")
        silver.contents = nil
        silver.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        stencil.contents = nil
        lettering.mask = nil
        lettering.contents = nil
        CATransaction.commit()
    }
}
