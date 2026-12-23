import SwiftUI

/// "trade-up" (stroke, rounded) from Hugeicons Free, @hugeicons/core-free-icons 4.5.1,
/// https://github.com/hugeicons/hugeicons. The path is copied unchanged; only the empty margin is cut off.
/// Stroke it with round caps and joins.
struct TradeUpIcon: Shape {
    func path(in rect: CGRect) -> Path {
        // The drawing sits in x 4...20 and y 8...16 of a 24-unit square.
        let scale = min(rect.width / 16, rect.height / 8)
        let left = rect.midX - 8 * scale, top = rect.midY - 4 * scale
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: left + (x - 4) * scale, y: top + (y - 8) * scale) }
        var path = Path()
        path.move(to: p(20, 13))
        path.addLine(to: p(20, 8))
        path.addLine(to: p(15, 8))
        path.move(to: p(20, 8))
        path.addLine(to: p(15, 13))
        path.addCurve(to: p(13.1346, 14.3726), control1: p(14.1174, 13.8826), control2: p(13.6762, 14.3238))
        path.addCurve(to: p(12.8654, 14.3726), control1: p(13.045, 14.3807), control2: p(12.955, 14.3807))
        path.addCurve(to: p(11, 13), control1: p(12.3238, 14.3238), control2: p(11.8826, 13.8826))
        path.addCurve(to: p(9.13457, 11.6274), control1: p(10.1174, 12.1174), control2: p(9.67615, 11.6762))
        path.addCurve(to: p(8.86543, 11.6274), control1: p(9.04504, 11.6193), control2: p(8.95496, 11.6193))
        path.addCurve(to: p(7, 13), control1: p(8.32385, 11.6762), control2: p(7.88256, 12.1174))
        path.addLine(to: p(4, 16))
        return path
    }
}

/*
Hugeicons Free license:

MIT License

Copyright (c) 2025 Hugeicons

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/
