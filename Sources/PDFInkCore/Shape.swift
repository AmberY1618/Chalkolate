import Foundation
import CoreGraphics

public enum ShapeKind: String, Codable, CaseIterable, Sendable {
    case line, arrow, doubleArrow, rectangle, ellipse

    public var box: Bool { self == .rectangle || self == .ellipse }

    public func endpoint(from a: CGPoint, to b: CGPoint, constrained: Bool, in area: CGRect) -> CGPoint {
        var x = b.x-a.x, y = b.y-a.y
        if constrained {
            if box {
                let side = max(abs(x),abs(y))
                x = x < 0 ? -side : side
                y = y < 0 ? -side : side
            } else {
                let angle = (atan2(y,x) / (.pi/4)).rounded() * (.pi/4)
                let length = hypot(x,y)
                x = cos(angle)*length
                y = sin(angle)*length
            }
        }
        var scale: CGFloat = 1
        if x != 0 { scale = min(scale, ((x > 0 ? area.maxX : area.minX)-a.x)/x) }
        if y != 0 { scale = min(scale, ((y > 0 ? area.maxY : area.minY)-a.y)/y) }
        return CGPoint(x:a.x+x*scale,y:a.y+y*scale)
    }
}

extension Stroke {
    public var handles: [CGPoint] {
        guard let shape, samples.count == 2 else { return [] }
        let a = samples[0].point, b = samples[1].point
        return shape.box ? [a, CGPoint(x:b.x,y:a.y), b, CGPoint(x:a.x,y:b.y)] : [a,b]
    }

    public var shapePath: CGPath? {
        guard let shape, samples.count == 2 else { return nil }
        let a = samples[0].point, b = samples[1].point
        let rect = CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
        let path = CGMutablePath()
        switch shape {
        case .rectangle: path.addRect(rect)
        case .ellipse: path.addEllipse(in: rect)
        default: path.move(to:a); path.addLine(to:b)
        }
        let result = CGMutablePath()
        if dashed == true {
            let unit = max(1.5,baseWidth)
            result.addPath(path.copy(dashingWithPhase: 0, lengths: [4*unit,3*unit]))
        } else { result.addPath(path) }
        func head(_ tip: CGPoint, _ from: CGPoint) {
            let angle = atan2(from.y-tip.y,from.x-tip.x)
            let length = min(max(8,baseWidth*4),hypot(rect.width,rect.height)*0.4)
            for offset: CGFloat in [-0.46,0.46] {
                result.move(to: tip)
                result.addLine(to: CGPoint(x: tip.x+cos(angle+offset)*length,y: tip.y+sin(angle+offset)*length))
            }
        }
        if shape == .arrow || shape == .doubleArrow { head(b,a) }
        if shape == .doubleArrow { head(a,b) }
        return result
    }
}
