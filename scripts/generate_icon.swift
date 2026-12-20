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

    // Standard macOS Sequoia icon squircle (~9.7% inset)
    let inset = s * 0.097
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Natural macOS icon drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.015),
        blur: s * 0.034,
        color: NSColor(calibratedWhite: 0, alpha: 0.26).cgColor
    )
    ctx.addPath(cardPath)
    ctx.setFillColor(NSColor(srgbRed: 0.05, green: 0.30, blue: 0.68, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Cobalt blue vertical gradient tile (classic Termite blue)
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(srgbRed: 0.125, green: 0.485, blue: 0.905, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.052, green: 0.305, blue: 0.695, alpha: 1.0).cgColor
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGradient,
            start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.midX, y: cardRect.minY),
            options: []
        )
    }

    // Crisp subtle top-to-bottom glass edge rim
    ctx.addPath(cardPath)
    ctx.setStrokeColor(NSColor(white: 1.0, alpha: 0.20).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.010))
    ctx.strokePath()

    // MARK: - Minimal Cobalt Monogram: Bold White "T" + Mint "_" Terminal Cursor
    let u = cardRect.width
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -u * 0.018),
        blur: u * 0.036,
        color: NSColor(calibratedWhite: 0, alpha: 0.24).cgColor
    )

    let tFont = NSFont.systemFont(ofSize: u * 0.64, weight: .heavy)
    let tAttr = NSAttributedString(string: "T", attributes: [
        .font: tFont,
        .foregroundColor: NSColor.white
    ])
    let tSize = tAttr.size()

    let cursorW = u * 0.225
    let cursorH = u * 0.095
    let gap = u * 0.015
    let totalW = tSize.width + gap + cursorW
    let startX = cardRect.midX - totalW / 2
    let tOriginY = cardRect.midY - tSize.height * 0.49

    tAttr.draw(at: NSPoint(x: startX, y: tOriginY))

    let cursorRect = CGRect(
        x: startX + tSize.width + gap,
        y: cardRect.minY + u * 0.235,
        width: cursorW,
        height: cursorH
    )
    ctx.setFillColor(NSColor(srgbRed: 0.56, green: 0.96, blue: 0.78, alpha: 1.0).cgColor)
    ctx.addPath(CGPath(roundedRect: cursorRect, cornerWidth: cursorH * 0.22, cornerHeight: cursorH * 0.22, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()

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
print("Generated cobalt T_ monogram iconset at \(outputDir.path)")
