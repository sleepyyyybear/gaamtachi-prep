import WidgetKit
import SwiftUI

struct GaamtachiWidget: Widget {
    let kind: String = "GaamtachiWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: GaamtachiWidgetProvider()) { entry in
            if #available(iOS 17.0, *) {
                GaamtachiWidgetView(entry: entry)
                    .containerBackground(.fill.tertiary, for: .widget)
            } else {
                GaamtachiWidgetView(entry: entry)
            }
        }
        .configurationDisplayName("Gaâmtachi Pet")
        .description("Your companion pet says hi.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct GaamtachiWidgetView: View {
    let entry: WidgetEntry

    private var phrase: String {
        let phrases = [
            "Your pet says hi",
            "Feed your pet",
            "Check in with your pet"
        ]
        let id = max(0, min(entry.data.phraseId, phrases.count - 1))
        return phrases[id]
    }

    var body: some View {
        VStack(spacing: 8) {
            PetIcon(species: entry.data.species, mood: entry.data.mood)
                .frame(width: 80, height: 80)
            Text(phrase)
                .font(.caption)
                .foregroundColor(.primary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "DDEFE9"))
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }
}

private struct PetIcon: View {
    let species: String
    let mood: String

    private let ear = Color(hex: "E3A468")
    private let face = Color(hex: "FFF1DC")
    private let blush = Color(hex: "F7B7A3")
    private let ink = Color(hex: "2B1E1A")
    private let mouth = Color(hex: "B8473F")
    private let nose = Color(hex: "E88F8F")

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 180
            let isCat = species == "cat"

            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: (x - 30) * scale, y: (y - 10) * scale)
            }

            func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ color: Color, opacity: Double = 1) {
                let rect = CGRect(
                    x: (cx - rx - 30) * scale,
                    y: (cy - ry - 10) * scale,
                    width: rx * 2 * scale,
                    height: ry * 2 * scale
                )
                context.fill(Path(ellipseIn: rect), with: .color(color.opacity(opacity)))
            }

            func triangle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, color: Color) {
                var path = Path()
                path.move(to: point(a.x, a.y))
                path.addLine(to: point(b.x, b.y))
                path.addLine(to: point(c.x, c.y))
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }

            func stroke(_ path: Path, color: Color, width: CGFloat) {
                context.stroke(path, with: .color(color), lineWidth: width * scale)
            }

            if isCat {
                triangle(CGPoint(x: 58, y: 72), CGPoint(x: 46, y: 16), CGPoint(x: 100, y: 48), color: ear)
                triangle(CGPoint(x: 62, y: 60), CGPoint(x: 55, y: 33), CGPoint(x: 84, y: 50), color: blush)
                triangle(CGPoint(x: 182, y: 72), CGPoint(x: 194, y: 16), CGPoint(x: 140, y: 48), color: ear)
                triangle(CGPoint(x: 178, y: 60), CGPoint(x: 185, y: 33), CGPoint(x: 156, y: 50), color: blush)
            } else {
                ellipse(62, 86, 22, 40, ear)
                ellipse(178, 86, 22, 40, ear)
            }

            ellipse(120, 104, 70, 70, face)
            ellipse(58, 124, 15, 15, face)
            ellipse(182, 124, 15, 15, face)
            ellipse(110, 36, 9, 9, face)
            ellipse(123, 31, 10, 10, face)
            ellipse(134, 38, 8, 8, face)

            if isCat {
                var whisker = Path()
                whisker.move(to: point(120, 52))
                whisker.addLine(to: point(120, 64))
                whisker.move(to: point(108, 54))
                whisker.addLine(to: point(111, 65))
                whisker.move(to: point(132, 54))
                whisker.addLine(to: point(129, 65))
                stroke(whisker, color: ear, width: 5)
            }

            let eyeX: CGFloat = isCat ? 28 : 26
            let eyeY: CGFloat = isCat ? 106 : 104
            let leftEye = 120 - eyeX
            let rightEye = 120 + eyeX
            let cheekY: CGFloat = isCat ? 126 : 124
            let cheekX: CGFloat = isCat ? 44 : 42
            ellipse(120 - cheekX, cheekY, 9, 9, blush, opacity: 0.75)
            ellipse(120 + cheekX, cheekY, 9, 9, blush, opacity: 0.75)

            if mood == "happy" {
                for x in [leftEye, rightEye] {
                    var eye = Path()
                    eye.move(to: point(x - 9, eyeY + 4))
                    eye.addQuadCurve(to: point(x + 9, eyeY + 4), control: point(x, eyeY - 10))
                    stroke(eye, color: ink, width: 5)
                }
            } else {
                ellipse(leftEye, eyeY, 9, 11, ink)
                ellipse(rightEye, eyeY, 9, 11, ink)
                ellipse(leftEye + 3, eyeY - 4, 3.5, 3.5, .white)
                ellipse(rightEye + 3, eyeY - 4, 3.5, 3.5, .white)
                for x in [leftEye, rightEye] {
                    var brow = Path()
                    brow.move(to: point(x - 10, eyeY - 16))
                    brow.addQuadCurve(to: point(x + 10, eyeY - 15), control: point(x, eyeY - 20))
                    stroke(brow, color: ink, width: 3.5)
                }
            }

            if isCat {
                triangle(CGPoint(x: 114, y: 120), CGPoint(x: 126, y: 120), CGPoint(x: 120, y: 128), color: nose)
                if mood == "waiting" {
                    ellipse(120, 138, 5, 4, ink)
                } else {
                    var smile = Path()
                    smile.move(to: point(106, 130))
                    smile.addQuadCurve(to: point(134, 130), control: point(120, 150))
                    smile.closeSubpath()
                    context.fill(smile, with: .color(mouth))
                }
            } else {
                ellipse(120, 122, 11, 8, ink)
                if mood == "waiting" {
                    ellipse(120, 138, 5, 4, ink)
                } else {
                    var smile = Path()
                    smile.move(to: point(104, 133))
                    smile.addQuadCurve(to: point(136, 133), control: point(120, 159))
                    smile.closeSubpath()
                    context.fill(smile, with: .color(mouth))
                    ellipse(120, 146, 8, 6, Color(hex: "F28C8C"))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r, g, b: UInt64
        switch hex.count {
        case 3:
            r = (int >> 8) & 0xF
            g = (int >> 4) & 0xF
            b = int & 0xF
            self.init(
                red: Double(r) / 15.0,
                green: Double(g) / 15.0,
                blue: Double(b) / 15.0
            )
        case 6:
            r = (int >> 16) & 0xFF
            g = (int >> 8) & 0xFF
            b = int & 0xFF
            self.init(
                red: Double(r) / 255.0,
                green: Double(g) / 255.0,
                blue: Double(b) / 255.0
            )
        default:
            self.init(.gray)
        }
    }
}

#Preview {
    let data = WidgetData(species: "dog", mood: "happy", phraseId: 0)
    let entry = WidgetEntry(data: data, date: Date())
    GaamtachiWidgetView(entry: entry)
}
