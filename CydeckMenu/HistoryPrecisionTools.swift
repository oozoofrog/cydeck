import Foundation
import Swiftal

extension HistoryEngraving {
    /// The numbers follow the mechanism catalog. Each shaft section occupies 40 × 28 units.
    func drawPrecision(_ id: Int, _ out: inout PrimitiveEmitter) {
        func stroke(_ x: Float, _ y: Float, _ u: Float, _ v: Float, _ ink: ColorRGBA, _ w: Float = 1.4) {
            line(&out, x, y, u, v, ink, width: w)
        }
        func plate(_ x: Float, _ y: Float, _ w: Float, _ h: Float, _ ink: ColorRGBA) {
            box(&out, x, y, w, h, ink)
        }
        func dot(_ x: Float, _ y: Float, _ r: Float, _ ink: ColorRGBA) {
            disk(&out, x, y, r, ink)
        }
        func rim(_ x: Float, _ y: Float, _ r: Float, _ ink: ColorRGBA, _ w: Float = 1.4) {
            ring(&out, x, y, r, ink, width: w)
        }
        func pivot(_ x: Float, _ y: Float, _ r: Float = 2) {
            pin(&out, x, y, r: r)
        }
        func bar(_ x: Float, _ y: Float, _ u: Float, _ v: Float) {
            rod(&out, x, y, u, v)
        }
        func shaft(_ left: Float, _ right: Float) {
            bar(0, 14, left, 14)
            bar(right, 14, 40, 14)
        }
        func coil(_ x: Float, _ y: Float, _ span: Float, _ height: Float, _ turns: Int) {
            let step = span / Float(turns)
            for i in 0..<turns {
                let a = x + Float(i) * step
                stroke(a, y + height, a + step * 0.5, y - height, copper, 2.3)
                stroke(a + step * 0.5, y - height, a + step, y + height, brass, 2)
            }
        }
        func spiral(_ x: Float, _ y: Float, _ radius: Float, _ end: Float, _ ink: ColorRGBA,
                    deflection: Float = 0) {
            var px = x, py = y
            for i in 1...24 {
                let t = Float(i) / 24
                let a = end + 4 * Float.pi * (t - 1) + deflection * (1 - t)
                let dx = x + radius * t * cos(a)
                let dy = y + radius * t * sin(a)
                stroke(px, py, dx, dy, ink, 1.7)
                px = dx
                py = dy
            }
        }
        func dial(_ angle: Float) {
            dot(20, 14, 12, dark)
            rim(20, 14, 11.5, brass, 2)
            for i in 0...6 {
                let a = -3.6 + 0.68 * Float(i)
                stroke(20 + 8 * cos(a), 14 + 8 * sin(a), 20 + 10 * cos(a), 14 + 10 * sin(a), light)
            }
            stroke(20, 14, 20 + 9 * cos(angle), 14 + 9 * sin(angle), jewel, 2)
            pivot(20, 14)
        }

        switch id {
        // Screw feeds, rail guides and nested slides.
        case 67...69:
            bar(0, 14, 40, 14)
            if id == 69 {
                for y: Float in [10, 18] { stroke(4, y, 36, y, steel, 2) }
            } else {
                for x in stride(from: Float(4), through: 34, by: 4) {
                    stroke(x, 18, x + 2, 10, brass, 2.2)
                }
            }
            plate(14, 5, 12, 18, steel)
            plate(16, 5, 8, 18, dark)
            if id == 67 {
                plate(17, 7, 6, 14, copper)
                pivot(20, 14)
            } else {
                for i in 0...3 {
                    dot(20 + (id == 68 ? Float(i) - 1.5 : 0), 8 + Float(i) * 4, 1.6, light)
                }
            }
        case 70:
            shaft(7, 33)
            for y: Float in [7, 21] { bar(5, y, 35, y) }
            for x: Float in [6, 16, 34] {
                plate(x - 2, 5, 4, 18, x == 16 ? brass : steel)
                pivot(x, 14)
            }
            plate(18, 9, 8, 10, copper)
            pivot(22, 14)
        case 71:
            shaft(5, 35)
            for i in 0..<4 {
                let d = Float(i)
                plate(4 + 8*d, 4 + 2*d, 9, 20 - 4*d, i.isMultiple(of: 2) ? steel : copper)
                plate(5 + 8*d, 6 + 2*d, 7, 2, light)
            }
        case 72...78:
            shaft(10, 30)
            dot(20, 14, 11, dark)
            rim(20, 14, 11, steel, 2.5)
            if id == 72 {
                rim(20, 14, 8, copper, 4)
                stroke(20, 3, 20, 9, dark, 2)
            } else if id == 77 {
                for y: Float in [7, 21] { bar(12, y, 28, y) }
                for x: Float in [13, 20, 27] { dot(x, 14, 3, brass) }
            } else {
                let count = id == 76 ? 14 : 8
                for i in 0..<count {
                    let a = Float(i) * (2 * .pi / Float(count))
                    let u = cos(a), v = sin(a)
                    let x = 20 + 8*u, y = 14 + 8*v
                    switch id {
                    case 73: dot(x, y, 2, light)
                    case 74: stroke(x - 1.2*v, y + 1.2*u, x + 1.2*v, y - 1.2*u, brass, 3.5)
                    case 75:
                        stroke(x - 2*u, y - 2*v, x + 2*u, y + 2*v, brass)
                        dot(x + u, y + v, 1.8, light)
                    case 76: stroke(x - 2*u, y - 2*v, x + 2*u, y + 2*v, light)
                    default:
                        dot(x, y, 1.4, light)
                        dot(x - 2.7*u, y - 2.7*v, 1.1, copper)
                    }
                }
            }
            if id != 77 { pivot(20, 14, id == 78 ? 4 : 5) }

        // Indexers and latches.
        case 79, 81, 85:
            shaft(9, 28)
            dot(17, 14, 9, steel)
            let teeth = id == 81 ? 6 : 10
            for i in 0..<teeth {
                let a = Float(i) * .pi / 5
                let b = id == 79 ? a - 0.32 : a
                stroke(17 + 8*cos(b), 14 + 8*sin(b), 17 + 11*cos(a), 14 + 11*sin(a), brass, 2.5)
            }
            pivot(17, 14, 4)
            if id == 81 {
                wheel(&out, 32, 14, 5, teeth: 6)
            } else {
                let y: Float = id == 79 ? 4 : 22
                bar(33, 14, 30, y)
                bar(30, y, 24, id == 79 ? 8 : 20)
                pivot(33, 14)
                dot(30, y, 2, jewel)
            }
        case 80:
            // The driver parks at the slot entrance between quarter turns.
            shaft(10, 36)
            let index = Int((level * 3).rounded())
            dot(27, 14, 11.7, brass)
            for i in 0...3 {
                let heading = Float(i - 1) * .pi / 2
                let a = heading + .pi / 4
                stroke(27 + 4*cos(a), 14 + 4*sin(a), 27 + 12*cos(a), 14 + 12*sin(a), dark, 3.6)
                let x = 27 + 8*cos(heading), y = 14 + 8*sin(heading)
                dot(x, y, 2.9, dark)
                if secondary > 0 && i == index { dot(x, y, 2.1, jewel) }
            }
            bar(10, 14, 18.5, 5.5)
            pivot(10, 14)
            pivot(27, 14)
            dot(18.5, 5.5, 1.6, steel)
        case 82, 83:
            bar(0, 14, 40, 14)
            plate(5, 14, 30, 6, steel)
            for x: Float in [10, 20, 30] { plate(x - 2, 14, 4, 4, dark) }
            plate(15, 3, 10, 3, brass)
            if id == 82 {
                coil(16, 9, 8, 2, 2)
                dot(20, 14, 3.5, light)
            } else {
                plate(18, 5, 4, 13, light)
                plate(15, 7, 10, 3, copper)
            }
        case 84:
            shaft(6, 34)
            bar(6, 14, 18, 18)
            bar(18, 18, 34, 14)
            stroke(6, 14, 26, 5, copper, 4)
            for x: Float in [6, 34] { pivot(x, 14, 3) }
            pivot(18, 18)

        // Clutch faces and different ways of applying braking torque.
        case 86...89:
            shaft(17, 23)
            for x: Float in [10, 27] { plate(x, 6, 3, 16, steel) }
            switch id {
            case 86:
                plate(14, 4, 4, 20, brass)
                plate(21, 4, 4, 20, copper)
            case 87:
                for i in 0...4 {
                    let even = i.isMultiple(of: 2)
                    plate(14 + Float(i)*2.5, even ? 4 : 9, 2, 15, even ? brass : light)
                }
            case 88:
                for side: Float in [-1, 1] {
                    stroke(12, 14 + side*4, 21, 14 + side*9, brass, 3)
                    stroke(18, 14 + side*3, 28, 14 + side*9, copper, 3)
                }
            default:
                for i in 0...3 {
                    let even = i.isMultiple(of: 2)
                    plate(even ? 13 : 19, 6 + 4*Float(i), 8, 3.2, even ? light : copper)
                }
            }
        case 90...95:
            shaft(9, 31)
            dot(20, 14, 10, dark)
            rim(20, 14, 10, steel, 3)
            switch id {
            case 90, 93:
                for side: Float in [-1, 1] {
                    let x = 20 + side*7
                    stroke(x, 10, x, 18, brass, 3)
                    if id == 90 { bar(20, 14, x, 14) }
                    else { stroke(x, 10, 20, 19, copper, 2) }
                }
                if id == 93 { plate(15, 7, 10, 3, light) }
            case 91:
                for i in 0...5 {
                    let a = Float(i) * .pi / 3
                    dot(20 + 6*cos(a), 14 + 6*sin(a), 2, brass)
                    stroke(20 + 3*cos(a), 14 + 3*sin(a), 20 + 8*cos(a + 0.45), 14 + 8*sin(a + 0.45), light)
                }
            case 92:
                plate(24, 5, 8, 12, copper)
                plate(24, 7, 6, 3, light)
                rim(20, 14, 6, brass)
            case 94:
                rim(20, 14, 12, copper, 2)
                bar(28, 5, 36, 14)
                bar(28, 23, 36, 14)
            default:
                for x: Float in [9, 25] {
                    plate(x, 4, 6, 9, brass)
                    plate(x, 15, 6, 9, teal)
                }
            }
            pivot(20, 14, 3)

        // Storage, damping and control.
        case 96, 97, 100:
            bar(0, 14, 40, 14)
            if id == 100 {
                for i in 0...4 {
                    let x = 6 + 6*Float(i)
                    for side: Float in [-1, 1] { stroke(x, 14 + 7*side, x + 4, 14, brass, 3) }
                }
            } else if id == 96 {
                for x: Float in [6, 32] { plate(x, 6, 2, 16, steel) }
                coil(8, 14, 24, 6, 4)
            } else {
                for x: Float in [7, 33] { rim(x, 14, 4, light) }
                coil(11, 14, 18, 5, 6)
            }
        case 98, 101, 102, 110:
            shaft(id == 102 ? 20 : 10, 30)
            dot(20, 14, 11, dark)
            if id == 102 { bar(8, 14, 20, 14) }
            if id == 98 {
                rim(20, 14, 7, brass, 3)
                stroke(20, 7, 6, 7, light, 2)
                stroke(20, 21, 34, 21, light, 2)
                for x: Float in [6, 34] { bar(x, 14, x, x == 6 ? 7 : 21) }
            } else {
                spiral(20, 14, 10, id == 102 ? .pi / 2 : 0, brass)
                if id == 102 {
                    bar(20, 24, 35, 24)
                    bar(35, 24, 35, 14)
                } else {
                    rim(20, 14, 11, steel, 2)
                    if id == 110 {
                        bar(12, 6, 28, 22)
                        for x: Float in [9, 31] { dot(x, 14, 2, jewel) }
                    }
                }
            }
            pivot(20, 14)
        case 99:
            shaft(5, 35)
            for i in 0...3 {
                let dx = 3*Float(i)
                stroke(5 + dx, 14, 20, 22 - dx, brass, 2)
                stroke(35 - dx, 14, 20, 22 - dx, brass, 2)
            }
            plate(18, 9, 4, 15, steel)
            for x: Float in [5, 35] { pivot(x, 14) }
        case 103, 107:
            shaft(9, 31)
            rim(20, 14, 10, brass, id == 103 ? 4 : 2)
            if id == 103 {
                for i in 0...4 {
                    let a = Float(i)*2 * .pi / 5
                    bar(20, 14, 20 + 9*cos(a), 14 + 9*sin(a))
                }
            } else {
                rim(20, 14, 7, steel, 2)
                bar(12, 22, 28, 6)
                stroke(15, 9, 25, 19, light, 3.5)
            }
            pivot(20, 14, 3)
        case 104, 109:
            if id == 104 {
                bar(0, 14, 18, 8)
                bar(18, 8, 40, 14)
                plate(6, 10, 9, 12, copper)
                plate(6, 20, 9, 2, light)
                pivot(18, 8)
            } else {
                bar(0, 14, 17, 5)
                bar(17, 5, 40, 14)
                bar(17, 5, 24, 21)
                pivot(17, 5)
                dot(24, 21, 5, brass)
                dot(23, 20, 2, light)
            }
        case 105, 106:
            bar(0, 14, 40, 14)
            plate(12, 8, 17, 12, steel)
            plate(14, 10, 13, 8, dark)
            if id == 105 {
                plate(18, 10, 3, 8, brass)
                bar(20, 14, 34, 14)
            } else {
                coil(4, 14, 10, 4, 2)
                plate(16, 7, 9, 14, brass)
                pivot(20, 14)
            }
        case 108:
            // Equal-length upper and lower links share a moving collar.
            let spread = 4 + 6*level
            let drop = sqrt(121 - spread*spread)
            let sleeve = 3 + 2*drop
            bar(0, 14, 40, 14)
            bar(20, 2, 20, 26)
            for sign: Float in [-1, 1] {
                let x = 20 + spread*sign
                bar(20, 3, x, 3 + drop)
                bar(x, 3 + drop, 20, sleeve)
                dot(x, 3 + drop, 3.4, brass)
                dot(x - 0.6, 2 + drop, 1.4, light)
            }
            plate(15, sleeve - 1.5, 10, 3, teal)
            pivot(20, 3)
        case 111...113:
            shaft(14, 26)
            wheel(&out, 20, 17, 8, teeth: 8)
            if id == 111 {
                bar(8, 14, 31, 6)
                plate(10, 9, 4, 6, light)
                plate(25, 7, 4, 6, copper)
            } else {
                for sign: Float in [-1, 1] {
                    let x = 20 + sign*9
                    bar(20, 5, x, 10)
                    stroke(x, 10, x, 16, brass, 3)
                    if id == 113 { dot(x, 7, 3, copper) }
                }
                pivot(20, 5)
            }
        case 114:
            bar(0, 14, 40, 14)
            for i in 0...5 {
                let h = 4 + Float(i)*1.2
                plate(8 + Float(i)*4, 14 - h, 3, h*2, i.isMultiple(of: 2) ? brass : copper)
            }
            stroke(8, 10, 32, 4, light, 2)

        // Instruments. The recording stylus and float indicators use the same
        // sample as the visible readout; none of these shapes handles input.
        case 115...117:
            shaft(9, 31)
            dial(-3.6 + level*4.08)
            if id == 115 {
                rim(20, 19, 3.5, copper, 2)
                plate(20, 16, 4, 4, dark)
            } else {
                stroke(14, 20, 20, 17, teal, 2)
                stroke(26, 20, 20, 17, teal, 2)
                if id == 117 {
                    stroke(14, 20, 20, 23, light)
                    stroke(26, 20, 20, 23, light)
                }
            }
        case 118:
            let end = 33 - 14*level
            shaft(7, end)
            plate(6, 5, 3, 18, steel)
            plate(9, 10, end - 9, 8, dark)
            for side: Float in [-1, 1] { coil(9, 14 + side*5, end - 9, 2.5, 4) }
            plate(end - 1, 5, 3, 18, light)
        case 119:
            shaft(9, 31)
            let a: Float = secondary > 0 ? -3.5 + level*3.9 : 0
            dot(20, 14, 12, dark)
            rim(20, 14, 11.5, steel, 2)
            stroke(28, 14, 31, 14, copper, 3)
            spiral(20, 14, 8, 0, brass, deflection: a)
            if secondary > 0 {
                stroke(20, 14, 20 + 10*cos(a), 14 + 10*sin(a), jewel, 2)
            }
            pivot(20, 14)
        case 120:
            bar(0, 14, 40, 14)
            for x: Float in [12, 28] {
                let y = 21 - 14*(x == 12 ? level : secondary)
                plate(x - 4, 4, 8, 20, dark)
                stroke(x - 4, 3, x - 3, 25, steel)
                stroke(x + 4, 3, x + 3, 25, steel)
                for cap: Float in [3, 25] { stroke(x - 5, cap, x + 5, cap, brass, 2) }
                stroke(x, 23, x, y, teal, 3)
                dot(x, y, 2.8, x == 12 ? light : jewel)
            }
        case 121:
            shaft(10, 30)
            plate(9, 5, 22, 18, steel)
            plate(12, 5, 16, 18, dark)
            for y: Float in [8, 13, 18] { stroke(12, y, 28, y, steel, 0.8) }
            if secondary > 0 {
                let pen = 21 - level*14
                stroke(12, pen, 26, pen, teal, 2)
                bar(35, 14, 26, pen)
                dot(26, pen, 2, jewel)
            } else {
                bar(35, 14, 29, 3)
                dot(29, 3, 1.6, steel)
            }
        case 122...124:
            bar(0, 14, 40, 14)
            for x: Float in [8, 21] {
                plate(x, 5, 11, 18, brass)
                plate(x + 2, 7, 7, 14, dark)
                if id == 122 { stroke(x, 14, x + 11, 14, light, 2) }
                else {
                    for y: Float in [10, 14, 18] { stroke(x + 3, y, x + 8, y, steel) }
                }
            }
            if id == 124 { bar(13, 17, 26, 10); pivot(26, 10) }

        // Hydraulic cylinders, actuators, press and accumulator.
        case 125...127, 132:
            shaft(8, 18)
            plate(6, 7, 20, 14, steel)
            plate(8, 9, 16, 10, dark)
            plate(16, 9, 3, 10, light)
            bar(18, 14, 40, 14)
            bar(10, 8, 10, 4)
            switch id {
            case 125: coil(19, 14, 6, 3, 2)
            case 126: bar(23, 8, 23, 4)
            case 127: plate(24, 10, 9, 8, copper)
            default: plate(9, 10, 6, 8, teal)
            }
        case 128...130:
            if id == 129 {
                shaft(14, 26)
                wheel(&out, 20, 11, 8, teeth: 8)
                bar(5, 21, 35, 21)
                for x in stride(from: Float(8), through: 32, by: 4) { plate(x, 18, 2, 3, light) }
            } else {
                shaft(9, 31)
                let count = id == 128 ? 1 : 6
                dot(20, 14, 11, dark)
                rim(20, 14, 11, brass, 2)
                for i in 0..<count {
                    let a = Float(i)*2 * .pi / Float(count) - 0.9
                    bar(20, 14, 20 + 9*cos(a), 14 + 9*sin(a))
                }
                if id == 128 { plate(18, 14, 4, 10, steel) }
                pivot(20, 14, 3)
            }
        case 131:
            shaft(8, 32)
            for x: Float in [8, 32] { bar(x, 4, x, 24) }
            bar(7, 4, 33, 4)
            bar(7, 24, 33, 24)
            plate(15, 5, 10, 6, copper)
            bar(20, 11, 20, 16)
            plate(12, 16, 16, 3, light)
            plate(15, 20, 10, 3, teal)
        default: break
        }
    }
}
