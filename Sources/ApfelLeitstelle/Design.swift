import SwiftUI

extension Color {
    init(light: UInt32, dark: UInt32) {
        func color(_ n: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((n >> 16) & 255) / 255, green: CGFloat((n >> 8) & 255) / 255,
                    blue: CGFloat(n & 255) / 255, alpha: 1)
        }
        self.init(nsColor: NSColor(name: nil) { appearance in
            color(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        })
    }
    static let panel = Color(light: 0xffffff, dark: 0x232624)
    static let canvas = Color(light: 0xf6f7f6, dark: 0x191b1a)
    static let rail = Color(light: 0xedefec, dark: 0x202320)
    static let edge = Color(light: 0xdce1dc, dark: 0x383e39)
    static let leaf = Color(light: 0x27754e, dark: 0x7ed8a5)
    static let leafWash = Color(light: 0xddebe0, dark: 0x2c4334)
    static let muted = Color(light: 0x59645d, dark: 0xaeb9b1)
    static let iris = Color(light: 0x7465a5, dark: 0xb3a3e3)
    static let ocean = Color(light: 0x437598, dark: 0x88bbdb)
}

struct BrandMark: View {
    var size: CGFloat = 34
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27).fill(
                LinearGradient(colors: [Color(red: 0.24, green: 0.46, blue: 0.32),
                                        Color(red: 0.11, green: 0.24, blue: 0.17)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Canvas { context, s in
                let w = s.width, h = s.height
                var p = Path()
                for (i, point) in [(0.13, 0.61), (0.31, 0.61), (0.43, 0.30), (0.55, 0.74), (0.66, 0.46), (0.74, 0.55), (0.87, 0.55)].enumerated() {
                    let pt = CGPoint(x: point.0 * w, y: point.1 * h)
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                context.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: w * 0.055, lineCap: .round, lineJoin: .round))
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct Eyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.15).foregroundStyle(Color.muted)
    }
}

struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white).padding(.horizontal, 13).frame(height: 33)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color(red: 0.16, green: 0.40, blue: 0.26)))
            .opacity(configuration.isPressed ? 0.76 : 1)
    }
}

struct Tile: View {
    let service: Service
    var size: CGFloat = 34
    var body: some View {
        let color: Color = {
            switch service.profileID {
            case "jellyfin", "lmstudio": return .iris
            case "syncthing", "unifi": return .ocean
            case "transmission": return .orange
            default: return service.kind == .docker ? .ocean : .leaf
            }
        }()
        Image(systemName: service.symbol).font(.system(size: size * 0.43, weight: .medium))
            .foregroundStyle(color).frame(width: size, height: size)
            .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct StateBadge: View {
    let state: ServiceState
    var color: Color {
        switch state {
        case .running: return .leaf
        case .offline, .unhealthy: return .red
        case .starting, .paused: return .orange
        default: return .muted
        }
    }
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(state.rawValue).font(.system(size: 11, weight: .medium))
        }.foregroundStyle(color).padding(.horizontal, 7).padding(.vertical, 4)
            .background(color.opacity(0.10), in: Capsule())
    }
}

extension View {
    func panelStyle() -> some View {
        self.background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.edge, lineWidth: 1).allowsHitTesting(false) }
    }
}

struct Trend: View {
    let values: [Double]
    var body: some View {
        Canvas { ctx, s in
            guard let last = values.last else { return }
            let right = s.width - 2, bottom = s.height - 2
            let step = (right - 2) / 39
            let start = right - step * CGFloat(values.count - 1)
            func y(_ v: Double) -> CGFloat { 2 + (bottom - 2) * (1 - min(1, max(0, v))) }
            var line = Path()
            for (i, v) in values.enumerated() {
                let point = CGPoint(x: start + CGFloat(i) * step, y: y(v))
                if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            var area = line
            area.addLine(to: CGPoint(x: right, y: s.height))
            area.addLine(to: CGPoint(x: start, y: s.height))
            area.closeSubpath()
            ctx.fill(area, with: .linearGradient(Gradient(colors: [.leaf.opacity(0.22), .leaf.opacity(0.03)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: s.height)))
            ctx.stroke(line, with: .color(.leaf), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
            ctx.fill(Path(ellipseIn: CGRect(x: right - 2, y: y(last) - 2, width: 4, height: 4)), with: .color(.leaf))
        }.accessibilityHidden(true)
    }
}

struct Meter: View {
    let value: Double?
    let color: Color
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.13))
                if let value { Capsule().fill(color).frame(width: geo.size.width * min(1, max(0, value))) }
            }
        }.frame(height: 5).accessibilityHidden(true)
    }
}
