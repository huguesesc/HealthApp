import SwiftUI

/// A 100 × 100 illustration. Each curve lists the two control points
/// followed by the endpoint. The face pivots independently of the shell.
private struct TurtlePainter {
    var canvas: GraphicsContext
    let pose: NellMascotPose

    private let ink = Color(red: 0.025, green: 0.18, blue: 0.17)
    private let deep = Color(red: 0.015, green: 0.30, blue: 0.28)
    private let jade = Color(red: 0.035, green: 0.64, blue: 0.46)
    private let mint = Color(red: 0.48, green: 0.90, blue: 0.68)
    private let lime = Color(red: 0.81, green: 0.98, blue: 0.66)
    private let ivory = Color(red: 1, green: 0.97, blue: 0.79)
    private let gold = Color(red: 1, green: 0.71, blue: 0.26)
    private let coral = Color(red: 1, green: 0.49, blue: 0.31)

    init(canvas: GraphicsContext, pose: NellMascotPose) {
        self.canvas = canvas
        self.pose = pose
    }

    private typealias Curve = (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)

    private func path(_ x: CGFloat, _ y: CGFloat, _ curves: Curve...) -> Path {
        var result = Path()
        result.move(to: CGPoint(x: x, y: y))
        for c in curves {
            result.addCurve(to: CGPoint(x: c.4, y: c.5), control1: CGPoint(x: c.0, y: c.1),
                            control2: CGPoint(x: c.2, y: c.3))
        }
        return result
    }

    private func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h))
    }

    private func paint(_ p: Path, _ colors: [Color], outline: Color? = nil) {
        let box = p.boundingRect
        canvas.fill(p, with: .linearGradient(Gradient(colors: colors),
            startPoint: CGPoint(x: box.midX - box.width * 0.23, y: box.minY),
            endPoint: CGPoint(x: box.midX + box.width * 0.15, y: box.maxY)))
        if let outline { line(p, outline, 0.85) }
    }

    private func line(_ p: Path, _ color: Color, _ width: CGFloat) {
        canvas.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private func spot(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
        canvas.fill(oval(x, y, w, h), with: .color(color))
    }

    func draw() {
        spot(21, 84, 61, 7, deep.opacity(0.17))
        line(oval(10, 82, 80, 11), jade.opacity(0.48), 0.9)
        line(path(4, 87, (6, 97, 73, 101, 91, 92)), mint.opacity(0.82), 1)
        // Far flipper and trailing feet
        if pose == .wave || pose == .success {
            paint(path(35, 63, (17, 73, 4, 58, 3, 40), (4, 30, 14, 44, 22, 48),
                       (27, 50, 34, 55, 35, 63)), [lime, mint, deep], outline: deep)
            line(path(6, 42, (7, 47, 8, 49, 10, 51)), ivory, 1.1)
            line(path(5, 32, (4, 31, 3, 30, 2, 28)), gold, 2)
            line(path(10, 31, (10, 29, 11, 27, 11, 25)), gold, 2)
        } else {
            paint(path(43, 65, (36, 78, 6, 84, 12, 76), (17, 68, 28, 57, 43, 65)),
                  [mint, jade, deep], outline: deep)
        }
        paint(path(67, 56, (96, 54, 106, 74, 87, 70), (76, 68, 67, 65, 67, 56)),
              [lime, jade, deep], outline: deep)
        paint(path(33, 52, (47, 47, 86, 42, 91, 55), (91, 72, 58, 79, 38, 68),
                   (32, 64, 30, 58, 33, 52)), [gold, ivory, gold], outline: deep)
        line(path(70, 65, (75, 65, 79, 64, 83, 62)), ivory, 1.6)
        shell()
        nearFlipper()
        face()
        if pose == .guardian { shield() }
        if pose == .success || pose == .progress {
            sparkle(15, 18, 6)
            sparkle(86, 15, 5)
            sparkle(94, 24, 3)
        }
    }

    private func shell() {
        let dome = path(31, 53, (33, 29, 46, 17, 63, 18), (83, 18, 91, 34, 94, 51),
                        (88, 61, 44, 66, 31, 53))
        paint(dome, [mint, jade, deep, ink], outline: deep)
        // Crown and curved scutes share a foreshortened seam.
        paint(path(52, 31, (54, 28, 59, 24, 64, 24), (70, 25, 73, 28, 76, 31),
                   (76, 36, 74, 40, 72, 43), (67, 46, 63, 47, 58, 47),
                   (53, 44, 52, 37, 52, 31)), [lime, jade, deep], outline: mint)
        paint(path(77, 32, (82, 32, 85, 34, 87, 37), (90, 41, 91, 45, 91, 49),
                   (89, 51, 85, 52, 81, 53), (78, 50, 76, 46, 74, 43),
                   (75, 39, 76, 36, 77, 32)), [jade, deep, ink], outline: mint.opacity(0.75))
        paint(path(58, 49, (63, 49, 69, 47, 72, 45), (75, 48, 77, 52, 78, 55),
                   (73, 57, 62, 58, 57, 57), (57, 55, 57, 51, 58, 49)),
              [jade, deep], outline: mint.opacity(0.6))
        line(path(43, 28, (51, 19, 65, 18, 74, 23)), ivory.opacity(0.85), 1.6)
        line(path(58, 31, (60, 29, 63, 28, 65, 28)), .white.opacity(0.72), 1.4)
        paint(path(62, 42, (61, 37, 64, 34, 70, 32), (70, 38, 67, 41, 62, 42)), [lime, mint])
        paint(path(32, 50, (51, 60, 80, 56, 92, 48), (96, 46, 98, 53, 94, 55),
                   (80, 65, 47, 67, 31, 56), (29, 54, 30, 51, 32, 50)),
              [ivory, gold, coral], outline: deep)
        line(path(55, 57, (71, 58, 87, 54, 93, 50)), ivory, 1.7)
    }

    private func nearFlipper() {
        if pose == .training || pose == .success {
            paint(path(49, 60, (61, 56, 88, 65, 92, 77), (94, 83, 59, 81, 49, 67),
                       (47, 65, 47, 62, 49, 60)), [lime, mint, jade, deep], outline: deep)
            line(path(63, 64, (70, 65, 76, 67, 80, 70)), ivory, 1.2)
        } else {
            paint(path(49, 59, (61, 54, 74, 72, 75, 82), (75, 90, 51, 81, 46, 69),
                       (44, 65, 46, 61, 49, 59)), [lime, mint, jade, deep], outline: deep)
            line(path(56, 61, (61, 62, 65, 66, 67, 70)), ivory, 1.3)
            spot(61, 73, 4, 3, deep.opacity(0.45))
            spot(66, 77, 2.5, 2, deep.opacity(0.45))
        }
    }

    private func face() {
        var head = self
        head.canvas.translateBy(x: 33, y: pose == .recovery ? 52 : 46)
        head.canvas.rotate(by: .degrees(tilt))
        head.canvas.translateBy(x: -33, y: -46)
        head.features()
    }

    private var tilt: Double {
        switch pose {
        case .thoughtful: return -10
        case .wave: return 8
        case .training: return 12
        case .success: return 14
        case .recovery: return -7
        default: return 0
        }
    }

    private func features() {
        let head = path(10, 47, (10, 17, 56, 16, 57, 45), (59, 61, 47, 68, 31, 68),
                        (17, 68, 7, 61, 10, 47))
        paint(head, [lime, mint, jade], outline: deep)
        paint(path(11, 54, (21, 46, 43, 48, 54, 56), (51, 70, 15, 72, 11, 54)),
              [lime, ivory, gold])
        line(path(15, 38, (19, 30, 28, 27, 35, 28)), ivory.opacity(0.82), 1.6)
        spot(30, 33, 3.5, 2.5, jade.opacity(0.6))
        spot(35, 31, 2.5, 2, jade.opacity(0.6))
        spot(13, 52, 8, 4, coral.opacity(0.62))
        spot(41, 52, 9, 4, coral.opacity(0.62))
        for x: CGFloat in [20, 41] {
            if pose == .recovery {
                line(path(x - 4, 46, (x - 2, 50, x + 2, 50, x + 4, 46)), ink, 2)
            } else if pose == .success || (pose == .progress && x > 30) {
                line(path(x - 4, 48, (x - 2, 43, x + 2, 43, x + 4, 48)), ink, 2)
            } else {
                spot(x - 4.8, 40, 10, 12, ivory)
                paint(oval(x - 4.4, 40.4, 8.6, 10.8), [ink, .black, deep])
                spot(x - 2.8, 41.6, 3.4, 3.4, .white)
                spot(x + 1.3, 46.5, 1.7, 1.7, mint)
            }
        }
        if pose == .success || pose == .wave {
            paint(path(25, 55, (29, 56, 32, 56, 36, 55), (35, 64, 26, 64, 25, 55)),
                  [ink, ink, coral], outline: ink)
            spot(28, 59, 5, 2.5, coral)
        } else {
            line(path(26, 56, (28, 59, 33, 59, 35, 56)), ink, 1.65)
        }
        accessories()
    }

    private func accessories() {
        switch pose {
        case .thoughtful:
            for x: CGFloat in [20, 41] {
                line(oval(x - 9, 37, 18, 17), deep, 1.8)
                line(oval(x - 9, 37, 18, 17), gold, 0.7)
            }
            line(path(29, 45, (30, 44, 31, 44, 32, 45)), deep, 1.8)
        case .training:
            line(path(12, 36, (22, 30, 43, 30, 54, 36)), coral, 5)
            line(path(12, 35, (22, 29, 43, 29, 54, 35)), ivory, 1)
        case .nutrition:
            paint(path(32, 26, (29, 16, 38, 11, 48, 10), (46, 21, 41, 25, 32, 26)),
                  [lime, jade, deep], outline: deep)
            paint(path(32, 26, (21, 27, 17, 20, 17, 16), (25, 15, 31, 19, 32, 26)),
                  [lime, jade], outline: deep)
        case .recovery:
            for x: CGFloat in [10, 23] {
                let y = 26 - x / 2
                line(path(x, y, (x, y, x + 6, y, x + 6, y), (x + 6, y, x, y + 6, x, y + 6),
                          (x, y + 6, x + 6, y + 6, x + 6, y + 6)), jade, 2)
            }
        default: break
        }
    }

    private func shield() {
        paint(path(71, 52, (76, 56, 80, 57, 85, 58), (85, 72, 82, 78, 71, 84),
                   (60, 78, 57, 72, 57, 58), (62, 57, 66, 56, 71, 52)), [jade, deep, ink], outline: gold)
        // A botanical crest, independent of any lock or consent state.
        spot(68.5, 60, 5, 5, ivory)
        paint(path(71, 75, (64, 75, 63, 71, 63, 66), (68, 66, 71, 69, 71, 75)), [ivory, gold])
        paint(path(71, 75, (78, 75, 79, 71, 79, 66), (74, 66, 71, 69, 71, 75)), [ivory, gold])
    }

    private func sparkle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
        paint(path(x, y - r, (x, y, x, y, x + r, y), (x, y, x, y, x, y + r),
                   (x, y, x, y, x - r, y), (x, y, x, y, x, y - r)), [gold, ivory, gold], outline: gold)
    }
}

struct NellMascotView: View {
    let pose: NellMascotPose
    var contentMode: ContentMode = .fit

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 100
            context.translateBy(x: (size.width - 100 * scale) / 2, y: (size.height - 100 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            TurtlePainter(canvas: context, pose: pose).draw()
        }
        .aspectRatio(1, contentMode: contentMode)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(NellBrand.mascotAccessibilityLabel), \(pose.rawValue) pose")
    }
}

#Preview("Nell • Shell studies") {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))]) {
        ForEach(NellMascotPose.allCases) { pose in
            NellPortrait(pose: pose, size: 110)
        }
    }
    .background(NellAtmosphere())
}
