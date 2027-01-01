import CoreGraphics
import GummyDiceEngine
import RealityKit
import UIKit

/// Generates crisp 512x512 pip, numeral, coin, and decision textures for every material style and die kind.
enum KawaiiFaceTextureFactory {
    enum FaceStyle {
        case kawaii
        case carved
        case porcelain
        case frosted
        case enamel

        init(materialKind: DiceMaterialKind) {
            switch materialKind {
            case .gummy: self = .kawaii
            case .wood: self = .carved
            case .porcelain: self = .porcelain
            case .glass: self = .frosted
            case .metal: self = .enamel
            }
        }
    }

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
        let style = FaceStyle(materialKind: theme.materialKind)
        let uiImage = renderer.image { ctx in
            let gc = ctx.cgContext
            let s = CGFloat(pixelSize)
            let mid = s * 0.5
            gc.clear(CGRect(origin: .zero, size: size))

            let isWood = style == .carved
            let isKawaiiOrCarved = (style == .kawaii || style == .carved)
            let primary = style == .kawaii ? theme.pipPrimaryColor.darker(by: 0.18).uiColor : theme.pipPrimaryColor.uiColor
            let accent = style == .kawaii ? theme.pipAccentColor.darker(by: 0.14).uiColor : theme.pipAccentColor.uiColor
            let halo = UIColor.white.withAlphaComponent(0.72)
            let blush = isWood
                ? UIColor(red: 0.88, green: 0.42, blue: 0.30, alpha: 0.42)
                : UIColor(red: 1.0, green: 0.25, blue: 0.48, alpha: 0.48)
            let shine = UIColor.white.withAlphaComponent(0.90)

            func drawPip(center: CGPoint, radius r: CGFloat, fill: UIColor) {
                switch style {
                case .carved:
                    // Carved recessed wooden dimple: sunlit bottom-right wood bevel + top-left inner shadow + satin lacquer fill
                    let rimR = r * 1.13
                    gc.setFillColor(UIColor(red: 1.0, green: 0.94, blue: 0.82, alpha: 0.62).cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - rimR + r * 0.05, y: center.y - rimR + r * 0.05, width: rimR * 2, height: rimR * 2))

                    gc.setFillColor(UIColor(red: 0.26, green: 0.13, blue: 0.04, alpha: 0.45).cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r * 1.06 - r * 0.03, y: center.y - r * 1.06 - r * 0.03, width: r * 2.12, height: r * 2.12))

                    gc.setFillColor(fill.cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))

                    gc.setFillColor(UIColor(red: 1.0, green: 0.92, blue: 0.80, alpha: 0.26).cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x + r * 0.08, y: center.y + r * 0.12, width: r * 0.48, height: r * 0.34))

                case .kawaii:
                    let haloR = r * 1.14
                    gc.setFillColor(halo.cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - haloR, y: center.y - haloR, width: haloR * 2, height: haloR * 2))
                    gc.setFillColor(fill.cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                    gc.setFillColor(shine.cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r * 0.48, y: center.y - r * 0.48, width: r * 0.46, height: r * 0.46))

                case .porcelain:
                    // Glazed bone-china dot with darker recessed inner ring and porcelain highlight
                    gc.setFillColor(fill.cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                    gc.setStrokeColor(UIColor.black.withAlphaComponent(0.22).cgColor)
                    gc.setLineWidth(max(2.0, r * 0.13))
                    let innerR = r * 0.82
                    gc.strokeEllipse(in: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))
                    gc.setFillColor(UIColor.white.withAlphaComponent(0.55).cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r * 0.44, y: center.y - r * 0.46, width: r * 0.38, height: r * 0.28))

                case .frosted:
                    // Etched white crystal dimple with accent rim ring
                    gc.setFillColor(UIColor.white.withAlphaComponent(0.92).cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                    gc.setStrokeColor(accent.withAlphaComponent(0.85).cgColor)
                    gc.setLineWidth(max(2.0, s * 0.008))
                    gc.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))

                case .enamel:
                    // Recessed enamel pip framed by a gold brass rim ring (#F3D27A)
                    let rimR = r * 1.12
                    gc.setFillColor(RGBColor(hex: 0xF3D27A).uiColor.cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - rimR, y: center.y - rimR, width: rimR * 2, height: rimR * 2))
                    gc.setFillColor(fill.cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                    gc.setFillColor(UIColor.white.withAlphaComponent(0.22).cgColor)
                    gc.fillEllipse(in: CGRect(x: center.x - r * 0.42, y: center.y - r * 0.45, width: r * 0.38, height: r * 0.26))
                }
            }

            if !isKawaiiOrCarved {
                let dotColor: UIColor
                switch style {
                case .porcelain:
                    dotColor = (face == 1 || face == 4) ? accent : primary
                case .frosted:
                    dotColor = UIColor.white.withAlphaComponent(0.92)
                case .enamel:
                    dotColor = (face == 1) ? accent : primary
                default:
                    dotColor = primary
                }

                if face == 1 {
                    let dotR = (style == .porcelain) ? s * 0.19 : s * 0.175
                    drawPip(center: CGPoint(x: mid, y: mid), radius: dotR, fill: dotColor)
                } else {
                    let r = (face == 6) ? s * 0.098 : s * 0.106
                    for (ux, vy) in pipLayouts[face] ?? [] {
                        let px = mid + ux * s * 0.54
                        let py = mid + vy * s * 0.54
                        drawPip(center: CGPoint(x: px, y: py), radius: r, fill: dotColor)
                    }
                }
                return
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

    /// Generates and caches a 512x512 face label texture for decision D6, coin D2, and D4/D8/D12/D20 numerals.
    @MainActor
    static func makeLabelTexture(
        key: String,
        text: String,
        cornerTexts: [String] = [],
        polygon2D: [CGPoint] = [],
        kind: DieKind,
        theme: DiceFlavorTheme,
        isTopHighlighted: Bool = false
    ) throws -> TextureResource {
        if let cached = faceTextureCache[key] {
            return cached
        }
        let cgImage = renderLabelCGImage(
            text: text,
            cornerTexts: cornerTexts,
            polygon2D: polygon2D,
            kind: kind,
            theme: theme,
            isTopHighlighted: isTopHighlighted
        )
        let tex = try TextureResource(image: cgImage, withName: key, options: .init(semantic: .color))
        faceTextureCache[key] = tex
        return tex
    }

    static func renderLabelCGImage(
        text: String,
        cornerTexts: [String] = [],
        polygon2D: [CGPoint] = [],
        kind: DieKind,
        theme: DiceFlavorTheme,
        isTopHighlighted: Bool = false,
        pixelSize: Int = 512
    ) -> CGImage {
        let size = CGSize(width: pixelSize, height: pixelSize)
        let renderer = UIGraphicsImageRenderer(size: size)
        let style = FaceStyle(materialKind: theme.materialKind)
        let isPolyhedron = (kind == .d4 || kind == .d8 || kind == .d12 || kind == .d20)

        let textColor: UIColor
        let strokeColor: UIColor?
        let strokeWidth: CGFloat
        switch style {
        case .kawaii:
            textColor = theme.pipAccentColor.darker(by: isPolyhedron ? 0.40 : 0.22).uiColor
            strokeColor = UIColor.white.withAlphaComponent(0.92)
            strokeWidth = isPolyhedron ? 8.5 : 5.5
        case .frosted:
            // Deep sapphire fill + crisp icy-white halo stays legible on translucent blue glass in both Light and Dark mode
            textColor = RGBColor(hex: 0x0B3B6E).uiColor
            strokeColor = UIColor.white.withAlphaComponent(0.96)
            strokeWidth = isPolyhedron ? 9.5 : 7.0
        case .enamel:
            // Bright champagne-ivory inlay + dark espresso recessed outline pops against dark metallic brass
            textColor = RGBColor(hex: 0xFFF4D4).uiColor
            strokeColor = RGBColor(hex: 0x1E1208).uiColor.withAlphaComponent(0.94)
            strokeWidth = isPolyhedron ? 9.5 : 7.0
        case .carved:
            textColor = RGBColor(hex: 0x331B0B).uiColor
            strokeColor = RGBColor(hex: 0xFFF4E0).uiColor.withAlphaComponent(0.58)
            strokeWidth = isPolyhedron ? 6.5 : 4.5
        case .porcelain:
            textColor = RGBColor(hex: 0x142A4A).uiColor
            strokeColor = isTopHighlighted ? UIColor.white.withAlphaComponent(0.80) : nil
            strokeWidth = 5.0
        }

        func makeFont(size fontSize: CGFloat) -> UIFont {
            let design: UIFontDescriptor.SystemDesign = (style == .kawaii || style == .frosted) ? .rounded : .serif
            let weight: UIFont.Weight = (style == .kawaii || style == .frosted) ? .heavy : .bold
            let base = UIFont.systemFont(ofSize: fontSize, weight: weight)
            if let desc = base.fontDescriptor.withDesign(design) {
                return UIFont(descriptor: desc, size: fontSize)
            }
            return base
        }

        func insetPolygonPath(_ pts: [CGPoint], center: CGPoint, scale: CGFloat) -> UIBezierPath? {
            guard pts.count >= 3 else { return nil }
            let path = UIBezierPath()
            for (idx, p) in pts.enumerated() {
                let q = CGPoint(
                    x: center.x + (p.x - center.x) * scale,
                    y: center.y + (p.y - center.y) * scale
                )
                if idx == 0 {
                    path.move(to: q)
                } else {
                    path.addLine(to: q)
                }
            }
            path.close()
            return path
        }

        func drawPolyhedronFacetChrome(in gc: CGContext, s: CGFloat, mid: CGFloat) {
            let center = CGPoint(x: mid, y: mid)
            guard let edgePath = insetPolygonPath(polygon2D, center: center, scale: 0.945) else { return }
            gc.saveGState()
            gc.setLineJoin(.round)
            gc.setLineCap(.round)

            if isTopHighlighted {
                // Luminous facet wash + double high-contrast rim unmistakably marks the winning flat top face
                if let fillPath = insetPolygonPath(polygon2D, center: center, scale: 0.935) {
                    let washColor: UIColor
                    switch style {
                    case .kawaii:
                        washColor = UIColor.white.withAlphaComponent(0.36)
                    case .frosted:
                        washColor = UIColor.white.withAlphaComponent(0.46)
                    case .enamel:
                        washColor = RGBColor(hex: 0xFFE9A8).uiColor.withAlphaComponent(0.28)
                    case .carved:
                        washColor = RGBColor(hex: 0xFFF8E6).uiColor.withAlphaComponent(0.34)
                    case .porcelain:
                        washColor = RGBColor(hex: 0xDCEBFF).uiColor.withAlphaComponent(0.42)
                    }
                    gc.setFillColor(washColor.cgColor)
                    gc.addPath(fillPath.cgPath)
                    gc.fillPath()
                }

                if let ringPath = insetPolygonPath(polygon2D, center: center, scale: 0.875) {
                    let outerRimColor: UIColor
                    let innerRimColor: UIColor
                    switch style {
                    case .kawaii:
                        outerRimColor = theme.pipAccentColor.darker(by: 0.18).uiColor.withAlphaComponent(0.85)
                        innerRimColor = UIColor.white.withAlphaComponent(0.96)
                    case .frosted:
                        outerRimColor = RGBColor(hex: 0x0B3B6E).uiColor.withAlphaComponent(0.85)
                        innerRimColor = UIColor.white.withAlphaComponent(0.98)
                    case .enamel:
                        outerRimColor = RGBColor(hex: 0x1E1208).uiColor.withAlphaComponent(0.85)
                        innerRimColor = RGBColor(hex: 0xFFF2C2).uiColor.withAlphaComponent(0.96)
                    case .carved:
                        outerRimColor = RGBColor(hex: 0xC83B2B).uiColor.withAlphaComponent(0.88)
                        innerRimColor = RGBColor(hex: 0xFFF6E0).uiColor.withAlphaComponent(0.92)
                    case .porcelain:
                        outerRimColor = theme.pipAccentColor.uiColor.withAlphaComponent(0.92)
                        innerRimColor = UIColor.white.withAlphaComponent(0.90)
                    }
                    gc.setStrokeColor(outerRimColor.cgColor)
                    gc.setLineWidth(s * 0.044)
                    gc.addPath(ringPath.cgPath)
                    gc.strokePath()

                    gc.setStrokeColor(innerRimColor.cgColor)
                    gc.setLineWidth(s * 0.022)
                    gc.addPath(ringPath.cgPath)
                    gc.strokePath()
                }
            } else {
                // Subtle facet outline keeps every triangle/pentagon edge readable on pastel gummy, porcelain, and glass
                let borderColor: UIColor
                switch style {
                case .kawaii:
                    borderColor = theme.pipAccentColor.darker(by: 0.25).uiColor.withAlphaComponent(0.30)
                case .frosted:
                    borderColor = RGBColor(hex: 0x0B3B6E).uiColor.withAlphaComponent(0.30)
                case .enamel:
                    borderColor = RGBColor(hex: 0xF7DFA0).uiColor.withAlphaComponent(0.40)
                case .carved:
                    borderColor = RGBColor(hex: 0x4A2C18).uiColor.withAlphaComponent(0.28)
                case .porcelain:
                    borderColor = RGBColor(hex: 0x1F3A5F).uiColor.withAlphaComponent(0.24)
                }
                gc.setStrokeColor(borderColor.cgColor)
                gc.setLineWidth(s * 0.014)
                gc.addPath(edgePath.cgPath)
                gc.strokePath()
            }
            gc.restoreGState()
        }

        func drawStyledText(_ string: String, font: UIFont, center: CGPoint, gc: CGContext) -> CGSize {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineSpacing = font.pointSize * 0.08
            let fillAttrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: paragraph,
            ]
            let measured = (string as NSString).size(withAttributes: fillAttrs)
            let rect = CGRect(
                x: center.x - measured.width * 0.5,
                y: center.y - measured.height * 0.5,
                width: measured.width,
                height: measured.height
            )
            if let sc = strokeColor {
                gc.saveGState()
                gc.setLineJoin(.round)
                let strokeAttrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .strokeColor: sc,
                    .strokeWidth: strokeWidth,
                    .paragraphStyle: paragraph,
                ]
                (string as NSString).draw(in: rect, withAttributes: strokeAttrs)
                gc.restoreGState()
            }
            (string as NSString).draw(in: rect, withAttributes: fillAttrs)
            return measured
        }

        let uiImage = renderer.image { ctx in
            let gc = ctx.cgContext
            let s = CGFloat(pixelSize)
            let mid = s * 0.5
            gc.clear(CGRect(origin: .zero, size: size))

            switch kind {
            case .d4:
                drawPolyhedronFacetChrome(in: gc, s: s, mid: mid)
                let font = makeFont(size: s * 0.21)
                for (idx, label) in cornerTexts.enumerated() where idx < polygon2D.count {
                    let corner = polygon2D[idx]
                    let px = mid + (corner.x - mid) * 0.58
                    let py = mid + (corner.y - mid) * 0.58
                    let angle = atan2(corner.y - mid, corner.x - mid) + .pi * 0.5
                    gc.saveGState()
                    gc.translateBy(x: px, y: py)
                    gc.rotate(by: angle)
                    _ = drawStyledText(label, font: font, center: .zero, gc: gc)
                    gc.restoreGState()
                }

            case .coin:
                let ringR = s * 0.44
                let accentStroke = (style == .frosted) ? UIColor.white.withAlphaComponent(0.88) : textColor.withAlphaComponent(0.80)
                gc.setStrokeColor(accentStroke.cgColor)
                gc.setLineWidth(s * 0.022)
                gc.strokeEllipse(in: CGRect(x: mid - ringR, y: mid - ringR, width: ringR * 2, height: ringR * 2))

                // Subtle inner decorative ring
                let innerR = s * 0.39
                gc.setLineWidth(s * 0.008)
                gc.setStrokeColor(accentStroke.withAlphaComponent(0.45).cgColor)
                gc.strokeEllipse(in: CGRect(x: mid - innerR, y: mid - innerR, width: innerR * 2, height: innerR * 2))

                if text == "正" {
                    // 8 short sun rays around the inner ring
                    gc.setStrokeColor(accentStroke.withAlphaComponent(0.75).cgColor)
                    gc.setLineWidth(s * 0.016)
                    gc.setLineCap(.round)
                    for i in 0..<8 {
                        let a = CGFloat(i) * (.pi / 4.0)
                        let r0 = s * 0.30
                        let r1 = s * 0.365
                        gc.move(to: CGPoint(x: mid + cos(a) * r0, y: mid + sin(a) * r0))
                        gc.addLine(to: CGPoint(x: mid + cos(a) * r1, y: mid + sin(a) * r1))
                    }
                    gc.strokePath()
                } else {
                    // Crescent emblem above the 反 glyph
                    let moonCenter = CGPoint(x: mid, y: s * 0.215)
                    let moonR = s * 0.068
                    let moonPath = UIBezierPath(arcCenter: moonCenter, radius: moonR, startAngle: 0, endAngle: .pi * 2, clockwise: true)
                    gc.saveGState()
                    gc.addPath(moonPath.cgPath)
                    gc.clip()
                    gc.setFillColor(accentStroke.withAlphaComponent(0.85).cgColor)
                    gc.fill(CGRect(x: moonCenter.x - moonR, y: moonCenter.y - moonR, width: moonR * 2, height: moonR * 2))
                    gc.setBlendMode(.clear)
                    gc.fillEllipse(in: CGRect(x: moonCenter.x - moonR * 0.55, y: moonCenter.y - moonR * 1.15, width: moonR * 1.85, height: moonR * 1.85))
                    gc.restoreGState()
                }

                let font = makeFont(size: s * 0.42)
                _ = drawStyledText(text, font: font, center: CGPoint(x: mid, y: mid + (text == "正" ? 0 : s * 0.05)), gc: gc)

            case .decision:
                let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let display: String
                if raw.isEmpty {
                    display = "?"
                } else if raw.count > 4 && !raw.contains("\n") {
                    let split = raw.index(raw.startIndex, offsetBy: (raw.count + 1) / 2)
                    display = "\(raw[..<split])\n\(raw[split...])"
                } else {
                    display = raw
                }
                var fontRatio: CGFloat = 0.30
                var chosenFont = makeFont(size: s * fontRatio)
                while fontRatio > 0.10 {
                    let candidate = makeFont(size: s * fontRatio)
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.alignment = .center
                    paragraph.lineSpacing = candidate.pointSize * 0.08
                    let sz = (display as NSString).size(withAttributes: [
                        .font: candidate,
                        .paragraphStyle: paragraph,
                    ])
                    chosenFont = candidate
                    if sz.width <= s * 0.84 && sz.height <= s * 0.78 {
                        break
                    }
                    fontRatio -= 0.01
                }
                _ = drawStyledText(display, font: chosenFont, center: CGPoint(x: mid, y: mid), gc: gc)

            case .d8, .d12, .d20, .pips:
                drawPolyhedronFacetChrome(in: gc, s: s, mid: mid)
                let isPentagon = (kind == .d12)
                let isTriangle = (kind == .d8 || kind == .d20)
                // Shift triangle numerals slightly toward the wider base so 2-digit D20 numbers sit larger and cleaner
                let centerY = isTriangle ? (mid + s * 0.032) : mid
                var fontRatio: CGFloat = isPentagon ? 0.42 : (isTopHighlighted ? 0.35 : 0.32)
                let maxWidth: CGFloat = isPentagon ? s * 0.62 : (isTopHighlighted ? s * 0.49 : s * 0.46)
                var chosenFont = makeFont(size: s * fontRatio)
                while fontRatio > 0.16 {
                    let candidate = makeFont(size: s * fontRatio)
                    let w = (text as NSString).size(withAttributes: [.font: candidate]).width
                    chosenFont = candidate
                    if w <= maxWidth {
                        break
                    }
                    fontRatio -= 0.01
                }
                let measured = drawStyledText(text, font: chosenFont, center: CGPoint(x: mid, y: centerY), gc: gc)

                if text == "6" || text == "9" {
                    let barW = measured.width * 0.52
                    let barH = s * 0.028
                    let barY = centerY + measured.height * 0.41
                    let barRect = CGRect(x: mid - barW * 0.5, y: barY, width: barW, height: barH)
                    let barPath = UIBezierPath(roundedRect: barRect, cornerRadius: barH * 0.5)
                    if let sc = strokeColor {
                        gc.setStrokeColor(sc.cgColor)
                        gc.setLineWidth(s * 0.014)
                        gc.addPath(barPath.cgPath)
                        gc.strokePath()
                    }
                    gc.setFillColor(textColor.cgColor)
                    gc.addPath(barPath.cgPath)
                    gc.fillPath()
                }
            }
        }
        return uiImage.cgImage!
    }

    /// Generates and caches a crisp 512x1024 traditional fortune-stick tablet texture for the 3D lottery shaker.
    @MainActor
    static func makeFortuneStickTexture(
        item: LotteryStickItem,
        theme: DiceFlavorTheme
    ) throws -> TextureResource {
        let key = "stick_\(theme.id)_\(item.subtitle)_\(item.title)"
        if let cached = faceTextureCache[key] {
            return cached
        }
        let cgImage = renderFortuneStickCGImage(item: item, theme: theme)
        let tex = try TextureResource(image: cgImage, withName: key, options: .init(semantic: .color))
        faceTextureCache[key] = tex
        return tex
    }

    static func renderFortuneStickCGImage(
        item: LotteryStickItem,
        theme: DiceFlavorTheme,
        width: Int = 512,
        height: Int = 1024
    ) -> CGImage {
        let size = CGSize(width: width, height: height)
        let renderer = UIGraphicsImageRenderer(size: size)
        let style = FaceStyle(materialKind: theme.materialKind)

        let cardBg: UIColor
        let borderColor: UIColor
        let capColor: UIColor
        let titleColor: UIColor
        let subtitleBg: UIColor
        let subtitleColor: UIColor
        let grainColor: UIColor

        switch style {
        case .kawaii:
            cardBg = RGBColor(hex: 0xFFFDF9).uiColor
            capColor = theme.pipAccentColor.uiColor
            borderColor = theme.pipAccentColor.uiColor.withAlphaComponent(0.70)
            titleColor = theme.pipAccentColor.darker(by: 0.42).uiColor
            subtitleBg = theme.shellColor.uiColor.withAlphaComponent(0.32)
            subtitleColor = theme.pipAccentColor.darker(by: 0.30).uiColor
            grainColor = theme.shellColor.uiColor.withAlphaComponent(0.10)
        case .carved:
            cardBg = RGBColor(hex: 0xF8EBD4).uiColor
            capColor = RGBColor(hex: 0xC83B2B).uiColor
            borderColor = RGBColor(hex: 0x8B5A2B).uiColor.withAlphaComponent(0.68)
            titleColor = RGBColor(hex: 0x2F190A).uiColor
            subtitleBg = RGBColor(hex: 0x8B5A2B).uiColor.withAlphaComponent(0.14)
            subtitleColor = RGBColor(hex: 0x5A3519).uiColor
            grainColor = RGBColor(hex: 0x8B5A2B).uiColor.withAlphaComponent(0.08)
        case .porcelain:
            cardBg = RGBColor(hex: 0xFCFBF7).uiColor
            capColor = RGBColor(hex: 0xC8102E).uiColor
            borderColor = RGBColor(hex: 0x1F3A5F).uiColor.withAlphaComponent(0.72)
            titleColor = RGBColor(hex: 0x132847).uiColor
            subtitleBg = RGBColor(hex: 0x1F3A5F).uiColor.withAlphaComponent(0.10)
            subtitleColor = RGBColor(hex: 0x1F3A5F).uiColor
            grainColor = RGBColor(hex: 0x1F3A5F).uiColor.withAlphaComponent(0.05)
        case .frosted:
            cardBg = RGBColor(hex: 0xF0F9FF).uiColor
            capColor = RGBColor(hex: 0x1662A0).uiColor
            borderColor = RGBColor(hex: 0x2B7FB8).uiColor.withAlphaComponent(0.75)
            titleColor = RGBColor(hex: 0x0A3563).uiColor
            subtitleBg = RGBColor(hex: 0x7CC8F2).uiColor.withAlphaComponent(0.28)
            subtitleColor = RGBColor(hex: 0x0E4B85).uiColor
            grainColor = RGBColor(hex: 0x2B7FB8).uiColor.withAlphaComponent(0.07)
        case .enamel:
            cardBg = RGBColor(hex: 0x24180D).uiColor
            capColor = RGBColor(hex: 0xC9983A).uiColor
            borderColor = RGBColor(hex: 0xE6C36E).uiColor.withAlphaComponent(0.85)
            titleColor = RGBColor(hex: 0xFFF4D4).uiColor
            subtitleBg = RGBColor(hex: 0xD4A64A).uiColor.withAlphaComponent(0.24)
            subtitleColor = RGBColor(hex: 0xF7DFA0).uiColor
            grainColor = RGBColor(hex: 0xE6C36E).uiColor.withAlphaComponent(0.08)
        }

        let uiImage = renderer.image { ctx in
            let gc = ctx.cgContext
            let w = CGFloat(width)
            let h = CGFloat(height)
            let outerRect = CGRect(x: 0, y: 0, width: w, height: h)

            // Base bamboo/material fortune-stick face
            gc.setFillColor(cardBg.cgColor)
            gc.fill(outerRect)

            // Subtle vertical bamboo-fiber lines
            gc.setStrokeColor(grainColor.cgColor)
            gc.setLineWidth(3)
            for i in 1..<14 {
                let x = w * CGFloat(i) / 14.0
                gc.move(to: CGPoint(x: x, y: h * 0.13))
                gc.addLine(to: CGPoint(x: x, y: h))
            }
            gc.strokePath()

            // Traditional colored lacquer top tip cap
            let capHeight = h * 0.135
            gc.setFillColor(capColor.cgColor)
            gc.fill(CGRect(x: 0, y: 0, width: w, height: capHeight))

            // Fine decorative gold/white hairline under top cap
            gc.setFillColor(UIColor.white.withAlphaComponent(0.55).cgColor)
            gc.fill(CGRect(x: w * 0.12, y: capHeight - 10, width: w * 0.76, height: 4))

            // Crisp inset fortune-tablet frame
            let frameRect = CGRect(x: w * 0.085, y: capHeight + h * 0.035, width: w * 0.83, height: h - capHeight - h * 0.075)
            let framePath = UIBezierPath(roundedRect: frameRect, cornerRadius: 28)
            gc.setStrokeColor(borderColor.cgColor)
            gc.setLineWidth(7)
            gc.addPath(framePath.cgPath)
            gc.strokePath()

            let innerFrameRect = frameRect.insetBy(dx: 12, dy: 12)
            let innerPath = UIBezierPath(roundedRect: innerFrameRect, cornerRadius: 20)
            gc.setStrokeColor(borderColor.withAlphaComponent(0.32).cgColor)
            gc.setLineWidth(2.5)
            gc.addPath(innerPath.cgPath)
            gc.strokePath()

            // Top category pill badge inside frame
            let design: UIFontDescriptor.SystemDesign = (style == .kawaii || style == .frosted) ? .rounded : .serif
            func makeFont(_ sz: CGFloat, weight: UIFont.Weight) -> UIFont {
                let base = UIFont.systemFont(ofSize: sz, weight: weight)
                if let desc = base.fontDescriptor.withDesign(design) {
                    return UIFont(descriptor: desc, size: sz)
                }
                return base
            }

            let subText = item.subtitle.isEmpty ? "幸运签" : item.subtitle
            let subFont = makeFont(34, weight: .semibold)
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: subFont,
                .foregroundColor: subtitleColor,
            ]
            let subSize = (subText as NSString).size(withAttributes: subAttrs)
            let pillW = min(innerFrameRect.width - 28, subSize.width + 44)
            let pillH: CGFloat = 56
            let pillRect = CGRect(
                x: (w - pillW) * 0.5,
                y: innerFrameRect.minY + 24,
                width: pillW,
                height: pillH
            )
            let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH * 0.5)
            gc.setFillColor(subtitleBg.cgColor)
            gc.addPath(pillPath.cgPath)
            gc.fillPath()
            (subText as NSString).draw(
                in: CGRect(
                    x: pillRect.midX - subSize.width * 0.5,
                    y: pillRect.midY - subSize.height * 0.5,
                    width: subSize.width,
                    height: subSize.height
                ),
                withAttributes: subAttrs
            )

            // Main dish/decision title area
            let contentTop = pillRect.maxY + 22
            let contentBottom = innerFrameRect.maxY - 56
            let contentHeight = max(120, contentBottom - contentTop)
            let contentWidth = innerFrameRect.width - 36
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)

            let hasLatinOrDigit = title.unicodeScalars.contains { scalar in
                scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar))
            }

            if !hasLatinOrDigit && title.count >= 2 && title.count <= 7 {
                // Authentic vertical temple fortune-stick typography (one crisp bold glyph per row)
                let chars = Array(title).map(String.init)
                let count = CGFloat(chars.count)
                let maxCharSize = min(116, (contentHeight / count) * 0.86, contentWidth * 0.82)
                let font = makeFont(maxCharSize, weight: .heavy)
                let step = min(maxCharSize * 1.12, contentHeight / count)
                let totalSpan = step * count
                let startY = contentTop + (contentHeight - totalSpan) * 0.5

                for (idx, ch) in chars.enumerated() {
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: titleColor,
                    ]
                    let sz = (ch as NSString).size(withAttributes: attrs)
                    let cy = startY + (CGFloat(idx) + 0.5) * step
                    let rect = CGRect(x: (w - sz.width) * 0.5, y: cy - sz.height * 0.5, width: sz.width, height: sz.height)
                    (ch as NSString).draw(in: rect, withAttributes: attrs)
                }
            } else {
                // Clean centered multi-line horizontal layout for longer titles or Latin/digit names
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                paragraph.lineBreakMode = .byWordWrapping
                paragraph.lineSpacing = 12

                var fontSize: CGFloat = 86
                var chosenFont = makeFont(fontSize, weight: .heavy)
                while fontSize > 34 {
                    let candidate = makeFont(fontSize, weight: .heavy)
                    let bounds = (title as NSString).boundingRect(
                        with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: [.font: candidate, .paragraphStyle: paragraph],
                        context: nil
                    )
                    chosenFont = candidate
                    if bounds.height <= contentHeight && bounds.width <= contentWidth {
                        break
                    }
                    fontSize -= 3
                }
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: chosenFont,
                    .foregroundColor: titleColor,
                    .paragraphStyle: paragraph,
                ]
                let bounds = (title as NSString).boundingRect(
                    with: CGSize(width: contentWidth, height: contentHeight),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attrs,
                    context: nil
                )
                let drawRect = CGRect(
                    x: (w - contentWidth) * 0.5,
                    y: contentTop + (contentHeight - bounds.height) * 0.5,
                    width: contentWidth,
                    height: bounds.height + 6
                )
                (title as NSString).draw(in: drawRect, withAttributes: attrs)
            }

            // Bottom decorative fortune diamond stamp
            let stampY = innerFrameRect.maxY - 28
            let stampR: CGFloat = 11
            let diamond = UIBezierPath()
            diamond.move(to: CGPoint(x: w * 0.5, y: stampY - stampR))
            diamond.addLine(to: CGPoint(x: w * 0.5 + stampR, y: stampY))
            diamond.addLine(to: CGPoint(x: w * 0.5, y: stampY + stampR))
            diamond.addLine(to: CGPoint(x: w * 0.5 - stampR, y: stampY))
            diamond.close()
            gc.setFillColor(capColor.withAlphaComponent(0.85).cgColor)
            gc.addPath(diamond.cgPath)
            gc.fillPath()
        }
        return uiImage.cgImage!
    }

    /// Generates and caches a crisp 512x512 circular emblem plaque for the front of the 3D fortune-stick shaker.
    @MainActor
    static func makeShakerEmblemTexture(
        glyph: String,
        theme: DiceFlavorTheme
    ) throws -> TextureResource {
        let key = "shaker_emblem_\(theme.id)_\(glyph)"
        if let cached = faceTextureCache[key] {
            return cached
        }
        let size = CGSize(width: 512, height: 512)
        let renderer = UIGraphicsImageRenderer(size: size)
        let style = FaceStyle(materialKind: theme.materialKind)

        let bgColor: UIColor
        let ringColor: UIColor
        let glyphColor: UIColor
        switch style {
        case .kawaii:
            bgColor = UIColor.white.withAlphaComponent(0.92)
            ringColor = theme.pipAccentColor.uiColor
            glyphColor = theme.pipAccentColor.darker(by: 0.30).uiColor
        case .carved:
            bgColor = RGBColor(hex: 0xF8EBD4).uiColor
            ringColor = RGBColor(hex: 0xC83B2B).uiColor
            glyphColor = RGBColor(hex: 0x331B0B).uiColor
        case .porcelain:
            bgColor = RGBColor(hex: 0xFCFBF7).uiColor
            ringColor = RGBColor(hex: 0xC8102E).uiColor
            glyphColor = RGBColor(hex: 0x142A4A).uiColor
        case .frosted:
            bgColor = RGBColor(hex: 0xEBF7FF).uiColor.withAlphaComponent(0.94)
            ringColor = RGBColor(hex: 0x1662A0).uiColor
            glyphColor = RGBColor(hex: 0x0B3B6E).uiColor
        case .enamel:
            bgColor = RGBColor(hex: 0x24180D).uiColor
            ringColor = RGBColor(hex: 0xF2D37D).uiColor
            glyphColor = RGBColor(hex: 0xFFF4D4).uiColor
        }

        let uiImage = renderer.image { ctx in
            let gc = ctx.cgContext
            gc.clear(CGRect(origin: .zero, size: size))
            let discRect = CGRect(x: 34, y: 34, width: 444, height: 444)
            gc.setFillColor(bgColor.cgColor)
            gc.fillEllipse(in: discRect)

            gc.setStrokeColor(ringColor.cgColor)
            gc.setLineWidth(16)
            gc.strokeEllipse(in: discRect.insetBy(dx: 10, dy: 10))

            gc.setStrokeColor(ringColor.withAlphaComponent(0.45).cgColor)
            gc.setLineWidth(5)
            gc.strokeEllipse(in: discRect.insetBy(dx: 30, dy: 30))

            let design: UIFontDescriptor.SystemDesign = (style == .kawaii || style == .frosted) ? .rounded : .serif
            let base = UIFont.systemFont(ofSize: 224, weight: .heavy)
            let font = base.fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: 224) } ?? base
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: glyphColor,
            ]
            let sz = (glyph as NSString).size(withAttributes: attrs)
            (glyph as NSString).draw(
                in: CGRect(x: 256 - sz.width * 0.5, y: 256 - sz.height * 0.5, width: sz.width, height: sz.height),
                withAttributes: attrs
            )
        }
        let tex = try TextureResource(image: uiImage.cgImage!, withName: key, options: .init(semantic: .color))
        faceTextureCache[key] = tex
        return tex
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
