#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// MARK: - Helpers

func rgba(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> NSColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func cgRGBA(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
    rgba(hex, alpha).cgColor
}

/// True Apple-style continuous superellipse squircle path (n ≈ 5.4 matches macOS Dock icons) inside `rect`.
func squirclePath(in rect: CGRect, exponent n: CGFloat = 5.4) -> CGPath {
    let cx = rect.midX
    let cy = rect.midY
    let rx = rect.width / 2.0
    let ry = rect.height / 2.0
    let steps = 256
    let path = CGMutablePath()
    for i in 0...steps {
        let theta = (CGFloat(i) / CGFloat(steps)) * (.pi * 2.0)
        let cosT = cos(theta)
        let sinT = sin(theta)
        let x = cx + rx * (cosT >= 0 ? 1 : -1) * pow(abs(cosT), 2.0 / n)
        let y = cy + ry * (sinT >= 0 ? 1 : -1) * pow(abs(sinT), 2.0 / n)
        if i == 0 {
            path.move(to: CGPoint(x: x, y: y))
        } else {
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
    path.closeSubpath()
    return path
}

func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawLinearGradient(
    in ctx: CGContext,
    colors: [CGColor],
    locations: [CGFloat]? = nil,
    start: CGPoint,
    end: CGPoint
) {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations) else { return }
    ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func drawRadialGradient(
    in ctx: CGContext,
    colors: [CGColor],
    locations: [CGFloat]? = nil,
    center: CGPoint,
    radius: CGFloat
) {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations) else { return }
    ctx.drawRadialGradient(
        gradient,
        startCenter: center,
        startRadius: 0,
        endCenter: center,
        endRadius: radius,
        options: [.drawsAfterEndLocation]
    )
}

func polar(_ center: CGPoint, radius: CGFloat, angle: CGFloat) -> CGPoint {
    CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
}

// MARK: - Shared Suite Matte Base

/// Draws the standard macOS 824x824 squircle inside a 1024x1024 canvas with cohesive matte suite finish.
func drawSuiteBase(
    in ctx: CGContext,
    glowHex: UInt32,
    topTintHex: UInt32 = 0x2C353B,
    bottomTintHex: UInt32 = 0x1A2024
) -> CGRect {
    let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let basePath = squirclePath(in: iconRect)

    // 1. Soft macOS Dock drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -24), blur: 36, color: cgRGBA(0x000000, 0.42))
    ctx.addPath(basePath)
    ctx.setFillColor(cgRGBA(bottomTintHex, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clipped interior layers
    ctx.saveGState()
    ctx.addPath(basePath)
    ctx.clip()

    // Satin vertical base gradient (CoreGraphics origin is bottom-left: y=924 is top, y=100 is bottom)
    drawLinearGradient(
        in: ctx,
        colors: [cgRGBA(topTintHex), cgRGBA(0x232B30), cgRGBA(bottomTintHex)],
        locations: [0.0, 0.52, 1.0],
        start: CGPoint(x: 512, y: 924),
        end: CGPoint(x: 512, y: 100)
    )

    // Soft top studio spotlight
    drawRadialGradient(
        in: ctx,
        colors: [cgRGBA(0xFFFFFF, 0.085), cgRGBA(0xFFFFFF, 0.0)],
        locations: [0.0, 1.0],
        center: CGPoint(x: 512, y: 860),
        radius: 560
    )

    // Subtle colored ambient aura behind the hero glyph
    drawRadialGradient(
        in: ctx,
        colors: [cgRGBA(glowHex, 0.22), cgRGBA(glowHex, 0.05), cgRGBA(glowHex, 0.0)],
        locations: [0.0, 0.55, 1.0],
        center: CGPoint(x: 512, y: 470),
        radius: 440
    )

    // Subtle precision dot grid etched into matte slate
    ctx.setFillColor(cgRGBA(0xEDE1CB, 0.042))
    let step: CGFloat = 44
    var gx: CGFloat = 148
    while gx <= 880 {
        var gy: CGFloat = 148
        while gy <= 880 {
            ctx.fillEllipse(in: CGRect(x: gx - 1.6, y: gy - 1.6, width: 3.2, height: 3.2))
            gy += step
        }
        gx += step
    }

    // Inner specular bevel rim
    ctx.saveGState()
    ctx.addPath(basePath)
    ctx.setLineWidth(5)
    ctx.setStrokeColor(cgRGBA(0xFFFFFF, 0.11))
    ctx.strokePath()
    ctx.restoreGState()

    // Subtle dark bottom inner rim
    ctx.saveGState()
    ctx.clip(to: CGRect(x: 100, y: 100, width: 824, height: 220))
    ctx.addPath(basePath)
    ctx.setLineWidth(6)
    ctx.setStrokeColor(cgRGBA(0x000000, 0.32))
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState()

    // Crisp outer hairline for definition on dark wallpapers
    ctx.saveGState()
    ctx.addPath(basePath)
    ctx.setLineWidth(2.0)
    ctx.setStrokeColor(cgRGBA(0xFFFFFF, 0.09))
    ctx.strokePath()
    ctx.restoreGState()

    return iconRect
}

// MARK: - Dots Sync Icon (Precision Sync Dial + Luminous Semaphore Jewel)

/// Builds a sculpted clockwise ribbon arrow arc with gently rounded tactile arrowhead corners.
func buildClockwiseRibbonArrow(
    center: CGPoint,
    innerR: CGFloat,
    outerR: CGFloat,
    startAngle: CGFloat,
    neckAngle: CGFloat,
    tipAngle: CGFloat,
    wingSpread: CGFloat
) -> CGPath {
    let midR = (innerR + outerR) * 0.5
    let halfThick = (outerR - innerR) * 0.5
    let path = CGMutablePath()

    // Rounded tail cap at startAngle
    let tailCenter = polar(center, radius: midR, angle: startAngle)
    path.addArc(
        center: tailCenter,
        radius: halfThick,
        startAngle: startAngle + .pi,
        endAngle: startAngle,
        clockwise: true
    )

    // Outer arc sweeps clockwise from startAngle down to just before neckAngle
    path.addArc(
        center: center,
        radius: outerR,
        startAngle: startAngle,
        endAngle: neckAngle + 0.055,
        clockwise: true
    )

    // Gently rounded tactile arrowhead (clean 90° radial barbs -> rounded tip)
    let outerNeck = polar(center, radius: outerR, angle: neckAngle)
    let outerBarb = polar(center, radius: outerR + wingSpread, angle: neckAngle)
    let tipPoint = polar(center, radius: midR + 2, angle: tipAngle)
    let innerBarb = polar(center, radius: innerR - wingSpread, angle: neckAngle)
    let innerNeck = polar(center, radius: innerR, angle: neckAngle)
    let innerResume = polar(center, radius: innerR, angle: neckAngle + 0.065)

    path.addArc(tangent1End: outerNeck, tangent2End: outerBarb, radius: 6)
    path.addArc(tangent1End: outerBarb, tangent2End: tipPoint, radius: 10)
    path.addArc(tangent1End: tipPoint, tangent2End: innerBarb, radius: 12)
    path.addArc(tangent1End: innerBarb, tangent2End: innerNeck, radius: 10)
    path.addArc(tangent1End: innerNeck, tangent2End: innerResume, radius: 6)

    // Inner arc sweeps counter-clockwise back to startAngle
    path.addArc(
        center: center,
        radius: innerR,
        startAngle: neckAngle + 0.065,
        endAngle: startAngle,
        clockwise: false
    )

    path.closeSubpath()
    return path
}

func drawDotsSyncIcon(in ctx: CGContext) {
    let iconRect = drawSuiteBase(in: ctx, glowHex: 0xD8B572, topTintHex: 0x2C3336, bottomTintHex: 0x191F22)
    ctx.saveGState()
    ctx.addPath(squirclePath(in: iconRect))
    ctx.clip()

    let center = CGPoint(x: 512, y: 512)

    // 1. Machined matte outer dial bezel (tactile architectural housing)
    let dialRadius: CGFloat = 296
    let dialRect = CGRect(x: center.x - dialRadius, y: center.y - dialRadius, width: dialRadius * 2, height: dialRadius * 2)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -22), blur: 34, color: cgRGBA(0x000000, 0.52))
    ctx.setFillColor(cgRGBA(0x283136))
    ctx.fillEllipse(in: dialRect)
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: dialRect)
    ctx.clip()
    drawLinearGradient(
        in: ctx,
        colors: [cgRGBA(0x3C474D), cgRGBA(0x273035), cgRGBA(0x1B2226)],
        locations: [0.0, 0.52, 1.0],
        start: CGPoint(x: 512, y: dialRect.maxY),
        end: CGPoint(x: 512, y: dialRect.minY)
    )
    // Subtle warm-pewter specular rim on outer housing
    ctx.setStrokeColor(cgRGBA(0xF6ECDA, 0.18))
    ctx.setLineWidth(4)
    ctx.strokeEllipse(in: dialRect.insetBy(dx: 2, dy: 2))
    ctx.restoreGState()

    // 2. Deeply recessed circular track well inside housing
    let trackRadius: CGFloat = 266
    let trackRect = CGRect(x: center.x - trackRadius, y: center.y - trackRadius, width: trackRadius * 2, height: trackRadius * 2)
    ctx.saveGState()
    ctx.addEllipse(in: trackRect)
    ctx.clip()
    drawLinearGradient(
        in: ctx,
        colors: [cgRGBA(0x141A1E), cgRGBA(0x1B2328), cgRGBA(0x222C31)],
        locations: [0.0, 0.55, 1.0],
        start: CGPoint(x: 512, y: trackRect.maxY),
        end: CGPoint(x: 512, y: trackRect.minY)
    )

    // Subtle concentric machined groove lines inside the track
    ctx.setStrokeColor(cgRGBA(0xEDE1CB, 0.06))
    ctx.setLineWidth(2)
    ctx.strokeEllipse(in: CGRect(x: center.x - 216, y: center.y - 216, width: 432, height: 432))
    ctx.strokeEllipse(in: CGRect(x: center.x - 160, y: center.y - 160, width: 320, height: 320))

    // 4 cardinal precision ticks (representing synced repos)
    ctx.setStrokeColor(cgRGBA(0xEDE1CB, 0.24))
    ctx.setLineWidth(5)
    ctx.setLineCap(.round)
    for deg in [0.0, 90.0, 180.0, 270.0] {
        let a = CGFloat(deg) * .pi / 180.0
        ctx.move(to: polar(center, radius: 244, angle: a))
        ctx.addLine(to: polar(center, radius: 257, angle: a))
        ctx.strokePath()
    }
    ctx.restoreGState()

    // Crisp rim around track well
    ctx.saveGState()
    ctx.setStrokeColor(cgRGBA(0xFFFFFF, 0.11))
    ctx.setLineWidth(2.5)
    ctx.strokeEllipse(in: trackRect)
    ctx.restoreGState()

    // 3. Two bold sculpted interlocking clockwise sync ribbon arcs
    // Top-left arc: Warm Atlas Brass / Ochre-Gold (#F1D69B -> #D7B166 -> #AE843D)
    let innerR: CGFloat = 156
    let outerR: CGFloat = 228
    let topArc = buildClockwiseRibbonArrow(
        center: center,
        innerR: innerR,
        outerR: outerR,
        startAngle: 162.0 * .pi / 180.0,
        neckAngle: 44.0 * .pi / 180.0,
        tipAngle: 8.0 * .pi / 180.0,
        wingSpread: 28
    )

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 20, color: cgRGBA(0x000000, 0.48))
    ctx.addPath(topArc)
    ctx.setFillColor(cgRGBA(0xD8B36A))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(topArc)
    ctx.clip()
    drawLinearGradient(
        in: ctx,
        colors: [cgRGBA(0xF3DB9F), cgRGBA(0xDCB66C), cgRGBA(0xB38A42)],
        locations: [0.0, 0.52, 1.0],
        start: CGPoint(x: 420, y: 745),
        end: CGPoint(x: 640, y: 515)
    )
    // Specular rim along top brass ribbon
    ctx.addPath(topArc)
    ctx.setStrokeColor(cgRGBA(0xFFF6DF, 0.44))
    ctx.setLineWidth(4.5)
    ctx.strokePath()
    ctx.restoreGState()

    // Bottom-right arc: Crafted Warm Parchment (#F7EEDC -> #E6D8BE -> #C7B698)
    let bottomArc = buildClockwiseRibbonArrow(
        center: center,
        innerR: innerR,
        outerR: outerR,
        startAngle: -18.0 * .pi / 180.0,
        neckAngle: -136.0 * .pi / 180.0,
        tipAngle: -172.0 * .pi / 180.0,
        wingSpread: 28
    )

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 20, color: cgRGBA(0x000000, 0.48))
    ctx.addPath(bottomArc)
    ctx.setFillColor(cgRGBA(0xEFE3CD))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(bottomArc)
    ctx.clip()
    drawLinearGradient(
        in: ctx,
        colors: [cgRGBA(0xF8F0DF), cgRGBA(0xE8DBC3), cgRGBA(0xC9B99C)],
        locations: [0.0, 0.52, 1.0],
        start: CGPoint(x: 620, y: 500),
        end: CGPoint(x: 380, y: 275)
    )
    // Specular rim along parchment ribbon
    ctx.addPath(bottomArc)
    ctx.setStrokeColor(cgRGBA(0xFFFFFF, 0.50))
    ctx.setLineWidth(4.5)
    ctx.strokePath()
    ctx.restoreGState()

    // 4. Central recessed bezel & luminous Everforest emerald-sage semaphore jewel
    let bezelR: CGFloat = 114
    let bezelRect = CGRect(x: center.x - bezelR, y: center.y - bezelR, width: bezelR * 2, height: bezelR * 2)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 18, color: cgRGBA(0x000000, 0.52))
    ctx.setFillColor(cgRGBA(0x1B2328))
    ctx.fillEllipse(in: bezelRect)
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: bezelRect)
    ctx.clip()
    drawLinearGradient(
        in: ctx,
        colors: [cgRGBA(0x141A1E), cgRGBA(0x232D33)],
        start: CGPoint(x: 512, y: bezelRect.maxY),
        end: CGPoint(x: 512, y: bezelRect.minY)
    )
    // Soft emerald bloom pooling inside the bezel well
    drawRadialGradient(
        in: ctx,
        colors: [cgRGBA(0x88CC96, 0.48), cgRGBA(0x73B882, 0.14), cgRGBA(0x73B882, 0.0)],
        locations: [0.0, 0.62, 1.0],
        center: center,
        radius: bezelR
    )
    ctx.restoreGState()

    // Crisp outer collar bevel on central bezel
    ctx.saveGState()
    ctx.setStrokeColor(cgRGBA(0xEDE1CB, 0.18))
    ctx.setLineWidth(3)
    ctx.strokeEllipse(in: bezelRect)
    ctx.restoreGState()

    // Luminous semaphore orb jewel
    let orbR: CGFloat = 78
    let orbRect = CGRect(x: center.x - orbR, y: center.y - orbR, width: orbR * 2, height: orbR * 2)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 20, color: cgRGBA(0x52B070, 0.48))
    ctx.setFillColor(cgRGBA(0x83C092))
    ctx.fillEllipse(in: orbRect)
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: orbRect)
    ctx.clip()
    if let space = CGColorSpace(name: CGColorSpace.sRGB),
       let orbGrad = CGGradient(
           colorsSpace: space,
           colors: [
               cgRGBA(0xDAF3CF),
               cgRGBA(0x9BD39A),
               cgRGBA(0x6DAE7F),
               cgRGBA(0x3F7A59)
           ] as CFArray,
           locations: [0.0, 0.34, 0.72, 1.0]
       ) {
        ctx.drawRadialGradient(
            orbGrad,
            startCenter: CGPoint(x: center.x - 24, y: center.y + 28),
            startRadius: 4,
            endCenter: center,
            endRadius: orbR * 1.15,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Tactile glass specular highlight crescent at upper-left
    ctx.saveGState()
    ctx.translateBy(x: center.x - 24, y: center.y + 30)
    ctx.rotate(by: 0.55)
    ctx.setFillColor(cgRGBA(0xFFFFFF, 0.44))
    ctx.fillEllipse(in: CGRect(x: -24, y: -11, width: 48, height: 22))
    ctx.restoreGState()

    // Subtle lower rim bounce light inside jewel
    ctx.setStrokeColor(cgRGBA(0xD8F5CF, 0.32))
    ctx.setLineWidth(3.5)
    ctx.strokeEllipse(in: orbRect.insetBy(dx: 2, dy: 2))
    ctx.restoreGState()

    ctx.restoreGState() // end squircle clip
}

// MARK: - Rendering & .icns Packaging

func renderPNG(size: Int, draw: (CGContext) -> Void) throws -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "IconGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

    let scale = CGFloat(size) / 1024.0
    ctx.scaleBy(x: scale, y: scale)
    draw(ctx)

    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    return png
}

func buildICNS(name: String, outputDir: URL, draw: (CGContext) -> Void) throws -> URL {
    let fm = FileManager.default
    let tmpDir = fm.temporaryDirectory.appendingPathComponent("icns-\(name)-\(UUID().uuidString)")
    let iconsetDir = tmpDir.appendingPathComponent("\(name).iconset", isDirectory: true)
    try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmpDir) }

    let sizes: [(String, Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024)
    ]

    for (filename, px) in sizes {
        let png = try renderPNG(size: px, draw: draw)
        try png.write(to: iconsetDir.appendingPathComponent(filename))
    }

    try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
    let icnsURL = outputDir.appendingPathComponent("\(name).icns")

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    proc.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
    let errPipe = Pipe()
    proc.standardError = errPipe
    try proc.run()
    proc.waitUntilExit()
    if proc.terminationStatus != 0 {
        let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "unknown error"
        throw NSError(domain: "IconGen", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "iconutil failed: \(msg)"])
    }
    return icnsURL
}

// MARK: - Main

let scriptPath = CommandLine.arguments[0]
let appDir = URL(fileURLWithPath: scriptPath).resolvingSymlinksInPath().deletingLastPathComponent()
let outputDir = appDir.appendingPathComponent("Assets", isDirectory: true)

let icnsURL = try buildICNS(name: "DotsSync", outputDir: outputDir, draw: drawDotsSyncIcon)
print("Generated: \(icnsURL.path)")

if let previewPath = ProcessInfo.processInfo.environment["DOTS_SYNC_ICON_PREVIEW"], !previewPath.isEmpty {
    let png = try renderPNG(size: 1024, draw: drawDotsSyncIcon)
    try png.write(to: URL(fileURLWithPath: previewPath))
    print("Preview: \(previewPath)")
}
