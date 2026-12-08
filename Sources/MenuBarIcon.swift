import AppKit
import Foundation

enum MenuBarIconState {
    case connected
    case waiting
    case warning
}

enum MenuBarIcon {
    /// Compact 22x22 pt canvas with a crisp 14.4x17.4 pt folded-corner document outline
    /// framing an embedded Antigravity "^" mark.
    static let canvasSize = NSSize(width: 22, height: 22)

    static func makeImage(state: MenuBarIconState) -> NSImage {
        let image = NSImage(size: canvasSize, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            let foreground: CGColor = (state == .warning)
                ? NSColor.labelColor.cgColor
                : NSColor.black.cgColor
            let warningColor = NSColor.systemOrange.cgColor

            let sx = rect.width / 22.0
            let sy = rect.height / 22.0
            let u = min(sx, sy)

            let dotCenter = CGPoint(x: rect.minX + 19.2 * sx, y: rect.minY + 18.2 * sy)
            let dotRadius = 2.2 * u
            let clearRadius = 3.4 * u

            ctx.beginTransparencyLayer(auxiliaryInfo: nil)

            // 1. Folded-corner vertical document outline: x 3.8..18.2 (w=14.4 pt), y 2.3..19.7 (h=17.4 pt)
            let docRect = CGRect(
                x: rect.minX + 3.8 * sx,
                y: rect.minY + 2.3 * sy,
                width: 14.4 * sx,
                height: 17.4 * sy
            )
            let fold = 4.6 * u
            let docPath = makeDocumentPath(in: docRect, foldSize: fold, cornerRadius: 2.2 * u)
            ctx.addPath(docPath)
            ctx.setStrokeColor(foreground)
            ctx.setLineWidth(1.55 * u)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.strokePath()

            // Folded corner inner crease
            ctx.move(to: CGPoint(x: docRect.maxX - fold, y: docRect.minY + 0.3 * sy))
            ctx.addLine(to: CGPoint(x: docRect.maxX - fold, y: docRect.minY + fold))
            ctx.addLine(to: CGPoint(x: docRect.maxX - 0.3 * sx, y: docRect.minY + fold))
            ctx.setLineWidth(1.35 * u)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.strokePath()

            // 2. Embedded Antigravity "^" mark centered inside the document body
            let markRect = CGRect(
                x: rect.minX + 6.7 * sx,
                y: rect.minY + 8.6 * sy,
                width: 8.6 * sx,
                height: 7.8 * sy
            )
            let markPath = makeAntigravityPath(in: markRect)
            ctx.addPath(markPath)
            ctx.setFillColor(foreground)
            ctx.fillPath()

            if state == .warning {
                ctx.saveGState()
                ctx.setBlendMode(.clear)
                ctx.addEllipse(in: CGRect(
                    x: dotCenter.x - clearRadius,
                    y: dotCenter.y - clearRadius,
                    width: clearRadius * 2,
                    height: clearRadius * 2
                ))
                ctx.fillPath()
                ctx.restoreGState()
            }

            ctx.endTransparencyLayer()

            if state == .warning {
                ctx.setFillColor(warningColor)
                ctx.addEllipse(in: CGRect(
                    x: dotCenter.x - dotRadius,
                    y: dotCenter.y - dotRadius,
                    width: dotRadius * 2,
                    height: dotRadius * 2
                ))
                ctx.fillPath()
            }

            return true
        }
        image.isTemplate = (state != .warning)
        return image
    }

    private static func makeAntigravityPath(in rect: CGRect) -> CGPath {
        let srcMinX: CGFloat = 22.0
        let srcMinY: CGFloat = 28.0
        let srcW: CGFloat = 136.0
        let srcH: CGFloat = 124.0

        let scaleX = rect.width / srcW
        let scaleY = rect.height / srcH

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - srcMinX) * scaleX, y: rect.minY + (y - srcMinY) * scaleY)
        }

        let p = CGMutablePath()
        p.move(to: pt(144.248, 149.062))
        p.addCurve(to: pt(152.685, 140.625), control1: pt(151.748, 154.688), control2: pt(162.998, 150.938))
        p.addCurve(to: pt(89.8727, 28.125),  control1: pt(121.748, 110.625), control2: pt(128.31, 28.125))
        p.addCurve(to: pt(27.0602, 140.625), control1: pt(51.4352, 28.125),  control2: pt(57.9977, 110.625))
        p.addCurve(to: pt(35.4977, 149.062), control1: pt(15.8102, 151.875), control2: pt(27.9977, 154.688))
        p.addCurve(to: pt(89.8727, 94.6875), control1: pt(64.5602, 129.375), control2: pt(62.6852, 94.6875))
        p.addCurve(to: pt(144.248, 149.062), control1: pt(117.06, 94.6875),  control2: pt(115.185, 129.375))
        p.closeSubpath()
        return p
    }

    private static func makeDocumentPath(in rect: CGRect, foldSize: CGFloat, cornerRadius: CGFloat) -> CGPath {
        let x0 = rect.minX
        let y0 = rect.minY
        let x1 = rect.maxX
        let y1 = rect.maxY

        let p = CGMutablePath()
        p.move(to: CGPoint(x: x0, y: y0 + cornerRadius))
        p.addArc(tangent1End: CGPoint(x: x0, y: y0), tangent2End: CGPoint(x: x0 + cornerRadius, y: y0), radius: cornerRadius)
        p.addLine(to: CGPoint(x: x1 - foldSize, y: y0))
        p.addLine(to: CGPoint(x: x1, y: y0 + foldSize))
        p.addLine(to: CGPoint(x: x1, y: y1 - cornerRadius))
        p.addArc(tangent1End: CGPoint(x: x1, y: y1), tangent2End: CGPoint(x: x1 - cornerRadius, y: y1), radius: cornerRadius)
        p.addLine(to: CGPoint(x: x0 + cornerRadius, y: y1))
        p.addArc(tangent1End: CGPoint(x: x0, y: y1), tangent2End: CGPoint(x: x0, y: y1 - cornerRadius), radius: cornerRadius)
        p.closeSubpath()
        return p
    }
}
