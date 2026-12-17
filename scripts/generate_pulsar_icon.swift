#!/usr/bin/swift
// From rory-orbit: swift scripts/generate_pulsar_icon.swift [Assets directory]
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ rgb: Int, alpha: CGFloat = 1) -> CGColor {
    let channels = [rgb >> 16, (rgb >> 8) & 255, rgb & 255].map { CGFloat($0) / 255 }
    return CGColor(colorSpace: srgb, components: channels + [alpha])!
}

func gradient(_ colors: [Int]) -> CGGradient {
    CGGradient(colorsSpace: srgb, colors: colors.map { color($0) } as CFArray, locations: nil)!
}

// An incoming trace rises to the crown of a P and returns in one open stroke.
// Coordinates use a 100-unit artboard, with the origin in the top left.
func pulse() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 13, y: 61.5))
    path.addLine(to: CGPoint(x: 24, y: 61.5))
    path.addCurve(to: CGPoint(x: 36, y: 51.5), control1: CGPoint(x: 30, y: 61.5), control2: CGPoint(x: 33, y: 59.5))
    path.addLine(to: CGPoint(x: 44, y: 30.5))
    path.addCurve(to: CGPoint(x: 59, y: 20.5), control1: CGPoint(x: 46, y: 24.5), control2: CGPoint(x: 51, y: 20.5))
    path.addLine(to: CGPoint(x: 66, y: 20.5))
    path.addCurve(to: CGPoint(x: 85, y: 38.5), control1: CGPoint(x: 79, y: 20.5), control2: CGPoint(x: 88, y: 27.5))
    path.addCurve(to: CGPoint(x: 62, y: 54.5), control1: CGPoint(x: 83, y: 48.5), control2: CGPoint(x: 74, y: 54.5))
    path.addLine(to: CGPoint(x: 57, y: 54.5))
    path.addLine(to: CGPoint(x: 46, y: 79.5))
    return path
}

func drawPulse(in context: CGContext, box: CGRect, weight: CGFloat, template: Bool) {
    context.saveGState()
    context.translateBy(x: box.minX, y: box.minY)
    context.scaleBy(x: box.width / 100, y: box.height / 100)
    context.addPath(pulse().copy(strokingWithWidth: weight, lineCap: .round, lineJoin: .round, miterLimit: 1))
    if template {
        context.setFillColor(color(0x000000))
        context.fillPath()
    } else {
        context.clip()
        context.drawLinearGradient(gradient([0x3a85cb, 0x287bc8]), start: CGPoint(x: 27, y: 17),
                                   end: CGPoint(x: 63, y: 82), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    context.restoreGState()
}

func drawTile(in context: CGContext, pixels: Int) {
    let rect = CGRect(x: 9.8, y: 9.2, width: 80.4, height: 80.4)
    let tile = CGPath(roundedRect: rect, cornerWidth: 18.4, cornerHeight: 18.4, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -CGFloat(pixels) * 0.012), blur: CGFloat(pixels) * 0.014,
                      color: color(0x213544, alpha: 0.21))
    context.setFillColor(color(0xe4eaed))
    context.addPath(tile)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(tile)
    context.clip()
    context.drawLinearGradient(gradient([0xf9fbfc, 0xeceff2, 0xd8e0e6]), start: CGPoint(x: 41, y: 10),
                               end: CGPoint(x: 55, y: 90), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.setLineWidth(0.75)
    context.setStrokeColor(color(0x7893a3, alpha: 0.28))
    context.addPath(tile)
    context.strokePath()
    context.restoreGState()
}

enum Artwork { case app, header, menu }

func writePNG(_ kind: Artwork, pixels: Int, points: Int, to url: URL) throws {
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                  bytesPerRow: pixels * 4, space: srgb,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    context.setShouldAntialias(true)
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: CGFloat(pixels) / 100, y: -CGFloat(pixels) / 100)
    switch kind {
    case .app:
        drawTile(in: context, pixels: pixels)
        let small = points <= 32
        let side: CGFloat = small ? 74 : 70
        let inset = (100 - side) / 2
        drawPulse(in: context, box: CGRect(x: inset, y: inset - 0.5, width: side, height: side),
                  weight: small ? 13.4 : 11, template: false)
    case .header:
        drawPulse(in: context, box: CGRect(x: 1, y: 1, width: 98, height: 98), weight: 11.4, template: false)
    case .menu:
        drawPulse(in: context, box: CGRect(x: 0, y: 0, width: 100, height: 100), weight: 12.6, template: true)
    }
    guard let image = context.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

func generate(in assets: URL) throws {
    let files = FileManager.default
    let icons = assets.appendingPathComponent("ProviderIcons", isDirectory: true)
    try files.createDirectory(at: icons, withIntermediateDirectories: true)
    let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let iconset = temp.appendingPathComponent("Pulsar.iconset", isDirectory: true)
    try files.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: temp) }

    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let suffix = scale == 1 ? "" : "@2x"
            let filename = "icon_\(size)x\(size)\(suffix).png"
            try writePNG(.app, pixels: size * scale, points: size, to: iconset.appendingPathComponent(filename))
        }
    }
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    tool.arguments = ["-c", "icns", iconset.path, "-o", assets.appendingPathComponent("AppIcon.icns").path]
    try tool.run()
    tool.waitUntilExit()
    guard tool.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }

    try writePNG(.header, pixels: 256, points: 29, to: icons.appendingPathComponent("pulsar.png"))
    try writePNG(.menu, pixels: 128, points: 16, to: icons.appendingPathComponent("pulsar-template.png"))
}

try generate(in: URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Assets", isDirectory: true))
