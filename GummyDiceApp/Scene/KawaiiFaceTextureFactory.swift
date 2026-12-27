import CoreGraphics
import GummyDiceEngine
import RealityKit
import UIKit

/// Generates crisp 512x512 Kawaii Face Pips textures for all 6 faces of a gummy die.
enum KawaiiFaceTextureFactory {
    private static let pipLayouts: [Int: [(CGFloat, CGFloat)]] = [
        1: [(0, 0)],
        2: [(-0.48, -0.48), (0.48, 0.48)],
        3: [(-0.50, -0.50), (0, 0), (0.50, 0.50)],
        4: [(-0.48, -0.48), (0.48, -0.48), (-0.48, 0.48), (0.48, 0.48)],
        5: [(-0.48, -0.48), (0.48, -0.48), (0, 0), (-0.48, 0.48), (0.48, 0.48)],
        6: [(-0.48, -0.50), (0.48, -0.50), (-0.48, 0), (0.48, 0), (-0.48, 0.50), (0.48, 0.50)],
    ]

    @MainActor
    static func makeTexture(face: Int, theme: DiceFlavorTheme) throws -> TextureResource {
        let cgImage = renderFaceCGImage(face: face, theme: theme)
        return try TextureResource(image: cgImage, withName: "kawaii_face_\(theme.id)_\(face)", options: .init(semantic: .color))
    }

    static func renderFaceCGImage(face: Int, theme: DiceFlavorTheme, pixelSize: Int = 512) -> CGImage {
        let size = CGSize(width: pixelSize, height: pixelSize)
        let renderer = UIGraphicsImageRenderer(size: size)
        let uiImage = renderer.image { ctx in
            let gc = ctx.cgContext
            let s = CGFloat(pixelSize)
            let mid = s * 0.5
            gc.clear(CGRect(origin: .zero, size: size))

            let primary = theme.pipPrimaryColor.darker(by: 0.18).uiColor
            let accent = theme.pipAccentColor.darker(by: 0.14).uiColor
            let halo = UIColor.white.withAlphaComponent(0.72)
            let blush = UIColor(red: 1.0, green: 0.25, blue: 0.48, alpha: 0.48)
            let shine = UIColor.white.withAlphaComponent(0.90)

            func drawCandyPip(center: CGPoint, radius r: CGFloat, fill: UIColor) {
                let haloR = r * 1.14
                gc.setFillColor(halo.cgColor)
                gc.fillEllipse(in: CGRect(x: center.x - haloR, y: center.y - haloR, width: haloR * 2, height: haloR * 2))
                gc.setFillColor(fill.cgColor)
                gc.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                gc.setFillColor(shine.cgColor)
                gc.fillEllipse(in: CGRect(x: center.x - r * 0.48, y: center.y - r * 0.48, width: r * 0.46, height: r * 0.46))
            }

            if face == 1 {
                // Big glossy candy center dot + adorable blush & cat mouth
                let dotR = s * 0.21
                let dotCenter = CGPoint(x: mid, y: s * 0.45)
                drawCandyPip(center: dotCenter, radius: dotR, fill: accent)
                gc.setFillColor(shine.cgColor)
                gc.fillEllipse(in: CGRect(x: dotCenter.x - dotR * 0.10, y: dotCenter.y - dotR * 0.72, width: dotR * 0.18, height: dotR * 0.18))

                // Rosy blush cheeks
                gc.setFillColor(blush.cgColor)
                gc.fillEllipse(in: CGRect(x: s * 0.17, y: s * 0.65, width: s * 0.17, height: s * 0.095))
                gc.fillEllipse(in: CGRect(x: s * 0.66, y: s * 0.65, width: s * 0.17, height: s * 0.095))

                // Soft kawaii cat mouth (w)
                gc.setStrokeColor(accent.cgColor)
                gc.setLineWidth(s * 0.034)
                gc.setLineCap(.round)
                gc.addArc(center: CGPoint(x: mid - s * 0.04, y: s * 0.73), radius: s * 0.04, startAngle: 0, endAngle: .pi, clockwise: false)
                gc.strokePath()
                gc.addArc(center: CGPoint(x: mid + s * 0.04, y: s * 0.73), radius: s * 0.04, startAngle: 0, endAngle: .pi, clockwise: false)
                gc.strokePath()
            } else if face == 6 {
                // 6 crisp glossy pips + golden sparkle crown + happy smile & rosy cheeks
                let r = s * 0.096
                for (ux, vy) in pipLayouts[6] ?? [] {
                    let px = mid + ux * s * 0.54
                    let py = mid + vy * s * 0.54
                    drawCandyPip(center: CGPoint(x: px, y: py), radius: r, fill: accent)
                }

                // Cute rosy cheeks & happy smile in the center
                gc.setFillColor(blush.cgColor)
                gc.fillEllipse(in: CGRect(x: s * 0.31, y: s * 0.50, width: s * 0.115, height: s * 0.07))
                gc.fillEllipse(in: CGRect(x: s * 0.575, y: s * 0.50, width: s * 0.115, height: s * 0.07))

                gc.setStrokeColor(accent.cgColor)
                gc.setLineWidth(s * 0.030)
                gc.setLineCap(.round)
                gc.addArc(center: CGPoint(x: mid, y: s * 0.50), radius: s * 0.058, startAngle: 0.18 * .pi, endAngle: 0.82 * .pi, clockwise: false)
                gc.strokePath()

                // Golden 4-point crown sparkle at top center
                let star = UIBezierPath()
                let cy = s * 0.215
                let outer = s * 0.086
                let inner = s * 0.030
                star.move(to: CGPoint(x: mid, y: cy - outer))
                star.addLine(to: CGPoint(x: mid + inner, y: cy - inner))
                star.addLine(to: CGPoint(x: mid + outer, y: cy))
                star.addLine(to: CGPoint(x: mid + inner, y: cy + inner))
                star.addLine(to: CGPoint(x: mid, y: cy + outer))
                star.addLine(to: CGPoint(x: mid - inner, y: cy + inner))
                star.addLine(to: CGPoint(x: mid - outer, y: cy))
                star.addLine(to: CGPoint(x: mid - inner, y: cy - inner))
                star.close()
                gc.setFillColor(UIColor(red: 1.0, green: 0.78, blue: 0.08, alpha: 1.0).cgColor)
                gc.addPath(star.cgPath)
                gc.fillPath()
            } else {
                // Faces 2..5: chubby glossy high-contrast candy dots
                let dotColor = (face == 4) ? accent : primary
                let r = s * 0.106
                for (ux, vy) in pipLayouts[face] ?? [] {
                    let px = mid + ux * s * 0.53
                    let py = mid + vy * s * 0.53
                    drawCandyPip(center: CGPoint(x: px, y: py), radius: r, fill: dotColor)
                }
                if face == 3 || face == 5 {
                    gc.setFillColor(blush.cgColor)
                    gc.fillEllipse(in: CGRect(x: s * 0.13, y: s * 0.465, width: s * 0.11, height: s * 0.064))
                    gc.fillEllipse(in: CGRect(x: s * 0.76, y: s * 0.465, width: s * 0.11, height: s * 0.064))
                }
            }
        }
        return uiImage.cgImage!
    }
}

extension RGBColor {
    var uiColor: UIColor {
        UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }

    func darker(by factor: Double) -> RGBColor {
        let keep = max(0, min(1, 1.0 - factor))
        return RGBColor(r: r * keep, g: g * keep, b: b * keep)
    }
}
