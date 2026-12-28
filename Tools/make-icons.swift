// Draws the app icon and the Chrome extension icons from the same cat the app draws. Run: sh Tools/make-icons.sh
import AppKit

extension CGPath {
    var svg: String {
        var out = ""
        func f(_ p: CGPoint) -> String { String(format: "%.2f %.2f", p.x, p.y) }
        applyWithBlock { element in
            let p = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint: out += "M\(f(p[0]))"
            case .addLineToPoint: out += "L\(f(p[0]))"
            case .addQuadCurveToPoint: out += "Q\(f(p[0])) \(f(p[1]))"
            case .addCurveToPoint: out += "C\(f(p[0])) \(f(p[1])) \(f(p[2]))"
            case .closeSubpath: out += "Z"
            @unknown default: break
            }
        }
        return out
    }
}

/// The cat peeks in from the left. One edge cuts it off cleanly and the other side stays an open black field:
/// a thin black gap between the cat and the edge of the tile looks like a mistake. Shifts and the radius are parts of the side.
func portrait(_ side: Double) -> CGPath {
    var place = CGAffineTransform(translationX: side * 0.27, y: side * 0.84).rotated(by: 16 * .pi / 180).scaledBy(x: side * 0.60, y: side * 0.60)
    return MascotShape.cat(.look(22, 18, roll: 0, ears: 1)).copy(using: &place)!
}

let icon = CommandLine.arguments[1], ext = CommandLine.arguments[2]

// App icon: Icon Composer adds the glass edge, the shadow and the dark and tinted looks.
try FileManager.default.createDirectory(atPath: icon + "/Assets", withIntermediateDirectories: true)
let head = portrait(1024)
try """
<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs><linearGradient id="fur" gradientUnits="userSpaceOnUse" x1="512" y1="260" x2="512" y2="1024"><stop offset="0" stop-color="#fff"/><stop offset=".45" stop-color="#fff"/><stop offset="1" stop-color="#e4e4e6"/></linearGradient></defs>
<path fill="url(#fur)" fill-rule="evenodd" d="\(head.svg)"/>
</svg>

""".write(toFile: icon + "/Assets/cat.svg", atomically: true, encoding: .utf8)
try """
{
  "fill" : { "solid" : "srgb:0.00000,0.00000,0.00000,1.00000" },
  "groups" : [
    {
      "layers" : [ { "glass" : true, "image-name" : "cat.svg", "name" : "cat" } ],
      "shadow" : { "kind" : "neutral", "opacity" : 0.5 },
      "translucency" : { "enabled" : false, "value" : 0.5 }
    }
  ],
  "supported-platforms" : { "squares" : [ "macOS" ] }
}

""".write(toFile: icon + "/icon.json", atomically: true, encoding: .utf8)

// Extension icons. The largest one keeps the margin that the Chrome Web Store asks for.
for (px, margin) in [(16, 0.0), (32, 0), (48, 0), (128, 16)] {
    let side = Double(px) - margin * 2
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: margin, y: Double(px) - margin); ctx.scaleBy(x: 1, y: -1)
    ctx.addPath(CGPath(roundedRect: .init(x: 0, y: 0, width: side, height: side), cornerWidth: side * 0.235, cornerHeight: side * 0.235, transform: nil)); ctx.clip()
    ctx.setFillColor(gray: 0, alpha: 1); ctx.fill([CGRect(x: 0, y: 0, width: side, height: side)])
    ctx.addPath(portrait(side)); ctx.setFillColor(gray: 1, alpha: 1); ctx.fillPath(using: .evenOdd)
    // A hairline keeps the white side of the tile visible on a white toolbar.
    ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: 0.5, dy: 0.5), cornerWidth: side * 0.235 - 0.5, cornerHeight: side * 0.235 - 0.5, transform: nil))
    ctx.setStrokeColor(gray: 0, alpha: 0.2); ctx.setLineWidth(1); ctx.strokePath()
    try NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(filePath: "\(ext)/icon-\(px).png"))
}
