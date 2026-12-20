import SwiftUI

struct Sparkline: View {
    let values: [Double]
    let cpu: Bool

    var body: some View {
        Canvas { context, size in
            guard let largest = values.max() else { return }
            let ceiling = max(largest * 1.15, cpu ? 30 : 1)
            if values.count == 1 {
                let first = CGRect(x: max(0, size.width - 5), y: (1 - largest / ceiling) * max(0, size.height - 5), width: 5, height: 5)
                context.fill(Path(ellipseIn: first), with: .color(Palette.accent))
                return
            }
            var path = Path()
            let step = size.width / Double(values.count - 1)
            for (index, value) in values.enumerated() {
                let point = CGPoint(x: Double(index) * step, y: (1 - value / ceiling) * (size.height - 2))
                if let previous = path.currentPoint {
                    path.addCurve(to: point, control1: CGPoint(x: previous.x + step / 2, y: previous.y),
                                  control2: CGPoint(x: point.x - step / 2, y: point.y))
                } else { path.move(to: point) }
            }
            context.stroke(path, with: .color(Palette.accent), lineWidth: 1.45)
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.addLine(to: CGPoint(x: 0, y: size.height))
            path.closeSubpath()
            context.fill(path, with: .linearGradient(Gradient(colors: [Palette.accent.opacity(0.28), Palette.accent.opacity(0.02)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }.accessibilityHidden(true)
    }
}
