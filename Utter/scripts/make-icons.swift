// Draws Utter's logo with Core Graphics and writes:
//   Utter/Resources/Assets.xcassets/AppIcon.appiconset   (macOS app icon, all sizes)
//   Utter/Resources/Assets.xcassets/MenuBarIcon.imageset (template image for the menu bar)
//   ../docs/logo.png                                      (1024 px, for docs)
//
// Run from the Utter folder:  swift scripts/make-icons.swift
//
// Design: a violet→coral gradient tile with a white voice waveform whose last bar is a
// text cursor — speech turning into typed text.

import AppKit
import CoreGraphics
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let assets = root.appending(path: "Utter/Resources/Assets.xcassets")
let appIconDir = assets.appending(path: "AppIcon.appiconset")
let menuIconDir = assets.appending(path: "MenuBarIcon.imageset")
let docsDir = root.appending(path: "../docs")

for dir in [appIconDir, menuIconDir, docsDir] {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
}

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

/// Bar heights (fraction of the waveform box) for the five voice bars; the cursor follows.
let barHeights: [CGFloat] = [0.30, 0.62, 1.0, 0.70, 0.40]

/// Draws the waveform + cursor glyph into `rect` with the current fill color.
func drawGlyph(in ctx: CGContext, rect: CGRect, color: CGColor, cursorColor: CGColor) {
    let slots = CGFloat(barHeights.count) + 1.6          // 5 bars + a wider gap and the cursor
    let unit = rect.width / slots
    let barWidth = unit * 0.62
    ctx.setFillColor(color)
    for (i, h) in barHeights.enumerated() {
        let height = rect.height * h
        let x = rect.minX + CGFloat(i) * unit + (unit - barWidth) / 2
        let y = rect.midY - height / 2
        let bar = CGRect(x: x, y: y, width: barWidth, height: height)
        ctx.addPath(CGPath(roundedRect: bar, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
        ctx.fillPath()
    }
    // Text cursor: a thin full-height bar with small serifs, after a slightly wider gap.
    let cursorWidth = barWidth * 0.55
    let cursorX = rect.minX + CGFloat(barHeights.count) * unit + unit * 0.75
    let cursorHeight = rect.height * 1.12
    let cursorRect = CGRect(x: cursorX, y: rect.midY - cursorHeight / 2, width: cursorWidth, height: cursorHeight)
    ctx.setFillColor(cursorColor)
    ctx.addPath(CGPath(roundedRect: cursorRect, cornerWidth: cursorWidth / 2, cornerHeight: cursorWidth / 2, transform: nil))
    ctx.fillPath()
    let serifWidth = cursorWidth * 3.2
    let serifHeight = cursorWidth * 0.9
    for y in [cursorRect.minY, cursorRect.maxY - serifHeight] {
        let serif = CGRect(x: cursorRect.midX - serifWidth / 2, y: y, width: serifWidth, height: serifHeight)
        ctx.addPath(CGPath(roundedRect: serif, cornerWidth: serifHeight / 2, cornerHeight: serifHeight / 2, transform: nil))
        ctx.fillPath()
    }
}

/// Full-bleed app icon artwork (macOS applies the rounded mask itself).
func renderAppIcon(size: Int) -> CGImage {
    let s = CGFloat(size)
    let ctx = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.interpolationQuality = .high

    // Background: diagonal violet → magenta → coral gradient.
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [rgb(0x4F46E5), rgb(0x9333EA), rgb(0xF97362)] as CFArray,
        locations: [0, 0.55, 1]
    )!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])

    // Soft highlight in the upper-left for depth.
    let glow = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [rgb(0xFFFFFF, 0.28), rgb(0xFFFFFF, 0)] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: s * 0.28, y: s * 0.82), startRadius: 0,
        endCenter: CGPoint(x: s * 0.28, y: s * 0.82), endRadius: s * 0.75,
        options: []
    )

    // Glyph with a subtle drop shadow.
    let glyphRect = CGRect(x: s * 0.19, y: s * 0.30, width: s * 0.62, height: s * 0.40)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: rgb(0x1E1B4B, 0.35))
    drawGlyph(in: ctx, rect: glyphRect, color: rgb(0xFFFFFF), cursorColor: rgb(0xFFF7ED))
    ctx.restoreGState()
    return ctx.makeImage()!
}

/// Black-on-transparent template glyph for the menu bar (macOS tints it automatically).
func renderMenuBarIcon(pointHeight: CGFloat, scale: CGFloat) -> CGImage {
    let height = Int(pointHeight * scale)
    let width = Int(pointHeight * 1.25 * scale)
    let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let inset = CGFloat(height) * 0.16
    let rect = CGRect(x: inset * 0.6, y: inset, width: CGFloat(width) - inset * 1.2, height: CGFloat(height) - inset * 2)
    drawGlyph(in: ctx, rect: rect, color: rgb(0x000000), cursorColor: rgb(0x000000))
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "make-icons", code: 1)
    }
    try data.write(to: url)
}

// App icon: macOS sizes 16/32/128/256/512 at 1x and 2x.
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try writePNG(renderAppIcon(size: pixels), to: appIconDir.appending(path: name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let appIconContents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: appIconContents, options: [.prettyPrinted, .sortedKeys])
    .write(to: appIconDir.appending(path: "Contents.json"))

// Menu-bar template icon: 18 pt tall.
try writePNG(renderMenuBarIcon(pointHeight: 18, scale: 1), to: menuIconDir.appending(path: "menubar.png"))
try writePNG(renderMenuBarIcon(pointHeight: 18, scale: 2), to: menuIconDir.appending(path: "menubar@2x.png"))
let menuContents: [String: Any] = [
    "images": [
        ["idiom": "universal", "scale": "1x", "filename": "menubar.png"],
        ["idiom": "universal", "scale": "2x", "filename": "menubar@2x.png"],
        ["idiom": "universal", "scale": "3x"],
    ],
    "info": ["author": "xcode", "version": 1],
    "properties": ["template-rendering-intent": "template"],
]
try JSONSerialization.data(withJSONObject: menuContents, options: [.prettyPrinted, .sortedKeys])
    .write(to: menuIconDir.appending(path: "Contents.json"))

try JSONSerialization.data(withJSONObject: ["info": ["author": "xcode", "version": 1]], options: [.prettyPrinted])
    .write(to: assets.appending(path: "Contents.json"))

try writePNG(renderAppIcon(size: 1024), to: docsDir.appending(path: "logo.png"))
print("Icons written to \(assets.path) and docs/logo.png")
