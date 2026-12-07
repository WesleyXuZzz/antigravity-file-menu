import AppKit
import Foundation

enum MenuBarIconState {
    case connected
    case waiting
    case warning
}

enum MenuBarIcon {
    /// Compact 22x22 pt canvas with a 19.0x16.6 pt fine folder outline wrapping
    /// around an exact 13.0x12.0 pt native Antigravity "^" mark.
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

            let dotCenter = CGPoint(x: rect.minX + 19.6 * sx, y: rect.minY + 18.4 * sy)
            let dotRadius = 2.1 * u
            let clearRadius = 3.2 * u

            ctx.beginTransparencyLayer(auxiliaryInfo: nil)

            // 1. Compact fine rounded folder outline: x 1.5..20.5 (w=19.0 pt), y 3.0..19.6 (h=16.6 pt)
            let folderRect = CGRect(
                x: rect.minX + 1.5 * sx,
                y: rect.minY + 3.0 * sy,
                width: 19.0 * sx,
                height: 16.6 * sy
            )
            let folderPath = makeFolderPath(in: folderRect)
            ctx.addPath(folderPath)
            ctx.setStrokeColor(foreground)
            ctx.setLineWidth(1.15 * u)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.strokePath()

            // 2. Exact native Antigravity "^" size: 13.0 x 12.0 pt (matching trayTemplate@2x.png 26x24 px)
            let markRect = CGRect(
                x: rect.minX + 4.8 * sx,
                y: rect.minY + 3.4 * sy,
                width: 13.0 * sx,
                height: 12.0 * sy
            )
            let markPath = makeAntigravityPath(in: markRect)

            // Clean knockout gap where "^" breaks through the folder top line
            ctx.saveGState()
            ctx.setBlendMode(.clear)
            ctx.addPath(markPath)
            ctx.setLineWidth(2.1 * u)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            ctx.addPath(markPath)
            ctx.fillPath()
            ctx.restoreGState()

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

    private static func makeFolderPath(in rect: CGRect) -> CGPath {
        // Designed on a 19.0 x 16.6 coordinate grid matching folderRect
        let sx = rect.width / 19.0
        let sy = rect.height / 16.6
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }
        let r = min(sx, sy)

        let p = CGMutablePath()
        p.move(to: pt(0.0, 3.4))
        // Compact top-left tab
        p.addArc(tangent1End: pt(0.0, 0.0), tangent2End: pt(2.2, 0.0), radius: 2.0 * r)
        p.addLine(to: pt(4.0, 0.0))
        p.addArc(tangent1End: pt(5.1, 0.0), tangent2End: pt(5.8, 1.6), radius: 1.2 * r)
        p.addLine(to: pt(6.4, 3.2))
        // Body top edge -> top-right corner
        p.addLine(to: pt(16.8, 3.2))
        p.addArc(tangent1End: pt(19.0, 3.2), tangent2End: pt(19.0, 5.4), radius: 2.0 * r)
        // Right edge -> bottom-right corner
        p.addLine(to: pt(19.0, 14.4))
        p.addArc(tangent1End: pt(19.0, 16.6), tangent2End: pt(16.8, 16.6), radius: 2.0 * r)
        // Bottom edge -> bottom-left corner
        p.addLine(to: pt(2.2, 16.6))
        p.addArc(tangent1End: pt(0.0, 16.6), tangent2End: pt(0.0, 14.4), radius: 2.0 * r)
        p.closeSubpath()
        return p
    }
}
