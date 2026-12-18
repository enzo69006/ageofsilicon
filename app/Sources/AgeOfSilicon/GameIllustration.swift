import SwiftUI

/// Illustration maison d'un jeu (ciel, soleil, collines et un monument), dessinée par l'app.
/// Sert quand le moteur n'a pas d'écran-titre à extraire des fichiers du jeu
/// (jeu pas encore installé, ou covers.sh qui ne sait pas encore le faire).
struct GameIllustration: View {
    let id: String

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let pal = Palette.of(id)
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
            // monument : unités en hauteur, centré à 62 % de la largeur (pas de déformation)
            let cx = max(w * 0.5, min(w * 0.62, w - 0.55 * h))
            func q(_ dx: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: cx + dx * h, y: y * h) }
            func rect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> Path {
                Path(CGRect(x: cx + x0 * h, y: y0 * h, width: (x1 - x0) * h, height: (y1 - y0) * h))
            }
            func poly(_ pts: [CGPoint]) -> Path {
                var path = Path(); path.addLines(pts); path.closeSubpath(); return path
            }

            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(pal.sky))
            let r = h * 0.2
            ctx.fill(Path(ellipseIn: CGRect(x: cx + 0.12 * h - r, y: 0.36 * h - r, width: 2 * r, height: 2 * r)),
                     with: .color(pal.sun))

            var far = Path()
            far.move(to: p(0, 0.70))
            far.addQuadCurve(to: p(0.5, 0.68), control: p(0.25, 0.60))
            far.addQuadCurve(to: p(1, 0.66), control: p(0.75, 0.74))
            far.addLine(to: p(1, 1)); far.addLine(to: p(0, 1)); far.closeSubpath()
            ctx.fill(far, with: .color(pal.far))

            var monument = Path()
            var light: Path?   // parties claires (voiles)
            switch id {
            case "aoe1":
                monument.addPath(poly([q(-0.42, 0.80), q(0, 0.34), q(0.42, 0.80)]))
                monument.addPath(poly([q(0.28, 0.80), q(0.52, 0.54), q(0.76, 0.80)]))
            case "aoe1-ror":
                monument.addPath(rect(-0.48, 0.72, 0.48, 0.80))
                for i in 0..<6 {
                    let x = -0.40 + CGFloat(i) * 0.148
                    monument.addPath(rect(x, 0.47, x + 0.06, 0.72))
                }
                monument.addPath(rect(-0.46, 0.41, 0.46, 0.47))
                monument.addPath(poly([q(-0.48, 0.41), q(0, 0.29), q(0.48, 0.41)]))
            case "aoe2":
                monument.addPath(rect(-0.40, 0.54, 0.40, 0.80))
                monument.addPath(rect(-0.52, 0.42, -0.32, 0.80))
                monument.addPath(rect(0.32, 0.42, 0.52, 0.80))
                monument.addPath(rect(-0.13, 0.32, 0.13, 0.54))
                for (x0, x1, top) in [(-0.40, 0.40, 0.54), (-0.52, -0.32, 0.42), (0.32, 0.52, 0.42), (-0.13, 0.13, 0.32)] as [(CGFloat, CGFloat, CGFloat)] {
                    var x = x0
                    while x + 0.035 <= x1 + 0.001 {
                        monument.addPath(rect(x, top - 0.035, x + 0.035, top))
                        x += 0.07
                    }
                }
                monument.addPath(rect(-0.006, 0.16, 0.006, 0.30))
                monument.addPath(poly([q(0.006, 0.16), q(0.11, 0.19), q(0.006, 0.22)]))
            default: // aoe2-tc et le reste : un navire
                monument.addPath(poly([q(-0.48, 0.64), q(0.48, 0.64), q(0.34, 0.76), q(-0.34, 0.76)]))
                monument.addPath(rect(-0.14, 0.22, -0.12, 0.64))
                monument.addPath(rect(0.15, 0.28, 0.17, 0.64))
                var sails = Path()
                sails.addPath(poly([q(-0.28, 0.27), q(0.02, 0.27), q(0.04, 0.58), q(-0.30, 0.58)]))
                sails.addPath(poly([q(0.04, 0.33), q(0.29, 0.33), q(0.31, 0.60), q(0.03, 0.60)]))
                light = sails
            }
            ctx.fill(monument, with: .color(pal.near))
            if let light { ctx.fill(light, with: .color(pal.sun.opacity(0.9))) }

            var near = Path()
            near.move(to: p(0, 0.80))
            near.addQuadCurve(to: p(0.6, 0.79), control: p(0.3, 0.74))
            near.addQuadCurve(to: p(1, 0.77), control: p(0.8, 0.83))
            near.addLine(to: p(1, 1)); near.addLine(to: p(0, 1)); near.closeSubpath()
            ctx.fill(near, with: .color(pal.near))
        }
    }

    private struct Palette {
        let sky, sun, far, near: Color

        static func of(_ id: String) -> Palette {
            switch id {
            case "aoe1": return Palette(sky: .hex(0xC98A45), sun: .hex(0xFFE2A3), far: .hex(0x8A5326), near: .hex(0x3A2210))
            case "aoe1-ror": return Palette(sky: .hex(0xA8443A), sun: .hex(0xFFC58A), far: .hex(0x6B2219), near: .hex(0x2A0B08))
            case "aoe2": return Palette(sky: .hex(0x3F5F97), sun: .hex(0xD7E3FF), far: .hex(0x22365C), near: .hex(0x0C1428))
            case "aoe2-tc": return Palette(sky: .hex(0x2F7D70), sun: .hex(0xD4FFF2), far: .hex(0x18473F), near: .hex(0x071A17))
            default: return Palette(sky: .hex(0x55555A), sun: .hex(0xDDDDDD), far: .hex(0x333336), near: .hex(0x18181A))
            }
        }
    }
}

private extension Color {
    static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
