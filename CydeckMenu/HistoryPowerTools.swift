import Foundation
import Swiftal

extension HistoryEngraving {
    /// Cutaways for the fluid, power, fabrication and actuator sections of the catalog.
    /// The two journals at y = 14 join the adjacent machine or the backbone of the assembly.
    func drawPower(_ id: Int, _ out: inout PrimitiveEmitter) {
        func stroke(_ x: Float, _ y: Float, _ u: Float, _ v: Float, _ metal: ColorRGBA, _ w: Float = 1.5) {
            line(&out, x, y, u, v, metal, width: w)
        }
        func shaft(_ x: Float, _ y: Float, _ u: Float, _ v: Float) {
            rod(&out, x, y, u, v)
        }
        func stud(_ x: Float, _ y: Float) { pin(&out, x, y) }
        func cap(_ x: Float, _ y: Float, _ r: Float, _ metal: ColorRGBA) {
            disk(&out, x, y, r, metal)
        }
        func hub(_ x: Float, _ y: Float, _ r: Float) {
            cap(x, y, r, brass)
            cap(x, y, r - 1.5, dark)
            stroke(x - r * 0.46, y - r * 0.8, x, y - r + 0.5, light, 1)
        }
        func bar(_ x: Float, _ y: Float, _ w: Float, _ h: Float, _ metal: ColorRGBA) {
            box(&out, x, y, w, h, metal)
        }
        func housing(_ x: Float, _ y: Float, _ w: Float, _ h: Float) {
            bar(x, y, w, h, steel)
            bar(x + 1, y + 1, w - 2, h - 2, dark)
            stroke(x + 1, y, x + w - 1, y, light, 0.8)
        }
        func winding(_ x: Float, _ y: Float, _ length: Int, _ radius: Float) {
            for i in 0..<length {
                let a = x + Float(i) * 3
                stroke(a, y + radius, a + 2, y - radius, copper, 2.1)
                stroke(a + 0.5, y, a + 1.5, y - radius, light, 0.8)
            }
        }
        func blades(_ x: Float, _ y: Float, _ r: Float, _ n: Int, _ sweep: Float, _ width: Float) {
            hub(x, y, r)
            for i in 0..<n {
                let a = Float(i) * 2 * .pi / Float(n)
                let b = a + sweep
                stroke(x + 2 * cos(a), y + 2 * sin(a), x + (r - 3) * cos(b), y + (r - 3) * sin(b),
                       i.isMultiple(of: 2) ? copper : teal, width)
            }
            stud(x, y)
        }

        // A common turned shaft continues through the cutaway or disappears behind it.
        shaft(0, 14, 40, 14)
        switch id {
        case 133...143:
            // Valve block with ferrules and a section through the seat.
            housing(8, 9, 24, 13)
            for x: Float in [6, 31] {
                bar(x, 7, 3, 16, copper)
                bar(x, 9, 1, 12, light)
            }
            stroke(9, 15, 31, 15, teal, 3)
            if id <= 137 || id == 142 {
                shaft(20, 4, 20, 13)
                stroke(13, 3, 27, 3, brass, 3)
                bar(17, 6, 6, 3, steel)
            }
            switch id {
            case 133: // Gate
                let gate = 9 - level * 6
                bar(16, gate, 8, 10, brass)
                bar(18, gate + 1, 2, 8, light)
            case 134: // Globe
                stroke(10, 19, 17, 14, copper, 3)
                stroke(23, 14, 29, 10, copper, 3)
                cap(20, 13, 4, brass)
            case 135:
                cap(20, 15, 7, brass)
                stroke(14, 18, 26, 12, dark, 4)
                stroke(14, 18, 26, 12, teal, 1.8)
            case 136:
                let angle = level * Float.pi / 2
                let dx = 6 * sin(angle), dy = 6 * cos(angle)
                stroke(20 - dx, 15 - dy, 20 + dx, 15 + dy, brass, 3)
                stud(20, 15)
            case 137:
                stroke(18, 12, 20, 19, light)
                stroke(22, 12, 20, 19, light)
                bar(13, 17, 5, 4, copper)
                bar(22, 17, 5, 4, copper)
            case 138:
                stroke(15, 10, 21, 18, brass, 3)
                stud(15, 10)
                bar(14, 18, 3, 3, copper)
            case 139, 140: // Relief spring and pressure regulator
                let relief = id == 139
                housing(14, 2, 12, 10)
                for i in 0..<3 {
                    let y = Float(i) * 2.5 + 4
                    stroke(16, y, 24, y + 1, brass)
                }
                if relief {
                    cap(20, 14, 4, light)
                    bar(18, 18, 4, 9, steel)
                } else {
                    stroke(12, 12, 28, 12, teal, 3)
                    stroke(20, 12, 20, 20, light)
                    bar(17, 17, 6, 3, brass)
                }
            case 141:
                shaft(10, 15, 30, 15)
                for x: Float in [11, 19, 27] { bar(x, 11, 3, 9, brass) }
                for x: Float in [15, 23] { bar(x, 20, 3, 6, teal) }
            case 142:
                stroke(11, 10, 20, 17, light, 2)
                stroke(20, 17, 29, 10, light, 2)
                cap(20, 18, 2, copper)
            default:
                bar(14, 2, 12, 8, copper)
                for y: Float in [3, 5, 7] { stroke(15, y, 25, y, light, 1) }
                shaft(20, 9, 20, 16)
                bar(16, 15, 8, 3, brass)
            }
        case 144, 148, 154, 160...165:
            // Different wheel profiles and port positions distinguish impellers, turbines and fans.
            switch id {
            case 144: // Tangential delivery
                shaft(20, 4, 35, 4)
                blades(20, 14, 11, 6, 0.74, 2.8)
            case 148: // Eccentric vane rotor
                hub(20, 14, 12)
                for i in 0..<6 {
                    let a = Float(i) * .pi / 3
                    stroke(17, 14, 20 + 10 * cos(a), 14 + 10 * sin(a), steel, 2)
                }
                cap(17, 14, 5, copper)
                stud(17, 14)
            case 154:
                hub(20, 14, 13)
                blades(20, 14, 10, 9, -0.5, 2)
            case 160:
                stroke(1, 5, 16, 5, teal, 2)
                blades(21, 14, 10, 8, 0, 1.5)
                for i in 0..<8 {
                    let a = Float(i) * .pi / 4
                    cap(21 + 10 * cos(a), 14 + 10 * sin(a), 2.5, copper)
                }
            case 161:
                blades(20, 14, 12, 10, 0.9, 2.6)
                ring(&out, 20, 14, 5, light)
            case 162:
                blades(20, 14, 12, 4, -0.6, 6)
                cap(20, 14, 4, brass)
                stud(20, 14)
            case 163: blades(20, 14, 12, 3, 0.25, 5)
            case 164:
                shaft(24, 24, 37, 24)
                blades(19, 14, 11, 12, 0.25, 1.8)
            default:
                housing(7, 1, 26, 26)
                blades(20, 14, 12, 7, -0.38, 3.2)
            }
        case 145, 151, 155, 156, 157:
            // Cylinder, crosshead and crank.
            housing(3, 7, 17, 15)
            bar(10, 9, 4, 11, brass)
            shaft(13, 14, 21, 14)
            hub(29, 14, 9)
            shaft(21, 14, 31, 9)
            stud(31, 9)
            stud(29, 14)
            switch id {
            case 145:
                bar(5, 2, 4, 7, teal)
                bar(5, 21, 4, 6, teal)
                cap(7, 7, 2, light)
                cap(7, 21, 2, light)
            case 151:
                for x: Float in [4, 7, 10, 13, 16] { bar(x, 3, 1.5, 5, copper) }
                shaft(6, 18, 6, 26)
            case 155:
                shaft(5, 3, 5, 14)
                shaft(5, 3, 16, 3)
                bar(12, 2, 6, 4, teal)
                stroke(13, 24, 29, 24, copper)
            case 156:
                stroke(4, 4, 8, 11, copper, 2)
                stroke(13, 4, 9, 11, teal, 2)
                cap(7, 14, 2, jewel)
            default:
                bar(3, 2, 17, 5, copper)
                bar(3, 22, 17, 5, teal)
                stroke(20, 4, 26, 10, brass)
                stroke(20, 24, 32, 19, light)
            }
        case 146:
            hub(20, 14, 11)
            stroke(11, 9, 20, 16, teal, 2.6)
            stroke(20, 16, 29, 9, teal, 2.6)
            shaft(20, 16, 20, 25)
            stud(20, 16)
        case 147:
            housing(3, 5, 34, 18)
            wheel(&out, 13, 14, 7)
            wheel(&out, 27, 14, 7)
        case 149, 152, 180:
            let twin = id == 152
            housing(5, 5, 30, 18)
            winding(8, twin ? 10 : 14, 8, twin ? 3 : 6)
            if twin { winding(8, 18, 8, 3) }
            if id == 180 {
                bar(4, 1, 9, 5, brass)
                bar(27, 22, 7, 5, steel)
            }
        case 150:
            housing(4, 4, 19, 20)
            for i in 0..<3 {
                let y = Float(i) * 6 + 8
                bar(6, y - 2, 11, 4, copper)
                shaft(17, y, 25 + Float(i) * 3, y)
            }
            stroke(23, 3, 33, 25, light, 3)
        case 153:
            hub(20, 14, 12)
            for i in 0..<20 {
                let a = Float(i) * 0.60, b = a + 0.60
                let r = 1 + Float(i) * 0.45
                stroke(20 + r * cos(a), 14 + r * sin(a), 20+(r + 0.45) * cos(b), 14+(r + 0.45) * sin(b), brass, 1.8)
            }
        case 158, 159:
            housing(10, 6, 26, 16)
            for i in 0..<5 {
                let x = Float(i) * 4 + 14
                let h = 3 + abs(Float(i) - 2) * 2
                stroke(x - 1, 14 - h, x + 1, 14 + h, i < 2 ? teal : copper, 2.5)
            }
            cap(22, 14, 3, jewel)
            if id == 159 { blades(10, 14, 9, 5, 0.5, 3) }
            else { shaft(10, 14, 36, 14) }
        case 166...170:
            switch id {
            case 166:
                housing(4, 5, 32, 18)
                for y: Float in [9, 14, 19] { shaft(7, y, 33, y) }
                bar(9, 2, 4, 4, copper)
                bar(27, 22, 4, 4, teal)
            case 167:
                for i in 0..<8 {
                    let x = Float(i) * 3 + 8
                    bar(x, 5, 2.5, 18, i.isMultiple(of: 2) ? copper : teal)
                }
                for y: Float in [7, 21] { stroke(6, y, 34, y, light, 1) }
            case 168:
                bar(5, 18, 30, 5, copper)
                for i in 0..<8 { bar(5 + Float(i) * 4, 4, 2, 15, steel) }
                stroke(6, 18, 34, 18, light)
            case 169:
                for y: Float in [6, 22] { shaft(6, y, 34, y) }
                stroke(6, 6, 6, 22, copper, 5)
                stroke(34, 6, 34, 22, teal, 5)
                winding(13, 6, 5, 3)
            default:
                housing(6, 5, 28, 18)
                stroke(8, 7, 32, 7, copper, 3)
                stroke(8, 21, 32, 21, teal, 3)
                hub(8, 14, 5)
                stud(32, 14)
            }
        case 171:
            bar(4, 7, 7, 14, steel)
            winding(12, 14, 8, 3)
            bar(24, 8, 6, 12, brass)
            bar(24, 10, 6, 3, light)
        case 172:
            for x: Float in [12, 21] { bar(x, 4, 7, 20, steel) }
            for x: Float in [10, 30] { cap(x, 14, 5, copper) }
            stroke(9, 13, 31, 13, light)
        case 173:
            hub(20, 14, 12)
            cap(20, 14, 7, steel)
            bar(17, 4, 6, 7, brass)
            bar(18, 5, 4, 2, light)
        case 174:
            for x: Float in [5, 23] {
                housing(x, 6, 12, 16)
                stud(x + 6, 14)
            }
            shaft(20, 2, 20, 26)
            for y: Float in [4, 12, 20] { bar(16, y, 8, 5, copper) }
        case 175:
            for y: Float in [6, 22] { stroke(3, y, 37, y, steel, 3) }
            for i in 0..<4 {
                let x = 4 + Float(i) * 8
                let y: Float = i.isMultiple(of: 2) ? 6 : 22
                shaft(x, y, x + 8, 28 - y)
                stud(x, y)
            }
            stud(36, 6)
        case 176:
            ring(&out, 20, 14, 10, steel, width: 4)
            ring(&out, 20, 14, 9, teal, width: 2)
            stud(20, 14)
        case 177:
            for s: Float in [-1, 1] {
                bar(9, 13 + s * 8, 21, 3, steel)
                stroke(12, 14 + s * 8, 22, 14 + s * 2, copper, 3)
                cap(18, 14 + s * 6, 2, brass)
            }
        case 178:
            housing(6, 4, 28, 20)
            shaft(6, 14, 34, 14)
            for i in 0..<6 {
                let x = Float(i) * 4 + 9
                let fixed = i.isMultiple(of: 2)
                bar(x, fixed ? 5 : 8, 2, 6, fixed ? steel : brass)
                bar(x, fixed ? 17 : 14, 2, 6, fixed ? steel : brass)
            }
        case 179, 181:
            let lift = id == 181
            for s: Float in [-1, 1] {
                if lift { stroke(20 + 5 * s, 7, 20 + 5 * s, 21, steel, 2) }
                else { stroke(9, 14 + 5 * s, 31, 14 + 5 * s, steel, 2) }
            }
            for s: Float in [-1, 1] {
                let x: Float = lift ? 20 : 20 + 11 * s
                let y: Float = lift ? 14 + 7 * s : 14
                hub(x, y, 5)
                stud(x, y)
            }
            if lift {
                for y: Float in [6, 13, 20] { bar(25, y, 6, 4, copper) }
            } else {
                for x: Float in [10, 19, 28] { bar(x, 4, 5, 5, copper) }
            }
        case 182...185:
            bar(5, 21, 30, 4, steel)
            bar(6, 6, 5, 16, copper)
            switch id {
            case 182:
                bar(10, 8, 5, 12, brass)
                bar(15, 11, 16, 6, teal)
                stroke(22, 20, 27, 15, light, 3)
                bar(30, 9, 4, 12, copper)
            case 183:
                shaft(8, 6, 24, 6)
                bar(19, 4, 9, 6, steel)
                winding(21, 13, 2, 4)
                bar(16, 17, 18, 4, teal)
            case 184:
                bar(6, 6, 22, 6, steel)
                stroke(25, 10, 28, 17, light, 3)
                bar(18, 17, 16, 4, copper)
            default:
                hub(18, 11, 8)
                stud(18, 11)
                bar(16, 19, 19, 2, teal)
            }
        case 186:
            shaft(8, 20, 15, 5)
            shaft(15, 5, 30, 11)
            for x: Float in [27, 33] { stroke(30, 11, x, 18, teal, 2) }
            stud(8, 20)
            stud(15, 5)
            stud(30, 11)
            bar(3, 21, 12, 4, steel)
        case 187, 188:
            let delta = id == 187
            let y: Float = delta ? 4 : 24
            bar(4, y - 2, 32, 4, steel)
            bar(12, 26 - y, 16, 4, brass)
            for s: Float in [-1, 1] {
                let x = 20 + 12 * s
                if delta {
                    shaft(x, y, x + 4 * s, 12)
                    for dx: Float in [-1, 1] { stroke(x + 4 * s + dx, 12, 20 + 5 * s + dx, 24, light) }
                    stud(x + 4 * s, 12)
                } else {
                    shaft(x, y, 20 - 6 * s, 4)
                    stroke(x, y, 20 + 6 * s, 4, teal, 3)
                }
                stud(x, y)
            }
        case 189, 190:
            for x: Float in [5, 30] { bar(x, 5, 5, 18, steel) }
            if id == 189 {
                stroke(9, 8, 31, 20, light, 2)
                stroke(9, 20, 31, 8, brass, 2)
            } else {
                stroke(9, 14, 20, 5, copper, 2.5)
                stroke(20, 5, 31, 14, copper, 2.5)
                shaft(20, 5, 20, 22)
                stud(20, 5)
            }
        case 191:
            for i in 0..<6 {
                let x = 5 + Float(i) * 5
                let h: Float = i.isMultiple(of: 2) ? 5 : 10
                stroke(x, h, x + 5, 15 - h, brass)
                stroke(x, h, x + 2, 28 - h, steel, 3)
                stroke(x + 2, 28 - h, x + 7, 13 + h, light)
            }
        case 192:
            blades(20, 14, 13, 7, 0.88, 5)
            cap(20, 14, 2.5 + 6 * level, dark)
        case 193...198:
            housing(7, 4, 26, 20)
            for y: Float in [8, 20] { winding(10, y, 7, 3) }
            shaft(5, 14, 35, 14)
            switch id {
            case 193:
                bar(10, 10, 4, 8, steel)
                bar(17, 11, 10, 6, copper)
            case 194: blades(20, 14, 8, 4, 0, 3)
            case 195:
                for x: Float in [14, 18, 22, 26] { stroke(x, 10, x - 2, 18, teal, 2) }
            case 196:
                hub(20, 14, 8)
                stroke(15, 14, 20, 14, copper, 4)
                stroke(20, 14, 25, 14, teal, 4)
            case 197: wheel(&out, 20, 14, 8, teeth: 10)
            default:
                hub(27, 14, 7)
                let angle = -3.6 + 4.08 * secondary
                stroke(27, 14, 27 + 5 * cos(angle), 14 + 5 * sin(angle), light)
                stud(27, 14)
                bar(34, 10, 3, 8, teal)
            }
        case 199:
            bar(5, 5, 30, 4, teal)
            bar(5, 20, 30, 4, steel)
            winding(12, 14, 5, 4)
        case 200:
            housing(6, 5, 20, 18)
            winding(8, 14, 5, 7)
            shaft(15, 14, 34, 14)
            bar(32, 8, 4, 12, teal)
        default: break
        }
    }
}
