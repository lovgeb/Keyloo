import AppKit
import CoreGraphics
import Foundation

// Usage: swift scripts/generate-icon.swift <output-icns-path>
let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".build/AppIcon.icns"
let outputURL = URL(fileURLWithPath: outputPath)

let tempDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("KeylooIcon-\(UUID().uuidString)")
let iconsetURL = tempDir.appendingPathComponent("AppIcon.iconset")

try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer {
    try? FileManager.default.removeItem(at: tempDir)
}

func drawIcon(size: Int) -> NSBitmapImageRep {
    let px = CGFloat(size)
    guard
        let rep = NSBitmapImageRep(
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
        )
    else {
        fatalError("Failed to allocate bitmap for size \(size)")
    }

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Failed to create graphics context for size \(size)")
    }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    // macOS app icon inset & rounded squircle bounds
    let inset = px * 0.08
    let rect = CGRect(x: inset, y: inset, width: px - inset * 2, height: px - inset * 2)
    let cornerRadius = rect.width * 0.2237

    // Drop shadow behind icon base
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -px * 0.018),
        blur: px * 0.036,
        color: CGColor(red: 0.03, green: 0.12, blue: 0.34, alpha: 0.32)
    )
    let basePath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    cg.addPath(basePath)
    cg.setFillColor(CGColor(red: 0.18, green: 0.49, blue: 0.93, alpha: 1.0))
    cg.fillPath()
    cg.restoreGState()

    // Gradient background (#2F7FED -> #1B5FD4)
    cg.saveGState()
    cg.addPath(basePath)
    cg.clip()
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors =
        [
            CGColor(red: 0.106, green: 0.373, blue: 0.831, alpha: 1.0),  // bottom #1B5FD4
            CGColor(red: 0.184, green: 0.498, blue: 0.929, alpha: 1.0),  // mid #2F7FED
            CGColor(red: 0.310, green: 0.620, blue: 0.980, alpha: 1.0)  // top sheen
        ] as CFArray
    let locations: [CGFloat] = [0.0, 0.55, 1.0]
    guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else {
        fatalError("Failed to create background gradient")
    }
    cg.drawLinearGradient(
        gradient,
        start: CGPoint(x: rect.midX, y: rect.minY),
        end: CGPoint(x: rect.midX, y: rect.maxY),
        options: []
    )

    // Subtle radial top highlight
    let highlightColors =
        [
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.24),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
        ] as CFArray
    guard
        let highlightGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: highlightColors,
            locations: [0, 1]
        )
    else {
        fatalError("Failed to create highlight gradient")
    }
    cg.drawRadialGradient(
        highlightGrad,
        startCenter: CGPoint(x: rect.midX, y: rect.maxY * 0.92),
        startRadius: 0,
        endCenter: CGPoint(x: rect.midX, y: rect.maxY * 0.92),
        endRadius: rect.width * 0.68,
        options: []
    )

    // Stylized keycap shadow base (lower bevel)
    let keyW = rect.width * 0.62
    let keyH = rect.height * 0.60
    let keyX = rect.midX - keyW / 2
    let keyY = rect.midY - keyH / 2 - rect.height * 0.01
    let keyRadius = keyW * 0.22

    let keyBaseRect = CGRect(x: keyX, y: keyY - rect.height * 0.045, width: keyW, height: keyH)
    let keyBasePath = CGPath(roundedRect: keyBaseRect, cornerWidth: keyRadius, cornerHeight: keyRadius, transform: nil)
    cg.addPath(keyBasePath)
    cg.setFillColor(CGColor(red: 0.07, green: 0.22, blue: 0.52, alpha: 0.55))
    cg.fillPath()

    // Keycap top surface
    let keyTopRect = CGRect(x: keyX, y: keyY + rect.height * 0.02, width: keyW, height: keyH * 0.94)
    let keyTopPath = CGPath(roundedRect: keyTopRect, cornerWidth: keyRadius, cornerHeight: keyRadius, transform: nil)
    cg.saveGState()
    cg.addPath(keyTopPath)
    cg.clip()
    let capColors =
        [
            CGColor(red: 0.91, green: 0.95, blue: 1.0, alpha: 1.0),
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        ] as CFArray
    guard let capGrad = CGGradient(colorsSpace: colorSpace, colors: capColors, locations: [0, 1]) else {
        fatalError("Failed to create keycap gradient")
    }
    cg.drawLinearGradient(
        capGrad,
        start: CGPoint(x: keyTopRect.midX, y: keyTopRect.minY),
        end: CGPoint(x: keyTopRect.midX, y: keyTopRect.maxY),
        options: []
    )
    cg.restoreGState()

    // Keycap subtle rim border
    cg.addPath(keyTopPath)
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
    cg.setLineWidth(max(1.0, px * 0.01))
    cg.strokePath()

    // Stylized lightning bolt inside the keycap
    let bx = keyTopRect.midX
    let by = keyTopRect.midY
    let bw = keyTopRect.width * 0.44
    let bh = keyTopRect.height * 0.58

    let bolt = CGMutablePath()
    bolt.move(to: CGPoint(x: bx + bw * 0.14, y: by + bh * 0.50))
    bolt.addLine(to: CGPoint(x: bx - bw * 0.44, y: by - bh * 0.04))
    bolt.addLine(to: CGPoint(x: bx - bw * 0.02, y: by - bh * 0.04))
    bolt.addLine(to: CGPoint(x: bx - bw * 0.18, y: by - bh * 0.50))
    bolt.addLine(to: CGPoint(x: bx + bw * 0.44, y: by + bh * 0.08))
    bolt.addLine(to: CGPoint(x: bx + bw * 0.02, y: by + bh * 0.08))
    bolt.closeSubpath()

    cg.saveGState()
    cg.addPath(bolt)
    cg.clip()
    let boltColors =
        [
            CGColor(red: 0.106, green: 0.373, blue: 0.831, alpha: 1.0),
            CGColor(red: 0.22, green: 0.56, blue: 0.98, alpha: 1.0)
        ] as CFArray
    guard let boltGrad = CGGradient(colorsSpace: colorSpace, colors: boltColors, locations: [0, 1]) else {
        fatalError("Failed to create bolt gradient")
    }
    cg.drawLinearGradient(
        boltGrad,
        start: CGPoint(x: bx, y: by - bh * 0.5),
        end: CGPoint(x: bx, y: by + bh * 0.5),
        options: []
    )
    cg.restoreGState()

    // Outer inner-glow border on squircle
    cg.restoreGState()
    cg.addPath(basePath)
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    cg.setLineWidth(max(1.0, px * 0.008))
    cg.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let specs: [(String, Int)] = [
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

for (filename, size) in specs {
    let rep = drawIcon(size: size)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG for \(filename)")
    }
    try data.write(to: iconsetURL.appendingPathComponent(filename))
}

let parentDir = outputURL.deletingLastPathComponent()
try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", outputURL.path]
try process.run()
process.waitUntilExit()

guard process.terminationStatus == 0 else {
    fatalError("iconutil failed with status \(process.terminationStatus)")
}
print("Generated \(outputURL.path)")
