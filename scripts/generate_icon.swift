#!/usr/bin/env swift
import Foundation
import AppKit
import CoreGraphics

let fileManager = FileManager.default
let outputDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Assets/AppIcon.iconset")

try? fileManager.removeItem(at: outputDir)
try fileManager.createDirectory(at: outputDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> NSImage {
    let s = CGFloat(size)
    let image = NSImage(size: NSSize(width: s, height: s))
    image.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return image
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS Sequoia standard icon padding (~9.7% inset on each side)
    let inset = s * 0.097
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.04, color: NSColor(calibratedWhite: 0, alpha: 0.35).cgColor)
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.addPath(cardPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.09, green: 0.12, blue: 0.16, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle card
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    // Rich dark slate-navy vertical gradient background
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.14, green: 0.19, blue: 0.26, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.07, green: 0.10, blue: 0.15, alpha: 1.0).cgColor
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGradient,
            start: CGPoint(x: s / 2, y: cardRect.maxY),
            end: CGPoint(x: s / 2, y: cardRect.minY),
            options: []
        )
    }

    // Subtle top highlight bezel
    let topGlow = [
        NSColor(calibratedRed: 0.30, green: 0.78, blue: 0.65, alpha: 0.16).cgColor,
        NSColor(calibratedRed: 0.30, green: 0.78, blue: 0.65, alpha: 0.0).cgColor
    ] as CFArray
    if let glowGrad = CGGradient(colorsSpace: colorSpace, colors: topGlow, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glowGrad,
            startCenter: CGPoint(x: cardRect.midX, y: cardRect.maxY * 0.92),
            startRadius: 0,
            endCenter: CGPoint(x: cardRect.midX, y: cardRect.maxY * 0.92),
            endRadius: cardRect.width * 0.7,
            options: []
        )
    }

    // Top mini titlebar bar (evoking classic Termite toolbar)
    let barHeight = cardRect.height * 0.16
    let barRect = CGRect(x: cardRect.minX, y: cardRect.maxY - barHeight, width: cardRect.width, height: barHeight)
    ctx.setFillColor(NSColor(calibratedRed: 0.18, green: 0.24, blue: 0.32, alpha: 0.85).cgColor)
    ctx.fill(barRect)

    // Divider line under titlebar
    ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.12).cgColor)
    ctx.fill(CGRect(x: cardRect.minX, y: barRect.minY, width: cardRect.width, height: max(1, s * 0.004)))

    // Status LEDs (TX Blue, RX Green, PWR Amber) on top-left of titlebar
    let ledY = barRect.midY
    let ledRadius = s * 0.022
    let ledStartX = cardRect.minX + cardRect.width * 0.14
    let ledSpacing = s * 0.068
    let ledColors: [NSColor] = [
        NSColor(calibratedRed: 0.20, green: 0.85, blue: 0.55, alpha: 1.0), // RX green
        NSColor(calibratedRed: 0.30, green: 0.65, blue: 1.00, alpha: 1.0), // TX blue
        NSColor(calibratedRed: 0.98, green: 0.74, blue: 0.22, alpha: 1.0)  // Alert amber
    ]
    for (idx, color) in ledColors.enumerated() {
        let cx = ledStartX + CGFloat(idx) * ledSpacing
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: s * 0.02, color: color.withAlphaComponent(0.7).cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - ledRadius, y: ledY - ledRadius, width: ledRadius * 2, height: ledRadius * 2))
        ctx.restoreGState()
    }

    // Terminal TX/RX stylized lines + chevron
    let leftPad = cardRect.minX + cardRect.width * 0.13
    let lineStartY = barRect.minY - cardRect.height * 0.13

    // Chevron ">" in bright Termite blue (TX)
    ctx.saveGState()
    ctx.setStrokeColor(NSColor(calibratedRed: 0.35, green: 0.72, blue: 1.0, alpha: 1.0).cgColor)
    ctx.setLineWidth(s * 0.042)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    let chevH = cardRect.height * 0.15
    let chevW = cardRect.width * 0.10
    ctx.move(to: CGPoint(x: leftPad, y: lineStartY))
    ctx.addLine(to: CGPoint(x: leftPad + chevW, y: lineStartY - chevH / 2))
    ctx.addLine(to: CGPoint(x: leftPad, y: lineStartY - chevH))
    ctx.strokePath()
    ctx.restoreGState()

    // TX command bar (blue rounded pill)
    let txBarRect = CGRect(
        x: leftPad + chevW + s * 0.045,
        y: lineStartY - chevH / 2 - s * 0.024,
        width: cardRect.width * 0.44,
        height: s * 0.048
    )
    let txPath = CGPath(roundedRect: txBarRect, cornerWidth: s * 0.024, cornerHeight: s * 0.024, transform: nil)
    ctx.addPath(txPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.35, green: 0.72, blue: 1.0, alpha: 0.92).cgColor)
    ctx.fillPath()

    // RX data log lines (emerald green + highlighted amber badge)
    let rxY1 = lineStartY - chevH - cardRect.height * 0.085
    let rxBar1 = CGRect(x: leftPad, y: rxY1 - s * 0.022, width: cardRect.width * 0.56, height: s * 0.044)
    ctx.addPath(CGPath(roundedRect: rxBar1, cornerWidth: s * 0.022, cornerHeight: s * 0.022, transform: nil))
    ctx.setFillColor(NSColor(calibratedRed: 0.22, green: 0.88, blue: 0.58, alpha: 0.92).cgColor)
    ctx.fillPath()

    // Small amber highlight chip on RX line 1
    let chip1 = CGRect(x: rxBar1.maxX + s * 0.03, y: rxY1 - s * 0.022, width: cardRect.width * 0.14, height: s * 0.044)
    ctx.addPath(CGPath(roundedRect: chip1, cornerWidth: s * 0.022, cornerHeight: s * 0.022, transform: nil))
    ctx.setFillColor(NSColor(calibratedRed: 0.98, green: 0.74, blue: 0.22, alpha: 0.95).cgColor)
    ctx.fillPath()

    // RX data log line 2 (softer emerald)
    let rxY2 = rxY1 - cardRect.height * 0.105
    let rxBar2 = CGRect(x: leftPad, y: rxY2 - s * 0.020, width: cardRect.width * 0.36, height: s * 0.040)
    ctx.addPath(CGPath(roundedRect: rxBar2, cornerWidth: s * 0.020, cornerHeight: s * 0.020, transform: nil))
    ctx.setFillColor(NSColor(calibratedRed: 0.22, green: 0.88, blue: 0.58, alpha: 0.65).cgColor)
    ctx.fillPath()

    // Stylized RS232 / UART 9-pin connector motif at bottom-right
    let connW = cardRect.width * 0.44
    let connH = cardRect.height * 0.19
    let connX = cardRect.maxX - connW - cardRect.width * 0.11
    let connY = cardRect.minY + cardRect.height * 0.10
    let connRect = CGRect(x: connX, y: connY, width: connW, height: connH)

    ctx.saveGState()
    let connPath = CGPath(roundedRect: connRect, cornerWidth: connH * 0.32, cornerHeight: connH * 0.32, transform: nil)
    ctx.addPath(connPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.16, green: 0.23, blue: 0.31, alpha: 0.95).cgColor)
    ctx.fillPath()
    ctx.addPath(connPath)
    ctx.setStrokeColor(NSColor(calibratedRed: 0.48, green: 0.65, blue: 0.82, alpha: 0.55).cgColor)
    ctx.setLineWidth(max(1.5, s * 0.010))
    ctx.strokePath()

    // 5 top pins, 4 bottom pins (classic DB9 RS232 layout!)
    let pinR = s * 0.0155
    let topRowY = connRect.minY + connRect.height * 0.67
    let botRowY = connRect.minY + connRect.height * 0.33
    let pinSpan = connRect.width * 0.72
    let pinLeft = connRect.midX - pinSpan / 2

    ctx.setFillColor(NSColor(calibratedRed: 0.96, green: 0.78, blue: 0.34, alpha: 1.0).cgColor)
    for i in 0..<5 {
        let px = pinLeft + (CGFloat(i) / 4.0) * pinSpan
        ctx.fillEllipse(in: CGRect(x: px - pinR, y: topRowY - pinR, width: pinR * 2, height: pinR * 2))
    }
    let botSpan = pinSpan * 0.75
    let botLeft = connRect.midX - botSpan / 2
    for i in 0..<4 {
        let px = botLeft + (CGFloat(i) / 3.0) * botSpan
        ctx.fillEllipse(in: CGRect(x: px - pinR, y: botRowY - pinR, width: pinR * 2, height: pinR * 2))
    }
    ctx.restoreGState()

    // Crisp inner glass border
    ctx.addPath(cardPath)
    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.16).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.strokePath()

    ctx.restoreGState()
    image.unlockFocus()
    return image
}

func savePNG(_ image: NSImage, to url: URL, pixelSize: Int) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "IconGen", code: 1)
    }
    rep.size = NSSize(width: pixelSize, height: pixelSize)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 2)
    }
    try data.write(to: url)
}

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

let master = renderIcon(size: 1024)
for (name, px) in sizes {
    let img = px >= 256 ? renderIcon(size: px) : master
    try savePNG(img, to: outputDir.appendingPathComponent(name), pixelSize: px)
}
print("Generated iconset at \(outputDir.path)")
