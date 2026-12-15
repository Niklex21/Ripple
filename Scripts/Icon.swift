import AppKit
import CoreGraphics

// The icon and the sidebar mark use the same three ripples and point of contact.
let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
func color(_ hex: Int, alpha: CGFloat = 1) -> CGColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255, alpha: alpha
    ).cgColor
}

func render(size: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 1024
    c.scaleBy(x: scale, y: scale)
    let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tile = CGPath(roundedRect: rect, cornerWidth: 192, cornerHeight: 192, transform: nil)
    func shadow(_ dy: CGFloat, _ blur: CGFloat, _ opacity: CGFloat) {
        c.setShadow(
            offset: CGSize(width: 0, height: dy * scale), blur: blur * scale, color: color(0x140932, alpha: opacity))
    }
    func gradient(_ colors: [CGColor], _ a: CGPoint, _ b: CGPoint) {
        let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        c.drawLinearGradient(gradient, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    c.saveGState()
    shadow(-18, 30, 0.30)
    c.addPath(tile)
    c.setFillColor(color(0x4933bc))
    c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(tile)
    c.clip()
    gradient(
        [color(0xa69bff), color(0x7666f4), color(0x5e45e6), color(0x3821ab)], CGPoint(x: 252, y: 920),
        CGPoint(x: 722, y: 100))
    let radial = CGGradient(
        colorsSpace: space, colors: [color(0xe6e1ff, alpha: 0.56), color(0xbac4ff, alpha: 0)] as CFArray, locations: nil
    )!
    c.drawRadialGradient(
        radial, startCenter: CGPoint(x: 353, y: 880), startRadius: 0, endCenter: CGPoint(x: 353, y: 880),
        endRadius: 615, options: [])
    c.addPath(tile)
    c.setLineWidth(10); c.setStrokeColor(color(0xeceaff, alpha: 0.35)); c.strokePath()
    c.restoreGState()
    for i in (0...2).reversed() {
        let r = CGFloat(132 + 84 * i)
        let h = CGFloat(71 + 48 * i)
        let y = CGFloat(491 - 32 * i)
        let thickness: CGFloat = size <= 32 ? 39 : 32
        let ellipse = CGRect(x: 512 - r, y: y - h, width: 2 * r, height: 2 * h)
        c.saveGState()
        shadow(-13, 16, 0.3)
        c.setStrokeColor(color(0xe5e3ff))
        c.setLineWidth(thickness)
        c.strokeEllipse(in: ellipse.offsetBy(dx: 0, dy: -6))
        c.restoreGState()
        c.saveGState()
        c.addEllipse(in: ellipse.insetBy(dx: -thickness / 2, dy: -thickness / 2))
        c.addEllipse(in: ellipse.insetBy(dx: thickness / 2, dy: thickness / 2))
        c.clip(using: .evenOdd)
        gradient(
            [color(0xe4eaff), color(0xffffff), color(0xd9d8ff)], CGPoint(x: 382, y: y + h), CGPoint(x: 532, y: y - h))
        c.restoreGState()
    }
    let orb = CGRect(x: 436, y: 527, width: 152, height: 152)
    c.saveGState()
    shadow(-16, 28, 0.28)
    c.setFillColor(color(0xffffff)); c.fillEllipse(in: orb)
    c.restoreGState()
    c.addEllipse(in: orb); c.clip()
    gradient([color(0xffffff), color(0xfdfdff), color(0xd0d1ff)], CGPoint(x: 478, y: 653), CGPoint(x: 554, y: 535))
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

for dimension in [16, 32, 128, 256, 512] {
    for factor in 1...2 {
        let name = "icon_\(dimension)x\(dimension)" + (factor == 2 ? "@2x" : "") + ".png"
        try render(size: dimension * factor).write(to: dir.appendingPathComponent(name))
    }
}
