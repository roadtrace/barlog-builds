import Testing
import SwiftUI
@testable import Repforge

struct BodyShapeTests {
    @Test func everyShapeParsesInsideItsFigure() {
        for (shapes, minX) in [(BodyShapes.front, 0.0), (BodyShapes.back, 724.0)] {
            for shape in shapes {
                let box = SVGPath.parse(shape.d).boundingRect
                #expect(box.width > 0 && box.height > 0, "\(shape.id)")
                #expect(box.minX >= minX - 50 && box.maxX <= minX + 774 && box.minY >= -50 && box.maxY <= 1500, "\(shape.id)")
            }
        }
    }

    @Test func arcAndRelativeCommandsDrawExpectedBox() {
        let box = SVGPath.parse("M10 10l20 0a10 10 0 0 1 0 20z").boundingRect
        #expect(abs(box.minX - 10) < 0.01 && abs(box.maxX - 40) < 0.01 && abs(box.height - 20) < 0.01)
    }
}
