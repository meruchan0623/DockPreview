import AppKit
import CoreGraphics

// Artwork is drawn in a 1024-point square, with transparent padding for macOS.
let size = 1024
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: 0, space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.translateBy(x: 0, y: CGFloat(size))
context.scaleBy(x: 1, y: -1)

func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func rounded(_ bounds: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func fill(_ bounds: CGRect, _ radius: CGFloat, _ rgb: UInt32, _ alpha: CGFloat = 1) {
    context.addPath(rounded(bounds, radius))
    context.setFillColor(color(rgb, alpha))
    context.fillPath()
}

func stroke(_ bounds: CGRect, _ radius: CGFloat, _ rgb: UInt32, _ alpha: CGFloat, _ width: CGFloat) {
    context.addPath(rounded(bounds, radius))
    context.setStrokeColor(color(rgb, alpha))
    context.setLineWidth(width)
    context.strokePath()
}

func gradient(_ bounds: CGRect, _ radius: CGFloat, _ colors: [CGColor]) {
    context.saveGState()
    context.addPath(rounded(bounds, radius))
    context.clip()
    let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: CGPoint(x: bounds.minX, y: bounds.minY),
                               end: CGPoint(x: bounds.maxX, y: bounds.maxY),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
}

let tile = CGRect(x: 84, y: 84, width: 856, height: 856)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: color(0x10192e, 0.35))
fill(tile, 191, 0x101d3c)
context.restoreGState()
gradient(tile, 191, [color(0x213962), color(0x132745), color(0x15203c)])
stroke(tile.insetBy(dx: 3, dy: 3), 188, 0xb3d6f3, 0.25, 5)

let rear = CGRect(x: 408, y: 245, width: 364, height: 268)
gradient(rear, 40, [color(0x477caf), color(0x274b77)])
stroke(rear, 40, 0xabd8fc, 0.57, 5)

let front = CGRect(x: 244, y: 309, width: 434, height: 300)
context.saveGState()
context.setShadow(offset: CGSize(width: 4, height: -13), blur: 30, color: color(0x071122, 0.45))
fill(front, 43, 0x99edef)
context.restoreGState()
gradient(front, 43, [color(0xc9fff1), color(0x71dbe4), color(0x5194df)])
stroke(front.insetBy(dx: 2, dy: 2), 41, 0xffffff, 0.7, 4)

for x in [278, 302, 326] {
    fill(CGRect(x: x, y: 341, width: 13, height: 13), 7, 0x204c68, 0.65)
}
fill(CGRect(x: 274, y: 378, width: 374, height: 198), 20, 0x143752, 0.73)
fill(CGRect(x: 299, y: 405, width: 120, height: 143), 12, 0x6acfd9, 0.65)
fill(CGRect(x: 442, y: 409, width: 132, height: 14), 7, 0xc9f8f2, 0.85)
fill(CGRect(x: 442, y: 440, width: 180, height: 11), 5, 0xa4dfed, 0.5)
fill(CGRect(x: 442, y: 465, width: 155, height: 11), 5, 0xa4dfed, 0.4)

let dock = CGRect(x: 245, y: 686, width: 534, height: 88)
gradient(dock, 44, [color(0x41617c), color(0x263753)])
stroke(dock, 44, 0xc7e5f8, 0.36, 4)
for x in [313, 433, 553, 673] {
    let active = x == 433
    fill(CGRect(x: x, y: 708, width: 42, height: 42), 12, active ? 0xa5fff0 : 0x98b5ce, active ? 1 : 0.43)
}
fill(CGRect(x: 448, y: 795, width: 12, height: 12), 6, 0xa5fff0)

let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
let png = bitmap.representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
