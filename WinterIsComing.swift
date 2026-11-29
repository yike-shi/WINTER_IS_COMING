// WinterIsComing — snow on your Mac desktop.
// Snow piles up on top of windows, the Dock and the bottom of the screen and flies off when you drag a
// window. Hover over the snow to roll snowballs, push them into each other, drag them with the mouse and
// stack three of them into a snowman. See README.md for the full list.
// Build: swiftc -O WinterIsComing.swift -o WinterIsComing
// Run:   ./WinterIsComing   (a ❄︎ icon appears in the menu bar: pause / snow amount / quit)

import Cocoa
import SpriteKit
import AVFoundation

// MARK: - Settings (feel free to tweak)

enum Cfg {
    static var targetFlakes = 120            // number of flakes falling at the same time
    static let colW: CGFloat = 3             // width of one column of the snow height map (px)
    static let windowPileMax: CGFloat = 16   // max snow height on top of a window
    static let groundPileMax: CGFloat = 34   // max snow height at the bottom of the screen
    static let gravity: CGFloat = 900        // gravity for snow sliding off
    static let pollInterval = 1.0 / 15.0     // how often window positions are checked (s)
    static let maxClumps = 900               // max number of falling snow clumps at once
    static let dockPileMax: CGFloat = 18     // max snow height on the Dock
    static let dockPad: CGFloat = 4          // extra width of the Dock pile on each side of the icon area
    static let dockTopOffset: CGFloat = -1   // lower it if the snow floats above the Dock, raise it if it sinks in
    static let fallSpeed: CGFloat = 1.5      // falling speed multiplier (1 = original, bigger = faster)
    static let flakesInFront = true          // some of the smallest flakes fall in front of windows, so they can reach the Dock
    static let inFrontFraction: CGFloat = 0.4 // share of the smallest layer that falls in front (0...1)
    static let ballStartRadius: CGFloat = 3  // a new snowball starts this small
    static let ballGrowthEfficiency: CGFloat = 0.6 // slower, precise size control
    static let maxBalls = 20                 // oldest resting snowballs are removed beyond this
    static let lightSpacing: CGFloat = 22    // distance between fairy light bulbs
    static let lightSpan: CGFloat = 120      // distance between the points where the wire is "hooked"
    static let lightSag: CGFloat = 9         // how far the wire droops between hooks
    static let lightInset: CGFloat = 14      // keep clear of the window's rounded corners
    static let bulbGlow: CGFloat = 19        // size of a bulb's soft glow
    static let bulbCore: CGFloat = 5.5       // size of a bulb's bright center
    static let dockGain: CGFloat = 3.0       // snow landing on the Dock counts this many times more, so it builds up
}

// Dock tracking is deliberately disabled: no Accessibility permission is requested.
@MainActor final class DockTracker {
    var lastError = "Dock tracking disabled for privacy"
    func frame() -> CGRect? { nil }
}

// Three depth layers: far = small, faint, slow; near = big, bright, fast
struct Layer {
    let size: ClosedRange<CGFloat>
    let speed: ClosedRange<CGFloat>
    let alpha: ClosedRange<CGFloat>
    let sway: ClosedRange<CGFloat>
    let wind: CGFloat
    let z: CGFloat
}

let layers: [Layer] = [
    Layer(size: 1.8...3.0, speed: 22...38,  alpha: 0.30...0.50, sway: 5...10,  wind: 0.5, z: 1),
    Layer(size: 3.0...4.8, speed: 40...65,  alpha: 0.60...0.80, sway: 9...16,  wind: 0.8, z: 2),
    Layer(size: 4.8...7.5, speed: 70...105, alpha: 0.85...1.00, sway: 14...24, wind: 1.1, z: 7),
]

@inline(__always) func rnd(_ a: CGFloat, _ b: CGFloat) -> CGFloat { CGFloat.random(in: a...b) }

// Soft round flake texture: solid center, fading edge
@MainActor func makeFlakeTexture() -> SKTexture {
    let s: CGFloat = 64
    let img = NSImage(size: NSSize(width: s, height: s), flipped: false) { _ in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        let colors = [
            CGColor(red: 1, green: 1, blue: 1, alpha: 1.0),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.6),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.0),
        ] as CFArray
        let locs: [CGFloat] = [0, 0.45, 1]
        guard let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locs) else { return false }
        let c = CGPoint(x: s / 2, y: s / 2)
        ctx.drawRadialGradient(grad, startCenter: c, startRadius: 0, endCenter: c, endRadius: s / 2, options: [])
        return true
    }
    return SKTexture(image: img)
}

// Snowball body: lit from the top-left, bluish shade at the bottom-right (this part never rotates)
@MainActor func makeSnowballTexture() -> SKTexture {
    let s: CGFloat = 512
    let img = NSImage(size: NSSize(width: s, height: s), flipped: false) { _ in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        ctx.addEllipse(in: CGRect(x: 1, y: 1, width: s - 2, height: s - 2))
        ctx.clip()
        let colors = [
            CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
            CGColor(red: 0.94, green: 0.96, blue: 1.00, alpha: 1),
            CGColor(red: 0.68, green: 0.75, blue: 0.88, alpha: 1),
        ] as CFArray
        let locs: [CGFloat] = [0, 0.55, 1]
        guard let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locs) else { return false }
        ctx.drawRadialGradient(grad,
                               startCenter: CGPoint(x: s * 0.38, y: s * 0.64), startRadius: 0,
                               endCenter: CGPoint(x: s * 0.5, y: s * 0.5), endRadius: s * 0.55,
                               options: [.drawsAfterEndLocation])
        return true
    }
    return SKTexture(image: img)
}

// Little grey-blue specks on top of the body; this layer rotates so you can see the ball roll
@MainActor func makeSpeckTexture() -> SKTexture {
    let s: CGFloat = 512
    let img = NSImage(size: NSSize(width: s, height: s), flipped: false) { _ in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        ctx.addEllipse(in: CGRect(x: 16, y: 16, width: s - 32, height: s - 32))
        ctx.clip()
        for _ in 0..<220 {
            let d = rnd(3, 10)
            ctx.setFillColor(CGColor(red: 0.66, green: 0.73, blue: 0.87, alpha: rnd(0.25, 0.55)))
            ctx.fillEllipse(in: CGRect(x: rnd(6, s - 14), y: rnd(6, s - 14), width: d, height: d))
        }
        return true
    }
    return SKTexture(image: img)
}

// MARK: - Snowball

@MainActor final class Snowball {
    let node = SKNode()
    let body: SKSpriteNode
    let specks: SKSpriteNode
    var x: CGFloat = 0
    var y: CGFloat = 0
    var r: CGFloat = Cfg.ballStartRadius
    weak var pile: Pile?         // the surface it rests on (nil while falling, dragged or stacked)
    weak var below: Snowball?    // the ball it is stacked on (snowman), if any
    var falling = false
    var breaksOnImpact = false
    var highDropArmed = false
    var fallPeakY: CGFloat = 0
    var dragging = false
    var vel = CGVector.zero
    var decor: SKNode?           // snowman face / scarf / buttons drawn on this ball

    init(body bodyTex: SKTexture, specks speckTex: SKTexture) {
        body = SKSpriteNode(texture: bodyTex)
        specks = SKSpriteNode(texture: speckTex)
        specks.zPosition = 0.1
        specks.zRotation = rnd(0, 6.28)
        node.zPosition = 6.5
        node.addChild(body)
        node.addChild(specks)
    }

    func layout() {
        node.position = CGPoint(x: x, y: y)
        let d = CGSize(width: r * 2, height: r * 2)
        body.size = d
        specks.size = d
    }

    func drop(vel v: CGVector) {
        fallPeakY = y
        falling = true
        dragging = false
        pile = nil
        below = nil
        vel = v
    }
}

// MARK: - Flake

@MainActor final class Flake {
    let node: SKSpriteNode
    var vel = CGVector.zero
    var size: CGFloat = 4
    var swayAmp: CGFloat = 0
    var swayFreq: CGFloat = 1
    var phase: CGFloat = 0
    var windFactor: CGFloat = 1
    var inFront = false          // true = falls in front of windows (ignores them), lands on Dock / ground
    var isClump = false          // true = clump sliding off a surface (affected by gravity)
    var ignoreID = -1            // don't land right back on the surface it came from
    var ignoreUntil: CGFloat = 0

    init(texture: SKTexture) { node = SKSpriteNode(texture: texture) }
}

// MARK: - Snow pile (a height map drawn as a smooth white mound)

@MainActor final class Pile {
    var minX: CGFloat
    var topY: CGFloat
    let width: CGFloat
    let maxH: CGFloat
    var h: [CGFloat]
    var caps: [CGFloat]          // max height per column, tapering at both ends so it looks rounded
    var occ: [Bool]              // whether this column is hidden behind a window in front
    let body = SKShapeNode()
    let shade = SKShapeNode()
    var dirty = false

    init(minX: CGFloat, topY: CGFloat, width: CGFloat, maxH: CGFloat, parent: SKNode) {
        self.minX = minX
        self.topY = topY
        self.width = width
        self.maxH = maxH
        let n = max(1, Int((width / Cfg.colW).rounded(.up)))
        h = Array(repeating: 0, count: n)
        occ = Array(repeating: false, count: n)
        caps = (0..<n).map { i in
            let edgeDist = min(CGFloat(i) + 0.5, CGFloat(n - i) - 0.5) * Cfg.colW
            let t = min(1, edgeDist / (maxH * 2.2))
            return maxH * t.squareRoot()
        }
        body.fillColor = NSColor(calibratedWhite: 1, alpha: 0.97)
        body.strokeColor = .clear
        body.lineWidth = 0
        body.zPosition = 5
        // light blue-grey layer underneath, like a shadow
        shade.fillColor = NSColor(calibratedRed: 0.70, green: 0.78, blue: 0.92, alpha: 0.9)
        shade.strokeColor = .clear
        shade.lineWidth = 0
        shade.zPosition = 4
        shade.position = CGPoint(x: 0, y: -1.5)
        parent.addChild(shade)
        parent.addChild(body)
    }

    var count: Int { h.count }
    var total: CGFloat { h.reduce(0, +) }

    func col(at x: CGFloat) -> Int? {
        guard x >= minX, x < minX + width else { return nil }
        let c = Int((x - minX) / Cfg.colW)
        return (c >= 0 && c < count) ? c : nil
    }
    func colX(_ c: Int) -> CGFloat { minX + (CGFloat(c) + 0.5) * Cfg.colW }
    func surface(_ c: Int) -> CGFloat { topY + h[c] }

    func add(at c: Int, amount: CGFloat) {
        let spread: [(Int, CGFloat)] = [(0, 1), (-1, 0.75), (1, 0.75), (-2, 0.45), (2, 0.45), (-3, 0.2), (3, 0.2)]
        for (o, w) in spread {
            let i = c + o
            guard i >= 0, i < count, !occ[i] else { continue }
            h[i] = min(caps[i], h[i] + amount * w)
        }
        dirty = true
    }

    // let snow slump sideways where the slope is too steep
    func relax() -> Bool {
        guard count > 1 else { return false }
        var moved = false
        for i in 0..<(count - 1) where !occ[i] && !occ[i + 1] {
            let d = h[i] - h[i + 1]
            if abs(d) > 1.0 {
                let m = (abs(d) - 1.0) * 0.3 * (d > 0 ? 1 : -1)
                h[i] = max(0, min(caps[i], h[i] - m))
                h[i + 1] = max(0, min(caps[i + 1], h[i + 1] + m))
                if abs(m) > 0.02 { moved = true }
            }
        }
        return moved
    }

    func clear() {
        for i in 0..<count { h[i] = 0 }
        dirty = true
    }

    func redraw() {
        guard dirty else { return }
        dirty = relax()
        if total < 0.5 {
            body.path = nil
            shade.path = nil
            return
        }
        let p = CGMutablePath()
        p.move(to: CGPoint(x: minX, y: topY))
        for c in 0..<count { p.addLine(to: CGPoint(x: colX(c), y: topY + (occ[c] ? 0 : h[c]))) }
        p.addLine(to: CGPoint(x: minX + width, y: topY))
        p.closeSubpath()
        body.path = p
        shade.path = p
    }

    func remove() {
        body.removeFromParent()
        shade.removeFromParent()
    }
}

// MARK: - Fairy lights

/// One glowing bulb: a soft colored glow with a brighter center that twinkles
@MainActor final class Bulb {
    let glow: SKSpriteNode
    let core: SKSpriteNode
    let phase = rnd(0, 6.28)
    let speed = rnd(1.2, 3.0)
    var pos = CGPoint.zero

    init(texture: SKTexture, color: NSColor) {
        glow = SKSpriteNode(texture: texture)
        glow.color = color
        glow.colorBlendFactor = 1
        glow.size = CGSize(width: Cfg.bulbGlow, height: Cfg.bulbGlow)
        core = SKSpriteNode(texture: texture)
        core.color = color.blended(withFraction: 0.2, of: .white) ?? color   // keep the center colorful
        core.colorBlendFactor = 1
        core.size = CGSize(width: Cfg.bulbCore, height: Cfg.bulbCore)
        core.zPosition = 0.1
    }

    /// reveal goes 0 → 1 as the bulb lights up after being hung
    func twinkle(_ t: CGFloat, reveal: CGFloat) {
        let k = 0.75 + 0.25 * sin(t * speed + phase)
        glow.alpha = 0.8 * k * reveal
        core.alpha = (0.85 + 0.15 * k) * reveal
    }
}

/// A string of fairy lights hanging just below the top edge of one window
@MainActor final class LightString {
    static let colors: [NSColor] = [
        NSColor(calibratedRed: 1.00, green: 0.10, blue: 0.12, alpha: 1),   // red
        NSColor(calibratedRed: 1.00, green: 0.62, blue: 0.00, alpha: 1),   // amber
        NSColor(calibratedRed: 0.05, green: 0.95, blue: 0.20, alpha: 1),   // green
        NSColor(calibratedRed: 0.10, green: 0.42, blue: 1.00, alpha: 1),   // blue
        NSColor(calibratedRed: 1.00, green: 0.15, blue: 0.62, alpha: 1),   // pink
    ]
    let node = SKNode()
    let wire = SKShapeNode()
    var bulbs: [Bulb] = []
    var rect = CGRect.null
    var hungAt: CGFloat = 0      // when this string was hung up
    var swing: CGFloat = 0       // extra droop while it bounces
    var sway: CGFloat = 0        // sideways swing of the bulbs
    static let swingTime: CGFloat = 1.4

    func animating(_ t: CGFloat) -> Bool { t - hungAt < LightString.swingTime }

    /// Just after being hung, the string bounces and the bulbs swing, then settle down (a damped wobble)
    func updateSwing(_ t: CGFloat) {
        let tau = t - hungAt
        guard tau < LightString.swingTime else { swing = 0; sway = 0; return }
        let e = exp(-4.0 * tau)
        swing = 0.9 * e * sin(13 * tau)
        sway = 3.5 * e * sin(9.5 * tau)
    }

    /// Bulbs light up one after another from left to right as the string is hung
    func reveal(_ i: Int, _ t: CGFloat) -> CGFloat {
        max(0, min(1, (t - hungAt - CGFloat(i) * 0.015) / 0.08))
    }

    init(parent: SKNode) {
        wire.strokeColor = NSColor(calibratedWhite: 0.12, alpha: 0.85)
        wire.lineWidth = 1.2
        node.zPosition = 5.5
        node.addChild(wire)
        parent.addChild(node)
    }

    /// Height of the wire at x: it droops between hooks like a real string of lights
    func wireY(_ x: CGFloat) -> CGFloat {
        let x0 = rect.minX + Cfg.lightInset
        let w = max(1, rect.width - 2 * Cfg.lightInset)
        let span = w / max(1, (w / Cfg.lightSpan).rounded())
        let f = max(0, min(1, ((x - x0) / span).truncatingRemainder(dividingBy: 1)))
        return rect.maxY - 3 - Cfg.lightSag * (1 + swing) * sin(.pi * f)
    }

    /// Follow the window; new bulbs are only made when its width changes
    func place(in r: CGRect, texture: SKTexture) {
        let w = max(0, r.width - 2 * Cfg.lightInset)
        let count = max(2, Int(w / Cfg.lightSpacing))
        rect = r
        if bulbs.count != count {
            for b in bulbs { b.glow.removeFromParent(); b.core.removeFromParent() }
            bulbs = (0..<count).map { Bulb(texture: texture, color: LightString.colors[$0 % LightString.colors.count]) }
            for b in bulbs { node.addChild(b.glow); node.addChild(b.core) }
        }
        for (i, b) in bulbs.enumerated() {
            let x = r.minX + Cfg.lightInset + (CGFloat(i) + 0.5) * w / CGFloat(bulbs.count)
            let dx = sway * (0.6 + 0.4 * sin(b.phase))      // each bulb swings a little differently
            b.pos = CGPoint(x: x + dx, y: wireY(x) - 4)     // bulbs hang just under the wire
            b.glow.position = b.pos
            b.core.position = b.pos
        }
    }

    /// Redraw the wire and hide the parts that are behind a window in front
    func applyVisibility(hidden: (CGPoint) -> Bool) {
        let p = CGMutablePath()
        var pen = false
        var x = rect.minX + Cfg.lightInset * 0.5
        while x <= rect.maxX - Cfg.lightInset * 0.5 {
            let pt = CGPoint(x: x, y: wireY(x))
            if hidden(pt) { pen = false }
            else if pen { p.addLine(to: pt) }
            else { p.move(to: pt); pen = true }
            x += 4
        }
        wire.path = p
        for b in bulbs {
            let h = hidden(b.pos)
            b.glow.isHidden = h
            b.core.isHidden = h
        }
    }

    func remove() { node.removeFromParent() }
}

// MARK: - Scene

final class SnowScene: SKScene {
    var flakes: [Flake] = []
    var pool: [Flake] = []
    var piles: [Int: Pile] = [:]                 // window number -> snow on top of it
    var lastRect: [Int: CGRect] = [:]
    var order: [(id: Int, rect: CGRect)] = []    // windows from front to back
    var ground: Pile?
    var tex: SKTexture?
    var lastT: TimeInterval = 0
    var pollAcc: CGFloat = 0
    var t: CGFloat = 0
    let myPID = getpid()
    let world = SKNode()
    let depositedSnow = SKNode()
    var snowfallEnabled = true
    var depositsVisible = true
    let dockTracker = DockTracker()
    var dockPile: Pile?
    var dockRect: CGRect?
    var dockAcc: CGFloat = 1
    var lastDockStatus = ""
    var lights: [Int: LightString] = [:]
    var lightsOn = UserDefaults.standard.bool(forKey: "fairyLights")   // off by default, remembered between launches
    var balls: [Snowball] = []
    weak var activeBall: Snowball?
    var screenFrame = CGRect.zero
    var lastMouse = CGPoint.zero
    var localMouse: CGPoint {
        let m = NSEvent.mouseLocation
        return CGPoint(x: m.x - screenFrame.minX, y: m.y - screenFrame.minY)
    }
    var ballTex: SKTexture?
    var dragBall: Snowball?
    var dragGroup: [Snowball] = []
    weak var dragHost: SnowScene?
    var sceneAtGlobalPoint: ((CGPoint) -> SnowScene?)?
    var dragLastEvent: TimeInterval = 0
    var missingSince: [Int: CGFloat] = [:]
    var dragTarget = CGPoint.zero
    var dragOffset = CGPoint.zero
    var dragVel = CGVector.zero
    var speckTex: SKTexture?
    static let dockID = -2

    override func didMove(to view: SKView) {
        backgroundColor = .clear
        lastMouse = localMouse
        tex = makeFlakeTexture()
        ballTex = makeSnowballTexture()
        speckTex = makeSpeckTexture()
        addChild(world)
        world.addChild(depositedSnow)
        depositedSnow.isHidden = !depositsVisible
        resetGround()
        if snowfallEnabled {
            for _ in 0..<Cfg.targetFlakes { spawnFlake(y: rnd(0, size.height)) }
        }
    }

    override func didChangeSize(_ oldSize: CGSize) {
        guard tex != nil else { return }
        resetGround()
    }

    func resetGround() {
        for b in balls where b.pile === ground { b.drop(vel: .zero) }
        ground?.remove()
        ground = Pile(minX: 0, topY: 0, width: size.width, maxH: Cfg.groundPileMax, parent: depositedSnow)
    }

    func clearAll() {
        for p in piles.values { p.clear(); p.redraw() }
        dockPile?.clear()
        dockPile?.redraw()
        ground?.clear()
        ground?.redraw()
        for b in balls { b.node.removeFromParent() }
        balls.removeAll()
        dragBall = nil
        dragGroup.removeAll()
        dragHost = nil
        activeBall = nil
    }

    func setSnowfall(_ enabled: Bool) {
        snowfallEnabled = enabled
        if !enabled {
            for i in flakes.indices.reversed() where !flakes[i].isClump { recycle(at: i) }
        }
    }

    func setDepositsVisible(_ visible: Bool) {
        depositsVisible = visible
        depositedSnow.isHidden = !visible
        activeBall = nil
        lastMouse = localMouse
        if !visible, dragBall == nil { view?.window?.ignoresMouseEvents = true }
    }

    // MARK: Flake pool

    func obtain() -> Flake {
        let f = pool.popLast() ?? Flake(texture: tex!)
        world.addChild(f.node)
        flakes.append(f)
        return f
    }

    func recycle(at i: Int) {
        let f = flakes[i]
        f.node.removeFromParent()
        flakes.swapAt(i, flakes.count - 1)
        flakes.removeLast()
        pool.append(f)
    }

    func spawnFlake(y: CGFloat? = nil) {
        guard snowfallEnabled else { return }
        let f = obtain()
        let r = CGFloat.random(in: 0...1)
        let li = r < 0.40 ? 0 : (r < 0.68 ? 1 : 2)   // 40% far, 28% middle, 32% near
        let L = layers[li]
        f.inFront = Cfg.flakesInFront && li == 0 && CGFloat.random(in: 0...1) < Cfg.inFrontFraction
        f.isClump = false
        f.ignoreID = -1
        f.size = CGFloat.random(in: L.size)
        f.vel = CGVector(dx: 0, dy: -CGFloat.random(in: L.speed) * Cfg.fallSpeed)
        f.swayAmp = CGFloat.random(in: L.sway)
        f.swayFreq = rnd(0.6, 1.6)
        f.phase = rnd(0, 6.28)
        f.windFactor = L.wind
        f.node.alpha = CGFloat.random(in: L.alpha)
        f.node.size = CGSize(width: f.size * 2.2, height: f.size * 2.2)
        f.node.zPosition = L.z
        f.node.position = CGPoint(x: rnd(-40, size.width + 40), y: y ?? size.height + rnd(2, 30))
    }

    func spawnClump(at p: CGPoint, vel: CGVector, sourceID: Int) {
        let f = obtain()
        f.node.removeFromParent()
        depositedSnow.addChild(f.node)
        f.isClump = true
        f.inFront = false
        f.size = rnd(2.5, 5)
        f.vel = vel
        f.ignoreID = sourceID
        f.ignoreUntil = t + 0.35
        f.node.alpha = 0.95
        f.node.size = CGSize(width: f.size * 2.2, height: f.size * 2.2)
        f.node.zPosition = 6
        f.node.position = p
    }

    // Turn a pile into falling clumps; vel is the window's velocity, so faster drags fling snow farther
    func release(_ p: Pile, vel: CGVector, id: Int) {
        let fling = CGVector(dx: max(-900, min(900, vel.dx * 0.5)),
                             dy: max(-300, min(500, vel.dy * 0.4)))
        // Snowballs sitting on this surface get flung off too
        for b in balls where b.pile === p {
            b.drop(vel: CGVector(dx: fling.dx + rnd(-30, 30), dy: fling.dy + rnd(20, 80)))
        }
        let total = p.total
        guard total > 0.5 else { p.clear(); return }
        let budget = CGFloat(max(0, Cfg.maxClumps - flakes.count + Cfg.targetFlakes))
        let k = min(1, budget / max(1, total / 3.5))
        for c in 0..<p.count where p.h[c] > 0.6 {
            var amount = p.h[c] / 3.5 * k
            while amount > 0 {
                if amount < 1 && CGFloat.random(in: 0...1) > amount { break }
                spawnClump(at: CGPoint(x: p.colX(c) + rnd(-1.5, 1.5), y: p.topY + rnd(0, p.h[c])),
                           vel: CGVector(dx: fling.dx + rnd(-40, 40), dy: fling.dy + rnd(10, 80)),
                           sourceID: id)
                amount -= 1
            }
        }
        p.clear()
    }

    // MARK: Per-frame update

    override func update(_ currentTime: TimeInterval) {
        if lastT == 0 { lastT = currentTime }
        let dt = CGFloat(min(currentTime - lastT, 1.0 / 20.0))
        lastT = currentTime
        t += dt
        pollAcc += dt
        if Double(pollAcc) >= Cfg.pollInterval {
            pollWindows(dt: pollAcc)
            pollAcc = 0
        }
        stepFlakes(dt)
        updateMouseCapture()
        if dragBall != nil {
            let global = NSEvent.mouseLocation
            updateDrag(global: global, now: ProcessInfo.processInfo.systemUptime)
            if NSEvent.pressedMouseButtons & 1 == 0 {
                finishDrag(global: global, now: ProcessInfo.processInfo.systemUptime)
            }
        } else if !balls.contains(where: { $0.dragging }) {
            updateRolling()
        }
        stepBalls(dt)
        if lightsOn {
            if lights.values.contains(where: { $0.animating(t) }) { updateLights() }   // smooth swing, every frame
            for s in lights.values {
                for (i, b) in s.bulbs.enumerated() { b.twinkle(t, reveal: s.reveal(i, t)) }
            }
        }
    }

    // MARK: Fairy lights

    func setLights(_ on: Bool) {
        lightsOn = on
        UserDefaults.standard.set(on, forKey: "fairyLights")
        updateLights()
    }

    /// Hang a string of lights on every window, following it when it moves
    func updateLights() {
        guard lightsOn, let tex = tex else {
            for s in lights.values { s.remove() }
            lights.removeAll()
            return
        }
        var alive = Set<Int>()
        for (i, item) in order.enumerated() {
            alive.insert(item.id)
            let s: LightString
            if let existing = lights[item.id] { s = existing } else {
                s = LightString(parent: world)
                s.hungAt = t
                lights[item.id] = s
            }
            if s.rect != item.rect || s.animating(t) {
                s.updateSwing(t)
                s.place(in: item.rect, texture: tex)
            }
            s.applyVisibility { pt in
                if pt.y > self.size.height { return true }
                for j in 0..<i where self.order[j].rect.contains(pt) { return true }
                return false
            }
        }
        for (id, s) in lights where !alive.contains(id) {
            s.remove()
            lights[id] = nil
        }
    }

    // MARK: Dragging & snowmen

    /// The overlay normally lets every click through. Only while the mouse is over a snowball (or dragging one)
    /// does it catch clicks, so you can grab the ball without clicking the window underneath.
    func updateMouseCapture() {
        guard let w = view?.window else { return }
        let capture = dragBall != nil || (depositsVisible && ballAt(localMouse) != nil)
        if w.ignoresMouseEvents == capture { w.ignoresMouseEvents = !capture }
    }

    /// The visible, resting snowball under a point (top of a stack first)
    func ballAt(_ m: CGPoint) -> Snowball? {
        guard depositsVisible else { return nil }
        var best: Snowball?
        for b in balls where !b.falling && !b.dragging && !b.node.isHidden {
            let dx = m.x - b.x, dy = m.y - b.y
            if dx * dx + dy * dy <= (b.r + 2) * (b.r + 2), best == nil || b.y > best!.y { best = b }
        }
        return best
    }

    func above(_ b: Snowball) -> Snowball? { balls.first { $0.below === b } }

    func base(of b: Snowball) -> Snowball {
        var x = b
        while let y = x.below { x = y }
        return x
    }

    /// Balls in a stack from the bottom up
    func stack(from base: Snowball) -> [Snowball] {
        var out = [base]
        while let a = above(out.last!), out.count < 10 { out.append(a) }
        return out
    }

    override func mouseDown(with event: NSEvent) {
        let m = event.location(in: self)
        guard let b = ballAt(m) else { return }
        beginDrag(b, global: CGPoint(x: m.x + screenFrame.minX, y: m.y + screenFrame.minY),
                  now: ProcessInfo.processInfo.systemUptime)
    }

    func beginDrag(_ b: Snowball, global: CGPoint, now: TimeInterval) {
        guard dragBall == nil else { return }
        let root = base(of: b)
        dragGroup = stack(from: root)
        dragHost = self
        root.pile = nil
        root.below = nil
        for (i, member) in dragGroup.enumerated() {
            member.dragging = true
            member.falling = false
            member.breaksOnImpact = false
            member.highDropArmed = false
            member.node.isHidden = false
            member.node.zPosition = 8 + CGFloat(i) * 0.3
        }
        dragBall = root
        activeBall = nil
        dragOffset = CGPoint(x: root.x + screenFrame.minX - global.x,
                             y: root.y + screenFrame.minY - global.y)
        dragTarget = global
        dragVel = .zero
        dragLastEvent = now
    }

    override func mouseDragged(with event: NSEvent) {
        updateDrag(global: NSEvent.mouseLocation, now: ProcessInfo.processInfo.systemUptime)
    }

    func updateDrag(global: CGPoint, now: TimeInterval) {
        guard let root = dragBall else { return }
        let distance = hypot(global.x - dragTarget.x, global.y - dragTarget.y)
        if distance > 0.1 {
            let dt = max(0.008, now - dragLastEvent)
            dragVel = CGVector(dx: (global.x - dragTarget.x) / dt, dy: (global.y - dragTarget.y) / dt)
            dragLastEvent = now
            dragTarget = global
        }
        let old = dragHost ?? self
        let host = sceneAtGlobalPoint?(global) ?? old
        if old !== host {
            let ids = Set(dragGroup.map { ObjectIdentifier($0) })
            old.balls.removeAll { ids.contains(ObjectIdentifier($0)) }
            old.activeBall = nil
            for member in dragGroup {
                member.node.removeFromParent()
                host.depositedSnow.addChild(member.node)
                host.balls.append(member)
            }
            host.activeBall = nil
            dragHost = host
        }
        root.x = global.x + dragOffset.x - host.screenFrame.minX
        root.y = global.y + dragOffset.y - host.screenFrame.minY
        root.layout()
        var under = root
        for member in dragGroup.dropFirst() {
            member.x = under.x
            member.y = under.y + under.r + member.r * 0.82
            member.layout()
            under = member
        }
        host.lastMouse = host.localMouse
    }

    override func mouseUp(with event: NSEvent) {
        finishDrag(global: NSEvent.mouseLocation, now: ProcessInfo.processInfo.systemUptime)
    }

    func finishDrag(global: CGPoint, now: TimeInterval) {
        guard let b = dragBall else { return }
        updateDrag(global: global, now: now)
        let host = dragHost ?? self
        let group = dragGroup
        let recent = now - dragLastEvent < 0.15
        let velocity = dragVel
        let thrown = recent && hypot(velocity.dx, velocity.dy) > 850
        dragBall = nil
        dragGroup = []
        dragHost = nil
        host.finishDrop(b, group: group, thrown: thrown, velocity: velocity)
    }

    func finishDrop(_ b: Snowball, group: [Snowball], thrown: Bool, velocity: CGVector) {
        for (i, member) in group.enumerated() {
            member.dragging = false
            member.node.zPosition = 6.5 + CGFloat(i) * 0.3
        }
        if !thrown, group.count == 1, let target = stackTarget(for: b) {
            b.below = target
            b.vel = .zero
            let st = stack(from: base(of: b))
            for (i, x) in st.enumerated() { x.node.zPosition = 6.5 + CGFloat(i) * 0.3 }
            if st.count == 3 { makeSnowman(st) }
        } else {
            b.x = min(max(b.x, b.r), max(b.r, size.width - b.r))
            b.y = max(b.r, b.y)
            b.breaksOnImpact = thrown
            b.highDropArmed = true
            b.drop(vel: thrown ? CGVector(dx: max(-600, min(600, velocity.dx * 0.5)),
                                          dy: max(-400, min(400, velocity.dy * 0.5))) : .zero)
        }
        activeBall = nil
    }

    /// A ball dropped just above another ball (that isn't already a full snowman) gets stacked on it
    func stackTarget(for b: Snowball) -> Snowball? {
        var best: Snowball?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for c in balls where c !== b && !c.falling && !c.dragging && !c.node.isHidden {
            guard above(c) == nil, stack(from: base(of: c)).count < 3 else { continue }
            let dx = abs(b.x - c.x), dy = b.y - c.y
            let contact = c.r + b.r * 0.82
            let tolerance = max(24, min(65, b.r * 0.25))
            guard dx < c.r * 0.9 + b.r * 0.3, dy > 0, abs(dy - contact) <= tolerance else { continue }
            if dx < bestDist { best = c; bestDist = dx }
        }
        return best
    }

    func removeDecor(stackOf b: Snowball) {
        for x in stack(from: base(of: b)) {
            x.decor?.removeFromParent()
            x.decor = nil
        }
    }

    /// Three stacked balls become a snowman: face and scarf on the head, buttons and stick arms on the body
    func makeSnowman(_ st: [Snowball]) {
        let body = st[1], head = st[2]
        removeDecor(stackOf: head)
        let R = head.r

        let h = SKNode()
        h.zPosition = 0.5
        for sx in [-1.0, 1.0] as [CGFloat] {
            let eye = SKShapeNode(circleOfRadius: max(1, R * 0.09))
            eye.fillColor = NSColor(calibratedWhite: 0.08, alpha: 1)
            eye.strokeColor = .clear
            eye.position = CGPoint(x: sx * R * 0.3, y: R * 0.22)
            h.addChild(eye)
        }
        let nose = CGMutablePath()
        nose.move(to: CGPoint(x: R * 0.02, y: R * 0.06))
        nose.addLine(to: CGPoint(x: R * 0.75, y: -R * 0.04))
        nose.addLine(to: CGPoint(x: R * 0.02, y: -R * 0.12))
        nose.closeSubpath()
        let carrot = SKShapeNode(path: nose)
        carrot.fillColor = NSColor(calibratedRed: 0.96, green: 0.52, blue: 0.13, alpha: 1)
        carrot.strokeColor = .clear
        h.addChild(carrot)
        for k in 0..<5 {
            let a = CGFloat.pi * (1.2 + 0.15 * CGFloat(k))
            let dot = SKShapeNode(circleOfRadius: max(0.7, R * 0.05))
            dot.fillColor = NSColor(calibratedWhite: 0.1, alpha: 1)
            dot.strokeColor = .clear
            dot.position = CGPoint(x: cos(a) * R * 0.42, y: sin(a) * R * 0.42 - R * 0.05)
            h.addChild(dot)
        }
        let red = NSColor(calibratedRed: 0.82, green: 0.16, blue: 0.18, alpha: 1)
        let scarf = SKShapeNode(rect: CGRect(x: -R * 0.85, y: -R * 0.98, width: R * 1.7, height: R * 0.3),
                                cornerRadius: R * 0.12)
        scarf.fillColor = red
        scarf.strokeColor = .clear
        h.addChild(scarf)
        let tail = SKShapeNode(rect: CGRect(x: R * 0.3, y: -R * 1.55, width: R * 0.28, height: R * 0.7),
                               cornerRadius: R * 0.08)
        tail.fillColor = red
        tail.strokeColor = .clear
        tail.zRotation = -0.15
        h.addChild(tail)
        head.node.addChild(h)
        head.decor = h

        let B = body.r
        let bd = SKNode()
        bd.zPosition = 0.5
        for k in 0..<3 {
            let btn = SKShapeNode(circleOfRadius: max(0.8, B * 0.07))
            btn.fillColor = NSColor(calibratedWhite: 0.08, alpha: 1)
            btn.strokeColor = .clear
            btn.position = CGPoint(x: 0, y: B * (0.35 - 0.33 * CGFloat(k)))
            bd.addChild(btn)
        }
        let brown = NSColor(calibratedRed: 0.42, green: 0.28, blue: 0.16, alpha: 1)
        for sx in [-1.0, 1.0] as [CGFloat] {
            let arm = CGMutablePath()
            arm.move(to: CGPoint(x: sx * B * 0.85, y: B * 0.15))
            arm.addLine(to: CGPoint(x: sx * B * 1.75, y: B * 0.65))
            arm.move(to: CGPoint(x: sx * B * 1.4, y: B * 0.45))
            arm.addLine(to: CGPoint(x: sx * B * 1.55, y: B * 0.85))
            let stick = SKShapeNode(path: arm)
            stick.strokeColor = brown
            stick.lineWidth = max(1.2, B * 0.09)
            stick.lineCap = .round
            bd.addChild(stick)
        }
        body.node.addChild(bd)
        body.decor = bd
    }

    // MARK: Snowballs

    /// Is the mouse inside the snow band of this pile (a bit below the edge up to a bit above the snow)?
    func mouseOver(_ p: Pile, _ m: CGPoint) -> Bool {
        guard let c = p.col(at: m.x), !p.occ[c] else { return false }
        return m.y >= p.topY - 6 && m.y <= p.topY + p.h[c] + 14
    }

    /// Which snow surface is the mouse hovering over? Dock first, then windows front to back, then the ground.
    func surfaceUnderMouse(_ m: CGPoint) -> Pile? {
        // Hovering over a snowball counts as hovering over the snow it sits on. Without this, a big ball
        // stops rolling as soon as the cursor rises above the thin snow band, which makes pushing jerky.
        for b in balls where !b.falling && !b.dragging && !b.node.isHidden && b.below == nil {
            guard let p = b.pile, abs(m.x - b.x) < b.r + 8 else { continue }
            if m.y >= p.topY - 6 && m.y <= p.topY + 2 * b.r + 8 { return p }
        }
        if let d = dockPile, mouseOver(d, m) { return d }
        if let dr = dockRect, dr.contains(m) { return nil }
        for item in order {
            if let p = piles[item.id], mouseOver(p, m) { return p }
            if item.rect.contains(m) { return nil }      // over a window's content
        }
        if let g = ground, mouseOver(g, m) { return g }
        return nil
    }

    func updateRolling() {
        guard depositsVisible else { activeBall = nil; lastMouse = localMouse; return }
        let m = localMouse
        let dx = m.x - lastMouse.x
        lastMouse = m
        guard CGRect(origin: .zero, size: size).contains(m), let p = surfaceUnderMouse(m) else { activeBall = nil; return }
        guard NSEvent.pressedMouseButtons & 1 == 0, abs(dx) > 0.2 else { return }

        // Keep rolling the current ball, pick up a resting one under the mouse, or start a new one
        if let b = activeBall, b.pile === p, above(b) == nil, abs(b.x - (m.x - dx)) < b.r + 25 {   // ball was at the previous mouse x
            // keep it
        } else if let b = balls.first(where: { !$0.falling && $0.pile === p && abs($0.x - m.x) < $0.r + 10 }) {
            guard above(b) == nil else { activeBall = nil; return }   // don't roll the bottom of a snowman
            activeBall = b
        } else if balls.count < 100, let c = p.col(at: m.x), p.h[c] > 1.5 {
            let b = Snowball(body: ballTex!, specks: speckTex!)
            b.x = m.x
            b.pile = p
            b.y = p.topY + b.r - 1.5
            b.layout()
            depositedSnow.addChild(b.node)
            balls.append(b)
            activeBall = b
            trimBalls()
        } else {
            activeBall = nil
            return
        }
        guard let b = activeBall else { return }

        // Move the ball to the mouse, staying on the surface
        let newX = supportedX(m.x, radius: b.r, on: p)
        let moved = newX - b.x
        guard abs(moved) > 0.01 else { return }
        let oldX = b.x
        roll(b, on: p, to: newX)
        push(from: b, oldX: oldX, dir: moved > 0 ? 1 : -1, on: p)
    }

    // A ball may grow until its diameter nearly fills the display. Narrow ledges
    // support its center rather than requiring its entire diameter to fit.
    var maxBallRadius: CGFloat { max(Cfg.ballStartRadius, min(size.width, size.height) * 0.48) }

    func supportedX(_ x: CGFloat, radius: CGFloat, on p: Pile) -> CGFloat {
        let margin = min(radius, p.width * 0.24)
        let lo = max(p.minX + margin, min(radius, size.width / 2))
        let hi = min(p.minX + p.width - margin, max(size.width - radius, size.width / 2))
        if lo <= hi { return min(max(x, lo), hi) }
        return min(max(x, p.minX + margin), p.minX + p.width - margin)
    }

    /// Grow from actual snow collected; repeated rolling over a bare surface adds no size.
    func roll(_ b: Snowball, on p: Pile, to newX: CGFloat) {
        let destination = supportedX(newX, radius: b.r, on: p)
        let moved = destination - b.x
        guard abs(moved) > 0.01 else { return }
        let cap = maxBallRadius
        if b.r < cap {
            let from = min(b.x, destination) - b.r * 0.85
            let to = max(b.x, destination) + b.r * 0.85
            let frac = min(0.85, 0.95 * abs(moved) / max(6, b.r))
            let efficiency = Cfg.ballGrowthEfficiency
            let remaining = CGFloat.pi * (cap * cap - b.r * b.r) / (Cfg.colW * efficiency)
            var collected: CGFloat = 0
            if let c0 = p.col(at: max(from, p.minX)), let c1 = p.col(at: min(to, p.minX + p.width - 0.01)), c0 <= c1 {
                for c in c0...c1 where !p.occ[c] {
                    let take = min(p.h[c] * frac, max(0, remaining - collected))
                    p.h[c] -= take
                    collected += take
                    if collected >= remaining { break }
                }
                if collected > 0 { p.dirty = true }
            }
            let area = CGFloat.pi * b.r * b.r + collected * Cfg.colW * efficiency
            b.r = min(cap, (area / .pi).squareRoot())
        }
        b.x = supportedX(destination, radius: b.r, on: p)
        b.y = p.topY + b.r - 1.5
        b.specks.zRotation -= moved / b.r
        b.layout()
    }

    /// The moving ball pushes any ball it touches in front of it; that ball can push the next one, and so on.
    /// A ball pushed past the end of a surface falls off.
    func push(from b: Snowball, oldX: CGFloat, dir: CGFloat, on p: Pile) {
        // Look for balls ahead of where the pusher *was*: after a fast mouse move it may already have
        // jumped past a ball, and that ball must still be pushed instead of being passed through.
        let ahead = balls
            .filter { $0 !== b && !$0.falling && !$0.dragging && $0.pile === p && ($0.x - oldX) * dir > 0 }
            .sorted { abs($0.x - oldX) < abs($1.x - oldX) }
        var pusher = b
        for o in ahead {
            let need = pusher.x + dir * (pusher.r + o.r)     // where o must be to just touch the pusher
            guard (need - o.x) * dir > 0 else { break }       // not touching: the chain stops here
            let margin = min(o.r, p.width * 0.24)
            let lo = p.minX + margin, hi = p.minX + p.width - margin
            if need < lo || need > hi {
                o.x = need
                o.drop(vel: CGVector(dx: dir * 140, dy: 40))  // pushed off the edge
            } else {
                roll(o, on: p, to: need)
            }
            pusher = o
        }
    }

    func trimBalls() { /* Keep existing balls until an explicit throw or Clear Snow. */ }

    static let breakDropHeight: CGFloat = 120
    func shouldShatter(_ b: Snowball, surfaceY: CGFloat) -> Bool {
        b.breaksOnImpact || (b.highDropArmed &&
            (b.fallPeakY - b.r - surfaceY >= Self.breakDropHeight || -b.vel.dy >= 470))
    }

    func shatter(_ root: Snowball, on p: Pile?) {
        let group = stack(from: root)
        let ids = Set(group.map { ObjectIdentifier($0) })
        // All pieces disappear together; retain their last physical positions for the powder.
        for member in group {
            member.vel = root.vel
            if let p { splat(member, on: p) }
            else { poof(member) }
            member.node.removeFromParent()
            member.below = nil
            member.pile = nil
            if activeBall === member { activeBall = nil }
        }
        balls.removeAll { ids.contains(ObjectIdentifier($0)) }
    }

    func stepBalls(_ dt: CGFloat) {
        // Integrate roots first, then update whole stacks in bottom-to-top order.
        for b in balls.filter({ $0.below == nil && !$0.dragging }) {
            if b.falling {
                let prevBottom = b.y - b.r
                b.vel.dy -= Cfg.gravity * dt
                b.x += b.vel.dx * dt
                b.y += b.vel.dy * dt
                b.fallPeakY = max(b.fallPeakY, b.y)
                b.specks.zRotation -= b.vel.dx * dt / b.r
                if b.vel.dy < 0, let p = landingSurface(x: b.x, from: prevBottom, to: b.y - b.r) {
                    let surfaceY = p.col(at: b.x).map { p.surface($0) } ?? p.topY
                    b.y = surfaceY + b.r
                    if shouldShatter(b, surfaceY: surfaceY) {
                        var under = b
                        for member in stack(from: b).dropFirst() {
                            member.x = under.x
                            member.y = under.y + under.r + member.r * 0.82
                            under = member
                        }
                        shatter(b, on: p)
                        continue
                    }
                    land(b, on: p)
                } else if b.y < -b.r * 2 || b.x < -100 || b.x > size.width + 100 {
                    if b.breaksOnImpact || (b.highDropArmed && b.fallPeakY - b.y >= Self.breakDropHeight) {
                        shatter(b, on: nil)
                        continue
                    } else if let g = ground {
                        b.x = min(max(b.x, b.r), max(b.r, size.width - b.r))
                        land(b, on: g)
                    }
                }
            } else if let p = b.pile {
                if let c = p.col(at: b.x) {
                    b.node.isHidden = p.body.isHidden || p.occ[c]
                } else { b.node.isHidden = true }
                b.y = p.topY + b.r - 1.5
            } else {
                b.drop(vel: .zero)
            }
            b.layout()
            var under = b
            for member in stack(from: b).dropFirst() {
                member.x = under.x
                member.y = under.y + under.r + member.r * 0.82
                member.node.isHidden = under.node.isHidden
                member.layout()
                under = member
            }
        }
    }

    /// Highest visible surface actually crossed during the current falling step.
    func landingSurface(x: CGFloat, from top: CGFloat, to bottom: CGFloat) -> Pile? {
        var hit: Pile?
        var height = -CGFloat.greatestFiniteMagnitude
        func consider(_ p: Pile, ground: Bool = false) {
            guard let c = p.col(at: x), ground || !p.occ[c] else { return }
            let y = p.surface(c)
            guard (top >= y - 2 || ground), bottom <= y, y > height else { return }
            height = y
            hit = p
        }
        if let d = dockPile { consider(d) }
        for item in order {
            if let p = piles[item.id] { consider(p) }
        }
        if let g = ground { consider(g, ground: true) }
        return hit
    }

    /// A falling ball bursts where it lands: its snow becomes a mound on that surface, plus a puff of powder
    func splat(_ b: Snowball, on p: Pile) {
        if let c0 = p.col(at: b.x) {
            let snow = CGFloat.pi * b.r * b.r * 0.7 / Cfg.colW     // ball area -> total column height
            let half = max(2, Int(b.r * 1.4 / Cfg.colW))
            var sum: CGFloat = 0
            for o in -half...half { sum += 1 - abs(CGFloat(o)) / CGFloat(half + 1) }
            for o in -half...half {
                let i = c0 + o
                guard i >= 0, i < p.count, !p.occ[i] else { continue }
                let w = (1 - abs(CGFloat(o)) / CGFloat(half + 1)) / sum
                p.h[i] = min(p.caps[i], p.h[i] + snow * w)
            }
            p.dirty = true
        }
        let budget = max(0, Cfg.maxClumps - flakes.count + Cfg.targetFlakes)
        for _ in 0..<min(budget, min(100, Int(b.r * 1.2) + 8)) {
            spawnClump(at: CGPoint(x: b.x + rnd(-b.r, b.r), y: b.y - b.r * 0.5 + rnd(0, b.r * 0.5)),
                       vel: CGVector(dx: b.vel.dx * 0.2 + rnd(-90, 90), dy: rnd(60, 180)),
                       sourceID: -3)
        }
    }

    /// A falling ball comes to rest on a surface and can be rolled again from there (currently unused)
    func land(_ b: Snowball, on p: Pile) {
        b.falling = false
        b.breaksOnImpact = false
        b.highDropArmed = false
        b.vel = .zero
        b.pile = p
        b.x = supportedX(b.x, radius: b.r, on: p)
        b.y = p.topY + b.r - 1.5
    }

    /// A falling snowball bursts into loose snow when it hits the ground
    func poof(_ b: Snowball) {
        let n = min(max(0, Cfg.maxClumps - flakes.count + Cfg.targetFlakes), min(100, Int(b.r * 1.6)))
        for _ in 0..<n {
            spawnClump(at: CGPoint(x: b.x + rnd(-b.r, b.r), y: b.y + rnd(-b.r * 0.5, b.r * 0.5)),
                       vel: CGVector(dx: b.vel.dx * 0.3 + rnd(-90, 90), dy: rnd(40, 170)),
                       sourceID: -3)
        }
    }

    // Read all window frames (macOS origin is top-left, SpriteKit is bottom-left, so flip y)
    func pollWindows(dt: CGFloat) {
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? size.height
        var newOrder: [(id: Int, rect: CGRect)] = []
        if let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            for w in info {
                guard let layerN = w[kCGWindowLayer as String] as? NSNumber, layerN.intValue == 0,
                      let pidN = w[kCGWindowOwnerPID as String] as? NSNumber, pidN.int32Value != myPID,
                      let numN = w[kCGWindowNumber as String] as? NSNumber,
                      let bd = w[kCGWindowBounds as String] as? NSDictionary,
                      let b = CGRect(dictionaryRepresentation: bd as CFDictionary) else { continue }
                let alpha = (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
                if alpha < 0.05 || b.width < 80 || b.height < 40 { continue }
                let global = CGRect(x: b.minX, y: primaryTop - b.maxY, width: b.width, height: b.height)
                guard global.intersects(screenFrame) else { continue }
                let left = max(global.minX, screenFrame.minX)
                let right = min(global.maxX, screenFrame.maxX)
                guard right > left else { continue }
                newOrder.append((id: numN.intValue,
                                 rect: CGRect(x: left - screenFrame.minX, y: global.minY - screenFrame.minY,
                                              width: right - left, height: global.height)))
            }
        }

        // Keep transiently absent windows (Mission Control / Spaces) intact.
        let alive = Set(newOrder.map { $0.id })
        for (id, pile) in piles where !alive.contains(id) {
            if missingSince[id] == nil { missingSince[id] = t }
            pile.body.isHidden = true
            pile.shade.isHidden = true
            for b in balls where b.pile === pile { b.node.isHidden = true }
            // Bound memory; retire only after a long absence, without a snow avalanche.
            if t - (missingSince[id] ?? t) > 600 && !balls.contains(where: { $0.pile === pile }) {
                pile.remove()
                piles[id] = nil
                lastRect[id] = nil
                missingSince[id] = nil
            }
        }

        for item in newOrder {
            let id = item.id, r = item.rect
            missingSince[id] = nil
            if let pile = piles[id], let old = lastRect[id] {
                let dx = r.minX - old.minX
                if abs(old.width - r.width) > 0.5 {
                    let replacement = Pile(minX: r.minX, topY: r.maxY, width: r.width, maxH: Cfg.windowPileMax, parent: depositedSnow)
                    for c in 0..<replacement.count {
                        let previous = min(pile.count - 1, Int(Double(c) * Double(pile.count) / Double(replacement.count)))
                        replacement.h[c] = min(replacement.caps[c], pile.h[previous])
                    }
                    replacement.dirty = true
                    for b in balls where b.pile === pile {
                        b.x = r.minX + (b.x - old.minX) * r.width / max(1, old.width)
                        b.pile = replacement
                    }
                    pile.remove()
                    piles[id] = replacement
                } else if abs(dx) > 0.3 || abs(old.maxY - r.maxY) > 0.3 {
                    pile.minX = r.minX
                    pile.topY = r.maxY
                    pile.dirty = true
                    for b in balls where b.pile === pile { b.x += dx }
                }
            } else {
                piles[id] = Pile(minX: r.minX, topY: r.maxY, width: r.width, maxH: Cfg.windowPileMax, parent: depositedSnow)
            }
            piles[id]?.body.isHidden = false
            piles[id]?.shade.isHidden = false
            lastRect[id] = r
        }
        order = newOrder

        // The Dock rarely changes; checking every 0.5 s is enough
        dockAcc += dt
        if dockAcc >= 0.5 {
            dockAcc = 0
            updateDock()
        }

        computeOcclusion()
        updateLights()
        for p in piles.values { p.redraw() }
        dockPile?.redraw()
        ground?.redraw()
    }

    func updateDock() {
        var r: CGRect? = nil
        var status: String
        if let f = dockTracker.frame() {
            var s = CGRect(x: f.minX - Cfg.dockPad, y: size.height - f.maxY,
                           width: f.width + 2 * Cfg.dockPad, height: f.height)
            // The AX frame can reach a bit above the visible Dock shelf. When the Dock is always
            // shown, the space macOS reserves for it (bottom of visibleFrame) is a better top edge.
            if let screen = NSScreen.screens.first {
                let reserved = screen.visibleFrame.minY - screen.frame.minY
                if reserved > 10 && reserved < s.maxY { s.size.height = reserved - s.minY }
            }
            // Only handle a Dock that sits at the bottom of the screen and is currently on screen.
            // With auto-hide, a hidden Dock is reported below the screen edge, so it fails this check.
            if s.width > s.height && s.minY < 40 && s.maxY > 8 {
                r = s
                status = "found at x=\(Int(s.minX)) width=\(Int(s.width)) top=\(Int(s.maxY)) (AX top \(Int(size.height - f.minY)), screen \(Int(size.width))x\(Int(size.height)))"
            } else {
                status = "ignored (not at bottom or hidden), AX frame = \(f)"
            }
        } else {
            status = "not found: \(dockTracker.lastError)"
        }
        // Log only problems, and only when the status changes, so the terminal stays quiet
        let key = status.components(separatedBy: " at ").first ?? status
        if key != lastDockStatus {
            if r == nil { print("❄︎ Dock " + status) }
            lastDockStatus = key
        }
        if let old = dockRect, let r = r,
           abs(old.minX - r.minX) < 0.5, abs(old.width - r.width) < 0.5, abs(old.maxY - r.maxY) < 0.5 {
            return
        }
        // Dock resized (new app opened, magnification): drop its snow and start again
        if let p = dockPile {
            release(p, vel: .zero, id: SnowScene.dockID)
            p.remove()
            dockPile = nil
        }
        dockRect = r
        if let r = r {
            dockPile = Pile(minX: r.minX, topY: r.maxY + Cfg.dockTopOffset, width: r.width,
                            maxH: Cfg.dockPileMax, parent: depositedSnow)
        }
    }

    // Parts of a window top hidden behind a front window get no snow and aren't drawn
    func computeOcclusion() {
        for (i, item) in order.enumerated() {
            guard let p = piles[item.id] else { continue }
            for c in 0..<p.count {
                let pt = CGPoint(x: p.colX(c), y: p.topY + 1)
                var o = pt.x < 0 || pt.x > size.width || pt.y > size.height
                if !o {
                    for j in 0..<i where order[j].rect.contains(pt) { o = true; break }
                }
                if o != p.occ[c] {
                    p.occ[c] = o

                    p.dirty = true
                }
            }
        }
        if let g = ground {
            for c in 0..<g.count {
                let pt = CGPoint(x: g.colX(c), y: 1)
                var o = false
                for item in order where item.rect.contains(pt) { o = true; break }
                if o != g.occ[c] {
                    g.occ[c] = o

                    g.dirty = true
                }
            }
        }
    }

    func stepFlakes(_ dt: CGFloat) {
        // A few sines at different frequencies add up to gusty wind
        let wind = 14 * sin(t * 0.11) + 9 * sin(t * 0.37 + 1.3) + 6 * sin(t * 0.9 + 0.4)
        var normal = 0
        var i = flakes.count - 1
        while i >= 0 {
            let f = flakes[i]
            var p = f.node.position
            let prevY = p.y

            if f.isClump {
                f.vel.dy -= Cfg.gravity * dt
                f.vel.dx *= max(0, 1 - 1.2 * dt)
                p.x += f.vel.dx * dt
                p.y += f.vel.dy * dt
            } else {
                let sway = sin(t * f.swayFreq + f.phase) * f.swayAmp
                p.x += (wind * f.windFactor + sway) * dt
                p.y += f.vel.dy * dt
                if p.x < -40 { p.x += size.width + 80 } else if p.x > size.width + 40 { p.x -= size.width + 80 }
            }

            var gone = false
            if p.y < prevY {
                // The Dock is always in front of every window, so check it first
                if let d = dockPile, let c = d.col(at: p.x),
                   !(f.isClump && f.ignoreID == SnowScene.dockID && t < f.ignoreUntil) {
                    let s = d.surface(c)
                    if prevY >= s && p.y < s {
                        d.add(at: c, amount: (f.isClump ? 1.6 : f.size * 0.16) * Cfg.dockGain)
                        gone = true
                    }
                }
                // Then check window tops, front to back
                if !gone && !f.inFront { for item in order {
                    guard let pile = piles[item.id] else { continue }
                    if f.isClump && item.id == f.ignoreID && t < f.ignoreUntil { continue }
                    guard let c = pile.col(at: p.x), !pile.occ[c] else { continue }
                    let s = pile.surface(c)
                    if prevY >= s && p.y < s {
                        pile.add(at: c, amount: f.isClump ? 1.6 : f.size * 0.16)
                        gone = true
                        break
                    }
                } }
                // Finally the bottom of the screen
                if !gone, let g = ground, let c = g.col(at: p.x), p.y < g.surface(c) {
                    if !g.occ[c] { g.add(at: c, amount: f.isClump ? 1.6 : f.size * 0.12) }
                    gone = true
                }
            }
            if !gone {
                // Flakes that fall "behind" a window disappear
                if !f.inFront {
                    for item in order where item.rect.contains(p) { gone = true; break }
                }
                if p.y < -20 { gone = true }
                if f.isClump && (p.x < -80 || p.x > size.width + 80) { gone = true }
            }

            if gone {
                recycle(at: i)
            } else {
                f.node.position = p
                if !f.isClump { normal += 1 }
            }
            i -= 1
        }

        // Top up flakes (max 6 per frame so they don't appear in a row)
        let deficit = snowfallEnabled ? min(6, Cfg.targetFlakes - normal) : 0
        if deficit > 0 { for _ in 0..<deficit { spawnFlake() } }
    }
}

// MARK: - Transparent full-screen window + menu bar icon

/// Lets the very first click reach the scene even though this app is never the active app
final class OverlaySKView: SKView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class OverlayWindow: NSPanel {
    // Stop macOS from pushing the window below the menu bar
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class HolidayMusic: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private(set) var tracks: [URL] = []
    let musicFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/WinterIsComing", isDirectory: true)
    private let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "mp4"]
    private(set) var index = 0
    private(set) var enabled = false
    private(set) var volume: Float = 0.30
    var changed: (() -> Void)?
    var playing: Bool { player?.isPlaying ?? false }
    var title: String { tracks.indices.contains(index) ? tracks[index].deletingPathExtension().lastPathComponent : "No music" }

    override init() {
        super.init()
        if let v = UserDefaults.standard.object(forKey: "musicVolume") as? NSNumber {
            volume = min(1, max(0, v.floatValue))
        }
        try? FileManager.default.createDirectory(at: musicFolder, withIntermediateDirectories: true)
        reloadTracks()
    }
    func reloadTracks() {
        let old = tracks.indices.contains(index) ? tracks[index] : nil
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: musicFolder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        let custom = files.filter { url in
            guard audioExtensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: keys) else { return false }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let updated = custom
        guard updated != tracks else { return }
        tracks = updated
        if let old, let current = tracks.firstIndex(of: old) {
            index = current
        } else {
            let wasEnabled = enabled
            player?.stop()
            player = nil
            index = 0
            if wasEnabled { play(); return }
        }
        changed?()
    }
    func selectURL(_ url: URL) {
        reloadTracks()
        if let i = tracks.firstIndex(where: { $0.standardizedFileURL.resolvingSymlinksInPath() == url.standardizedFileURL.resolvingSymlinksInPath() }) { select(i) }
    }
    func toggle() {
        if enabled { stop() }
        else { reloadTracks(); enabled = true; play() }
    }
    func play() {
        guard tracks.indices.contains(index) else { enabled = false; changed?(); return }
        do {
            if player == nil {
                player = try AVAudioPlayer(contentsOf: tracks[index])
                player?.delegate = self
            }
            player?.volume = volume
            enabled = player?.play() ?? false
        } catch { enabled = false; player = nil }
        changed?()
    }
    func stop() {
        enabled = false
        player?.pause()
        changed?()
    }
    func select(_ i: Int) {
        guard tracks.indices.contains(i) else { return }
        player?.stop()
        player = nil
        index = i
        enabled = true
        play()
    }
    func next(_ delta: Int) {
        reloadTracks()
        guard !tracks.isEmpty else { return }
        select((index + delta + tracks.count) % tracks.count)
    }
    func setVolume(_ value: Float) {
        volume = min(1, max(0, value))
        player?.volume = volume
        UserDefaults.standard.set(volume, forKey: "musicVolume")
    }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.enabled, self.player === player else { return }
            if flag { self.next(1) } else { self.stop() }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    struct DisplayOverlay {
        let window: OverlayWindow
        let view: OverlaySKView
        let scene: SnowScene
    }
    var overlays: [CGDirectDisplayID: DisplayOverlay] = [:]
    var displaysSleeping = false
    var lightsEnabled = UserDefaults.standard.bool(forKey: "fairyLights")
    let music = HolidayMusic()
    var musicToggle: NSMenuItem!
    var musicTrack: NSMenuItem!
    var musicItems: [NSMenuItem] = []
    var musicMenu: NSMenu?
    var displayedTracks: [URL] = []
    var resumeMusicAfterSleep = false
    var statusItem: NSStatusItem!
    var pauseItem: NSMenuItem!
    var depositsItem: NSMenuItem!
    var lightsItem: NSMenuItem!
    var amountItems: [NSMenuItem] = []
    var snowfallEnabled = UserDefaults.standard.object(forKey: "snowfallEnabled") as? Bool ?? true
    var depositsVisible = UserDefaults.standard.object(forKey: "depositsVisible") as? Bool ?? true
    var sessionActive = true        // false while the screen is locked or another user is logged in

    func makeOverlay(for screen: NSScreen) -> DisplayOverlay {
        let window = OverlayWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let view = OverlaySKView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.autoresizingMask = [.width, .height]
        view.allowsTransparency = true
        view.preferredFramesPerSecond = 30
        view.ignoresSiblingOrder = true
        let scene = SnowScene(size: screen.frame.size)
        scene.screenFrame = screen.frame
        scene.sceneAtGlobalPoint = { [weak self] point in
            self?.overlays.values.first(where: { $0.scene.screenFrame.contains(point) })?.scene
        }
        scene.lightsOn = lightsEnabled
        scene.snowfallEnabled = snowfallEnabled
        scene.depositsVisible = depositsVisible
        scene.scaleMode = .resizeFill
        view.presentScene(scene)
        window.contentView = view
        window.setFrame(screen.frame, display: true)
        let overlay = DisplayOverlay(window: window, view: view, scene: scene)
        applyRendering(to: overlay)
        return overlay
    }

    func applyRendering(to overlay: DisplayOverlay) {
        let active = sessionActive && !displaysSleeping
        overlay.scene.lastT = 0
        overlay.scene.isPaused = !active
        overlay.view.isPaused = !active
        if active { overlay.window.orderFrontRegardless() }
        else {
            overlay.window.ignoresMouseEvents = true
            overlay.window.orderOut(nil)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        screensChanged()
        setupMenu()
        // Show the how-to-play tips once, the very first time the app opens
        if !UserDefaults.standard.bool(forKey: "seenGuide") {
            UserDefaults.standard.set(true, forKey: "seenGuide")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.showGuide() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // Stop rendering while the display sleeps or the screen is locked; otherwise SpriteKit
        // logs "no drawables available" because nothing is being shown.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification] {
            ws.addObserver(self, selector: #selector(suspendRendering), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification] {
            ws.addObserver(self, selector: #selector(wakeUp), name: name, object: nil)
        }
        ws.addObserver(self, selector: #selector(sessionResigned), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        ws.addObserver(self, selector: #selector(sessionBecameActive), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        // Safety net: every 2 seconds, if the snow should be falling but rendering is still stopped
        // (a missed wake-up notification, a display that came back differently...), start it again.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkRendering() }
    }

    @objc func suspendRendering() {
        displaysSleeping = true
        if music.enabled { resumeMusicAfterSleep = true; music.stop() }
        for overlay in overlays.values { applyRendering(to: overlay) }
    }

    @objc func sessionResigned() {
        sessionActive = false
        if music.enabled { resumeMusicAfterSleep = true; music.stop() }
        for overlay in overlays.values { applyRendering(to: overlay) }
    }

    @objc func sessionBecameActive() {
        sessionActive = true
        if !displaysSleeping && resumeMusicAfterSleep { resumeMusicAfterSleep = false; music.play() }
        resumeRendering()
    }

    @objc func wakeUp() {
        displaysSleeping = false
        if sessionActive && resumeMusicAfterSleep { resumeMusicAfterSleep = false; music.play() }
        resumeRendering()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.resumeRendering() }
    }

    func resumeRendering() {
        guard sessionActive, !displaysSleeping, CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return }
        screensChanged()
        for overlay in overlays.values { applyRendering(to: overlay) }
    }

    func checkRendering() {
        guard overlays.values.contains(where: { $0.view.isPaused || $0.scene.isPaused }) else { return }
        resumeRendering()
    }

    func setupMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "❄︎"
        let menu = NSMenu()

        pauseItem = NSMenuItem(title: "Falling Snow", action: #selector(togglePause), keyEquivalent: "p")
        pauseItem.target = self
        pauseItem.state = snowfallEnabled ? .on : .off
        menu.addItem(pauseItem)

        depositsItem = NSMenuItem(title: "Accumulated Snow & Snowballs", action: #selector(toggleDeposits), keyEquivalent: "b")
        depositsItem.target = self
        depositsItem.state = depositsVisible ? .on : .off
        menu.addItem(depositsItem)

        let amount = NSMenuItem(title: "Snow Amount", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (title, n) in [("Light", 120), ("Medium", 260), ("Heavy", 500)] {
            let it = NSMenuItem(title: title, action: #selector(setAmount(_:)), keyEquivalent: "")
            it.target = self
            it.tag = n
            it.state = (n == Cfg.targetFlakes) ? .on : .off
            sub.addItem(it)
            amountItems.append(it)
        }
        amount.submenu = sub
        menu.addItem(amount)

        lightsItem = NSMenuItem(title: "Fairy Lights ✨", action: #selector(toggleLights), keyEquivalent: "l")
        lightsItem.target = self
        lightsItem.state = lightsEnabled ? .on : .off
        menu.addItem(lightsItem)

        setupMusicMenu(menu)

        let clear = NSMenuItem(title: "Clear Accumulated Snow", action: #selector(clearSnow), keyEquivalent: "c")
        clear.target = self
        menu.addItem(clear)

        let guide = NSMenuItem(title: "How to Play ❔", action: #selector(showGuide), keyEquivalent: "")
        guide.target = self
        menu.addItem(guide)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    func setupMusicMenu(_ parent: NSMenu) {
        let item = NSMenuItem(title: "Holiday Music ♫", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        musicTrack = NSMenuItem(title: music.title, action: nil, keyEquivalent: "")
        musicTrack.isEnabled = false
        menu.addItem(musicTrack)
        musicToggle = NSMenuItem(title: "Play Music", action: #selector(toggleMusic), keyEquivalent: "")
        musicToggle.target = self
        menu.addItem(musicToggle)
        for (title, action) in [("Previous Track", #selector(previousMusic)), ("Next Track", #selector(nextMusic))] {
            let m = NSMenuItem(title: title, action: action, keyEquivalent: "")
            m.target = self
            menu.addItem(m)
        }
        menu.addItem(.separator())
        let volumeItem = NSMenuItem(title: "Volume", action: nil, keyEquivalent: "")
        let panel = NSView(frame: CGRect(x: 0, y: 0, width: 220, height: 42))
        let label = NSTextField(labelWithString: "Volume")
        label.frame = CGRect(x: 12, y: 23, width: 196, height: 15)
        label.font = .systemFont(ofSize: 11)
        panel.addSubview(label)
        let slider = NSSlider(value: Double(music.volume), minValue: 0, maxValue: 1, target: self, action: #selector(changeMusicVolume(_:)))
        slider.frame = CGRect(x: 12, y: 2, width: 196, height: 22)
        slider.isContinuous = true
        panel.addSubview(slider)
        volumeItem.view = panel
        menu.addItem(volumeItem)
        menu.addItem(.separator())
        let folder = NSMenuItem(title: "Open Music Folder…", action: #selector(openMusicFolder), keyEquivalent: "")
        folder.target = self
        menu.addItem(folder)
        let reload = NSMenuItem(title: "Refresh Playlist", action: #selector(reloadMusic), keyEquivalent: "")
        reload.target = self
        menu.addItem(reload)
        menu.addItem(.separator())
        musicMenu = menu
        menu.delegate = self
        item.submenu = menu
        parent.addItem(item)
        music.changed = { [weak self] in self?.refreshMusicMenu() }
        refreshMusicMenu()
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.music.reloadTracks() }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === musicMenu else { return }
        music.reloadTracks()
        refreshMusicMenu()
    }
    func refreshMusicMenu() {
        musicToggle.title = music.enabled ? "Pause Music" : "Play Music"
        musicTrack.title = (music.playing ? "♫ " : "") + music.title
        if let menu = musicMenu, displayedTracks != music.tracks {
            for m in musicItems { menu.removeItem(m) }
            musicItems.removeAll()
            displayedTracks = music.tracks
            for (i, url) in displayedTracks.enumerated() {
                let m = NSMenuItem(title: url.deletingPathExtension().lastPathComponent, action: #selector(selectMusic(_:)), keyEquivalent: "")
                m.target = self
                m.tag = i
                m.representedObject = url
                menu.addItem(m)
                musicItems.append(m)
            }
        }
        for m in musicItems { m.state = m.tag == music.index ? .on : .off }
    }
    @objc func openMusicFolder() {
        try? FileManager.default.createDirectory(at: music.musicFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(music.musicFolder)
    }
    @objc func reloadMusic() { music.reloadTracks(); refreshMusicMenu() }
    @objc func toggleMusic() { resumeMusicAfterSleep = false; music.toggle() }
    @objc func previousMusic() { music.next(-1) }
    @objc func nextMusic() { music.next(1) }
    @objc func selectMusic(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { music.selectURL(url) }
    }
    @objc func changeMusicVolume(_ sender: NSSlider) { music.setVolume(Float(sender.doubleValue)) }

    @objc func togglePause() {
        snowfallEnabled.toggle()
        UserDefaults.standard.set(snowfallEnabled, forKey: "snowfallEnabled")
        for overlay in overlays.values { overlay.scene.setSnowfall(snowfallEnabled) }
        pauseItem.state = snowfallEnabled ? .on : .off
    }

    @objc func toggleDeposits() {
        depositsVisible.toggle()
        UserDefaults.standard.set(depositsVisible, forKey: "depositsVisible")
        for overlay in overlays.values { overlay.scene.setDepositsVisible(depositsVisible) }
        depositsItem.state = depositsVisible ? .on : .off
    }

    @objc func setAmount(_ sender: NSMenuItem) {
        Cfg.targetFlakes = sender.tag
        for it in amountItems { it.state = (it === sender) ? .on : .off }
    }

    @objc func clearSnow() { for overlay in overlays.values { overlay.scene.clearAll() } }

    /// A small how-to-play note: the app has no window or Dock icon, so this is where people learn the tricks
    @objc func showGuide() {
        let alert = NSAlert()
        alert.messageText = "Welcome to WinterIsComing ❄️"
        alert.informativeText = """
        It's snowing on your desktop! Here's what you can do:

        ⚪  Roll a snowball: slide your mouse sideways over snow
        🎳  Push it: roll one snowball into another
        🖐️  Carry it: hold the left mouse button on a snowball and drag
        ⛄  Build a snowman: stack three snowballs
        🪟  Make snow fly: drag a window
        ✨  Hang fairy lights: ❄︎ menu → Fairy Lights

        Find everything under the ❄︎ in your menu bar. Dock snow is disabled in this local privacy-preserving build.
        """
        alert.addButton(withTitle: "Let it snow!")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc func toggleLights() {
        lightsEnabled.toggle()
        UserDefaults.standard.set(lightsEnabled, forKey: "fairyLights")
        for overlay in overlays.values { overlay.scene.setLights(lightsEnabled) }
        lightsItem.state = lightsEnabled ? .on : .off
    }

    @objc func screensChanged() {
        let screens = NSScreen.screens.compactMap { screen -> (CGDirectDisplayID, NSScreen)? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return (number.uint32Value, screen)
        }
        let ids = Set(screens.map { $0.0 })
        for id in Array(overlays.keys) where !ids.contains(id) {
            if let overlay = overlays.removeValue(forKey: id) {
                overlay.view.isPaused = true
                overlay.view.presentScene(nil)
                overlay.window.close()
            }
        }
        for (id, screen) in screens {
            if let overlay = overlays[id], overlay.scene.screenFrame == screen.frame {
                continue
            }
            if let old = overlays.removeValue(forKey: id) {
                old.view.isPaused = true
                old.view.presentScene(nil)
                old.window.close()
            }
            overlays[id] = makeOverlay(for: screen)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // no Dock icon
app.run()
