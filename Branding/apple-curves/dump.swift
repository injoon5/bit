// Dumps Apple's own continuous-corner ("squircle") curves as SVG path data,
// straight from SwiftUI's RoundedRectangle(style: .continuous) / Capsule(style: .continuous).
// Usage: swift apple-curves/dump.swift > apple-curves/paths.json
import SwiftUI

func svg(_ p: Path) -> String {
    var s = ""
    func f(_ v: CGFloat) -> String { String(format: "%.3f", v).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression) }
    p.forEach { e in
        switch e {
        case .move(let a): s += "M\(f(a.x)) \(f(a.y))"
        case .line(let a): s += "L\(f(a.x)) \(f(a.y))"
        case .quadCurve(let a, let c): s += "Q\(f(c.x)) \(f(c.y)) \(f(a.x)) \(f(a.y))"
        case .curve(let a, let c1, let c2): s += "C\(f(c1.x)) \(f(c1.y)) \(f(c2.x)) \(f(c2.y)) \(f(a.x)) \(f(a.y))"
        case .closeSubpath: s += "Z"
        }
    }
    return s
}
func rr(_ r: CGRect, _ radius: CGFloat) -> String { svg(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: r)) }

var out: [String: String] = [:]
// iOS / iPadOS / Liquid Glass icon: full 1024 canvas, corner radius 0.2237 × side.
out["ios-icon-1024"] = rr(CGRect(x: 0, y: 0, width: 1024, height: 1024), 1024 * 0.2237)
// macOS icon grid: 824 × 824 body centred in 1024 (100 pt margin), radius 185.4.
out["mac-icon-1024"] = rr(CGRect(x: 100, y: 100, width: 824, height: 824), 185.4)
// Apple touch icon / generic 180 square.
out["ios-icon-180"] = rr(CGRect(x: 0, y: 0, width: 180, height: 180), 180 * 0.2237)
// The caret stem as a continuous capsule (same box as Assets/caret.svg).
out["caret-capsule-continuous"] = svg(Capsule(style: .continuous).path(in: CGRect(x: 328, y: 200, width: 112, height: 608)))
out["caret-capsule-circular"] = svg(Capsule(style: .circular).path(in: CGRect(x: 328, y: 200, width: 112, height: 608)))
let data = try! JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
print(String(data: data, encoding: .utf8)!)
