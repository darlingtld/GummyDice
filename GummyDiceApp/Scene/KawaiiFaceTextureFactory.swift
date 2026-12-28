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
    private static var cachedWoodGrainTexture: TextureResource?

    /// Generates and caches a warm honey-maple / beechwood grain albedo texture with organic rings & fine pores.
    @MainActor
    static func makeWoodGrainTexture() throws -> TextureResource {
        if let cached = cachedWoodGrainTexture {
            return cached
        }
        let cgImage = renderWoodGrainCGImage(pixelSize: 512)
        let tex = try TextureResource(image: cgImage, withName: "maple_wood_grain", options: .init(semantic: .color))
        cachedWoodGrainTexture = tex
        return tex
    }

    static func renderWoodGrainCGImage(pixelSize: Int = 512) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: pixelSize * pixelSize * 4)
        let invSize = 1.0 / Double(pixelSize)

        // Smooth deterministic value-noise helper for organic wood-ring warp
        @inline(__always)
        func hash2D(_ ix: Int, _ iy: Int) -> Double {
            var n = ix &* 374761393 &+ iy &* 668265263
            n = (n ^ (n >> 13)) &* 1274126177
            return Double((n ^ (n >> 16)) & 0x7FFFFFFF) / Double(0x7FFFFFFF)
        }

        func smoothNoise(_ x: Double, _ y: Double) -> Double {
            let ix = Int(floor(x))
            let iy = Int(floor(y))
            let fx = x - Double(ix)
            let fy = y - Double(iy)
            let ux = fx * fx * (3.0 - 2.0 * fx)
            let uy = fy * fy * (3.0 - 2.0 * fy)
            let a = hash2D(ix, iy)
            let b = hash2D(ix + 1, iy)
            let c = hash2D(ix, iy + 1)
            let d = hash2D(ix + 1, iy + 1)
            return (a * (1 - ux) + b * ux) * (1 - uy) + (c * (1 - ux) + d * ux) * uy
        }

        // Base warm maple wood palette: creamy sapwood (#ECCBA2) -> honey heartwood (#D8A874) -> darker ring (#BA834E)
        for y in 0..<pixelSize {
            let v = Double(y) * invSize
            for x in 0..<pixelSize {
                let u = Double(x) * invSize

                // Multi-octave organic warp along longitudinal wood grain (Y axis)
                let warp = smoothNoise(u * 4.2, v * 2.4) * 1.4
                    + smoothNoise(u * 9.5, v * 5.0) * 0.45
                // Offset cathedral arch center for natural cut-plank look
                let dx = (u - 0.34) * 3.1
                let dy = (v - 0.52) * 0.85
                let ringDist = hypot(dx, dy) * 5.6 + warp

                // Asymmetric growth ring profile (soft earlywood, sharper thin latewood band)
                let ringPhase = ringDist - floor(ringDist)
                let ringBand = pow(sin(ringPhase * .pi), 3.2)

                // Fine vertical beechwood pore streaks
                let fineFiber = smoothNoise(u * 85.0, v * 11.0)
                let poreDarken = fineFiber > 0.76 ? (fineFiber - 0.76) * 0.42 : 0.0

                let grainMix = min(1.0, max(0.0, ringBand * 0.62 + poreDarken + smoothNoise(u * 2.5, v * 2.5) * 0.14))

                let r = 236.0 * (1.0 - grainMix) + 190.0 * grainMix
                let g = 201.0 * (1.0 - grainMix) + 137.0 * grainMix
                let b = 158.0 * (1.0 - grainMix) + 84.0 * grainMix

                let idx = (y * pixelSize + x) * 4
                pixels[idx]     = UInt8(min(255, max(0, Int(r))))
                pixels[idx + 1] = UInt8(min(255, max(0, Int(g))))
                pixels[idx + 2] = UInt8(min(255, max(0, Int(b))))
                pixels[idx + 3] = 255
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: &pixels,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: pixelSize * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return ctx.makeImage()!
    }

    @MainActor
    private static var faceTextureCache: [String: TextureResource] = [:]

    @MainActor
    static func makeTexture(face: Int, theme: DiceFlavorTheme) throws -> TextureResource {
        let key = "kawaii_face_\(theme.id)_\(face)"
        if let cached = faceTextureCache[key] {
            return cached
        }
        let cgImage = renderFaceCGImage(face: face, theme: theme)
        let tex = try TextureResource(image: cgImage, withName: key, options: .init(semantic: .color))
        faceTextureCache[key] = tex
        return tex
    }

    static func renderFaceCGImage(face: Int, theme: DiceFlavorTheme, pixelSize: Int = 512) -> CGImage {
        let size = CGSize(width: pixelSize, height: pixelSize)
        let renderer = UIGraphicsImageRenderer(size: size)
        let uiImage = renderer.image { ctx in
            let gc = ctx.cgContext
            let s = CGFloat(pixelSize)
            let mid = s * 0.5
            gc.clear(CGRect(origin: .zero, size: size))

            let isWood = theme.materialKind == .wood
            let primary = isWood ? theme.pipPrimaryColor.uiColor : theme.pipPrimaryColor.darker(by: 0.18).uiColor
            let accent = isWood ? theme.pipAccentColor.uiColor : theme.pipAccentColor.darker(by: 0.14).uiColor
            let halo = UIColor.white.withAlphaComponent(0.72)
            let blush = isWood
                ? UIColor(red: 0.88, green: 0.42, blue: 0.30, alpha: 0.42)
                : UIColor(red: 1.0, green: 0.25, blue: 0.48, alpha: 0.48)
            let shine = UIColor.white.withAlphaComponent(0.90)

            func drawPip(center: CGPoint, radius r: CGFloat, fill: UIColor) {
                if isWood {
                    // Carved recessed wooden dimple: sunlit bottom-right wood bevel + top-left inner shadow + satin lacquer fill
                    let rimR = r * 1.13
                    gc.setFillColor(UIColor(red: 1.0, green: 0.94, blue: 0.82, alpha: 0.62).cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - rimR + r * 0.05, y: center.y - rimR + r * 0.05, width: rimR * 2, height: rimR * 2))

                    gc.setFillColor(UIColor(red: 0.26, green: 0.13, blue: 0.04, alpha: 0.45).cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r * 1.06 - r * 0.03, y: center.y - r * 1.06 - r * 0.03, width: r * 2.12, height: r * 2.12))

                    gc.setFillColor(fill.cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))

                    // Soft warm satin wood-lacquer sheen crescent at bottom-right of the carved bowl
                    gc.setFillColor(UIColor(red: 1.0, green: 0.92, blue: 0.80, alpha: 0.26).cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x + r * 0.08, y: center.y + r * 0.12, width: r * 0.48, height: r * 0.34))
                } else {
                    let haloR = r * 1.14
                    gc.setFillColor(halo.cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - haloR, y: center.y - haloR, width: haloR * 2, height: haloR * 2))
                    gc.setFillColor(fill.cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                    gc.setFillColor(shine.cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r * 0.48, y: center.y - r * 0.48, width: r * 0.46, height: r * 0.46))
                }
            }

            if face == 1 {
                // Big center pip + adorable blush & cat mouth
                let dotR = s * 0.21
                let dotCenter = CGPoint(x: mid, y: s * 0.45)
                drawPip(center: dotCenter, radius: dotR, fill: accent)
                if !isWood {
                    gc.setFillColor(shine.cgColor)
                    gc.fillEllipse(in: CGRect(x: dotCenter.x - dotR * 0.10, y: dotCenter.y - dotR * 0.72, width: dotR * 0.18, height: dotR * 0.18))
                }

                // Rosy blush cheeks
                gc.setFillColor(blush.cgColor)
                gc.fillEllipse(in: CGRect(x: s * 0.17, y: s * 0.65, width: s * 0.17, height: s * 0.095))
                gc.fillEllipse(in: CGRect(x: s * 0.66, y: s * 0.65, width: s * 0.17, height: s * 0.095))

                // Soft kawaii cat mouth (pyrographed dark walnut on wood, berry accent on gummy)
                gc.setStrokeColor((isWood ? primary : accent).cgColor)
                gc.setLineWidth(s * 0.034)
                gc.setLineCap(.round)
                gc.addArc(center: CGPoint(x: mid - s * 0.04, y: s * 0.73), radius: s * 0.04, startAngle: 0, endAngle: .pi, clockwise: false)
                gc.strokePath()
                gc.addArc(center: CGPoint(x: mid + s * 0.04, y: s * 0.73), radius: s * 0.04, startAngle: 0, endAngle: .pi, clockwise: false)
                gc.strokePath()
            } else if face == 6 {
                // 6 crisp pips + golden/brass sparkle crown + happy smile & rosy cheeks
                let r = s * 0.096
                for (ux, vy) in pipLayouts[6] ?? [] {
                    let px = mid + ux * s * 0.54
                    let py = mid + vy * s * 0.54
                    drawPip(center: CGPoint(x: px, y: py), radius: r, fill: isWood ? primary : accent)
                }

                // Cute rosy cheeks & happy smile in the center
                gc.setFillColor(blush.cgColor)
                gc.fillEllipse(in: CGRect(x: s * 0.31, y: s * 0.50, width: s * 0.115, height: s * 0.07))
                gc.fillEllipse(in: CGRect(x: s * 0.575, y: s * 0.50, width: s * 0.115, height: s * 0.07))

                gc.setStrokeColor((isWood ? primary : accent).cgColor)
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
                    drawPip(center: CGPoint(x: px, y: py), radius: r, fill: dotColor)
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
