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

            let primary = theme.pipPrimaryColor.uiColor
            let accent = theme.pipAccentColor.uiColor
            let blush = UIColor(red: 1.0, green: 0.28, blue: 0.52, alpha: 0.54)
            let shine = UIColor.white.withAlphaComponent(0.86)

            if face == 1 {
                // Big glossy candy center dot + adorable blush & cat mouth
                let dotR = s * 0.195
                let dotCenter = CGPoint(x: mid, y: s * 0.45)
                gc.setFillColor(accent.cgColor)
                gc.fillEllipse(in: CGRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR, width: dotR * 2, height: dotR * 2))

                // Glossy double highlight
                gc.setFillColor(shine.cgColor)
                gc.fillEllipse(in: CGRect(x: dotCenter.x - dotR * 0.52, y: dotCenter.y - dotR * 0.52, width: dotR * 0.46, height: dotR * 0.46))
                gc.fillEllipse(in: CGRect(x: dotCenter.x - dotR * 0.12, y: dotCenter.y - dotR * 0.72, width: dotR * 0.20, height: dotR * 0.20))

                // Rosy blush cheeks
                gc.setFillColor(blush.cgColor)
                gc.fillEllipse(in: CGRect(x: s * 0.17, y: s * 0.64, width: s * 0.17, height: s * 0.095))
                gc.fillEllipse(in: CGRect(x: s * 0.66, y: s * 0.64, width: s * 0.17, height: s * 0.095))

                // Soft kawaii cat mouth (w)
                gc.setStrokeColor(accent.cgColor)
                gc.setLineWidth(s * 0.032)
                gc.setLineCap(.round)
                gc.addArc(center: CGPoint(x: mid - s * 0.04, y: s * 0.72), radius: s * 0.04, startAngle: 0, endAngle: .pi, clockwise: false)
                gc.strokePath()
                gc.addArc(center: CGPoint(x: mid + s * 0.04, y: s * 0.72), radius: s * 0.04, startAngle: 0, endAngle: .pi, clockwise: false)
                gc.strokePath()
            } else if face == 6 {
                // 6 glossy accent pips + golden sparkle crown + happy smile & rosy cheeks
                let r = s * 0.088
                for (ux, vy) in pipLayouts[6] ?? [] {
                    let px = mid + ux * s * 0.53
                    let py = mid + vy * s * 0.53
                    gc.setFillColor(accent.cgColor)
                    gc.fillEllipse(in: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2))
                    gc.setFillColor(shine.cgColor)
                    gc.fillEllipse(in: CGRect(x: px - r * 0.48, y: py - r * 0.48, width: r * 0.54, height: r * 0.54))
                }

                // Cute rosy cheeks & happy smile in the center
                gc.setFillColor(blush.cgColor)
                gc.fillEllipse(in: CGRect(x: s * 0.32, y: s * 0.50, width: s * 0.115, height: s * 0.07))
                gc.fillEllipse(in: CGRect(x: s * 0.565, y: s * 0.50, width: s * 0.115, height: s * 0.07))

                gc.setStrokeColor(accent.cgColor)
                gc.setLineWidth(s * 0.028)
                gc.setLineCap(.round)
                gc.addArc(center: CGPoint(x: mid, y: s * 0.50), radius: s * 0.058, startAngle: 0.18 * .pi, endAngle: 0.82 * .pi, clockwise: false)
                gc.strokePath()

                // Golden 4-point crown sparkle at top center
                let star = UIBezierPath()
                let cy = s * 0.215
                let outer = s * 0.082
                let inner = s * 0.028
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
                // Faces 2..5: chubby glossy candy dots (face 4 uses warm accent color)
                let dotColor = (face == 4) ? accent : primary
                let r = s * 0.098
                for (ux, vy) in pipLayouts[face] ?? [] {
                    let px = mid + ux * s * 0.52
                    let py = mid + vy * s * 0.52
                    gc.setFillColor(dotColor.cgColor)
                    gc.fillEllipse(in: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2))
                    gc.setFillColor(shine.cgColor)
                    gc.fillEllipse(in: CGRect(x: px - r * 0.48, y: py - r * 0.48, width: r * 0.54, height: r * 0.54))
                }
                if face == 3 || face == 5 {
                    gc.setFillColor(blush.cgColor)
                    gc.fillEllipse(in: CGRect(x: s * 0.14, y: s * 0.465, width: s * 0.11, height: s * 0.064))
                    gc.fillEllipse(in: CGRect(x: s * 0.75, y: s * 0.465, width: s * 0.11, height: s * 0.064))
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
}
