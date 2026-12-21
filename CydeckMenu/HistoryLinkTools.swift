import Foundation
import Swiftal

extension HistoryEngraving {
    /// Catalogue 001–066. The two shaft ends are shared by adjacent assemblies.
    func drawLink(_ id: Int, _ out: inout PrimitiveEmitter) {
        switch id {
        case 1...8: simpleMachine(id, &out)
        case 9...23: linkAssembly(id, &out)
        case 24...32: camFollower(id, &out)
        case 33...48: gearAssembly(id, &out)
        case 49...58: flexibleDrive(id, &out)
        case 59...66: shaftJoint(id, &out)
        default: break
        }
    }

    private func simpleMachine(_ id: Int, _ out: inout PrimitiveEmitter) {
        switch id {
        case 1: // Fulcrum and counterweighted lever
            rod(&out, 0, 14, 5, 7)
            rod(&out, 35, 21, 40, 14)
            rod(&out, 20, 14, 15, 24)
            rod(&out, 20, 14, 25, 24)
            rod(&out, 5, 7, 35, 21, width: 4)
            box(&out, 12, 23, 16, 3, steel)
            pin(&out, 20, 14, r: 3)
            pin(&out, 5, 7)
            pin(&out, 35, 21)
            disk(&out, 8, 8, 3.5, copper)
        case 2, 3:
            rod(&out, 0, 14, 8, 14)
            if id == 2 {
                rod(&out, 7, 23, 33, 6)
                line(&out, 7, 23, 33, 23, steel, width: 2)
                line(&out, 33, 6, 33, 23, steel, width: 2)
                disk(&out, 15, 12, 5, copper)
                pin(&out, 15, 12)
                rod(&out, 33, 14, 40, 14)
                rod(&out, 8, 14, 15, 12)
            } else {
                box(&out, 6, 8, 9, 12, steel)
                for sign: Float in [-1, 1] {
                    let y = 14 + sign * 8
                    rod(&out, 11, y, 32, 14)
                    rod(&out, 24, y, 36, 14)
                    pin(&out, 24, y)
                }
                rod(&out, 36, 14, 40, 14)
                pin(&out, 36, 14)
            }
        case 4:
            rod(&out, 0, 14, 40, 14)
            ring(&out, 20, 14, 11, brass, width: 2)
            rod(&out, 13, 6, 27, 22)
            rod(&out, 13, 22, 27, 6)
            disk(&out, 20, 14, 5.5, steel)
            pin(&out, 20, 14, r: 4)
        case 5...7:
            let r: Float = id == 7 ? 4.5 : 7
            let y: Float = id == 6 ? 18 : 10
            let top = y + (id == 6 ? r : -r)
            rod(&out, 0, 14, 20-r, 14)
            rod(&out, 20+r, 14, 40, 14)
            for x in [20-r, 20+r] {
                line(&out, x, top, x, id == 6 ? 4 : 23, light)
                box(&out, x-2, id == 6 ? 3 : 21, 4, 4, copper)
            }
            if id == 7 {
                ring(&out, 20, 20, r, teal, width: 2)
                pin(&out, 20, 20)
                box(&out, 14, 24, 12, 3, brass)
            }
            ring(&out, 20, y, r, brass, width: 2)
            rod(&out, 20, y, 20, id == 6 ? 25 : 2)
            pin(&out, 20, y, r: 2.5)
        case 8:
            rod(&out, 0, 14, 40, 14, width: 5)
            box(&out, 4, 6, 7, 16, copper)
            box(&out, 5, 7, 2, 14, light)
            for i in 0..<6 {
                let x = 13 + Float(i)*4
                line(&out, x, 18, x+3, 10, brass, width: 2)
            }
        default: break
        }
    }

    private func linkAssembly(_ id: Int, _ out: inout PrimitiveEmitter) {
        typealias Joint = (Float, Float)
        func linkage(_ points: Joint...) {
            for (a,b) in zip(points, points.dropFirst()) {
                rod(&out, a.0, a.1, b.0, b.1)
            }
            for p in points { pin(&out, p.0, p.1) }
        }
        rod(&out, 0, 14, 5, 14)
        rod(&out, 35, 14, 40, 14)
        switch id {
        case 9...12:
            let top: (Joint, Joint)
            switch id {
            case 9: top = ((10, 10), (29, 4))
            case 10: top = ((9, 8), (31, 20))
            case 11: top = ((14, 4), (25, 4))
            default: top = ((8, 5), (38, 5))
            }
            line(&out, 5, 14, 35, 14, steel, width: 2)
            if id < 11 { ring(&out, 7, 14, 5, copper) }
            if id == 10 { ring(&out, 33, 14, 6, teal) }
            linkage((5,14), top.0, top.1, (35,14))
            box(&out, 3, 17, 5, 3, steel)
            box(&out, 32, 17, 5, 3, steel)
        case 13:
            linkage((5,14), (12,5), (21,14), (12,23))
            rod(&out, 12, 23, 35, 14)
            pin(&out, 21, 14, r: 3)
        case 14:
            let y = 5 + 7 * level
            rod(&out, 20, 2, 20, y)
            box(&out, 30, 9, 7, 10, steel)
            linkage((5,14), (20,y), (35,14))
            box(&out, 28, 7, 10, 2, teal)
            box(&out, 28, 19, 10, 2, teal)
        case 15, 16, 17, 22:
            let crank: Joint = id == 17 ? (14, 11) : (16, 7)
            let cx: Float = id == 17 ? 14 : 11
            let cy: Float = id == 17 ? 11 : 14
            ring(&out, cx, cy, 8.5, copper, width: 2.3)
            rod(&out, 5, 14, 11, 14)
            box(&out, 29, 10, 8, 8, steel)
            box(&out, 28, 8, 11, 1.5, brass)
            box(&out, 28, 18.5, 11, 1.5, brass)
            if id == 16 {
                rod(&out, 19, 14, 34, 14)
                box(&out, 12, 3, 8, 22, teal)
                box(&out, 14, 5, 4, 18, dark)
            } else if id == 22 {
                rod(&out, 34, 14, 15, 4)
                rod(&out, 15, 4, 22, 24, width: 6)
                line(&out, 16, 6, 21, 21, dark, width: 2.5)
                pin(&out, 22, 24, r: 3)
            } else {
                rod(&out, crank.0, crank.1, 33, 14)
                pin(&out, 33, 14)
            }
            linkage((11,14), crank)
        case 18, 19:
            let lo: Float = id == 18 ? 23 : 19
            let hi: Float = id == 18 ? 5 : 9
            if id == 18 {
                box(&out, 4, 2, 32, 3, steel)
                box(&out, 4, 23, 32, 3, steel)
            } else {
                rod(&out, 12, 14, 24, 3)
                rod(&out, 24, 3, 35, 14)
                pin(&out, 24, 3)
            }
            linkage((5,14), (5,lo), (20,hi), (35,lo), (35,14))
            linkage((5,hi), (20,lo), (35,hi))
            pin(&out, 12.5, 14)
            pin(&out, 27.5, 14)
        case 20:
            linkage((5,14), (14,5), (26,23), (35,14))
            line(&out, 20, 3, 20, 25, teal)
            pin(&out, 20, 14, r: 3)
        case 21:
            linkage((5,14), (22,4), (35,14), (22,24), (5,14))
            linkage((22,4), (9,14), (22,24))
            ring(&out, 13, 14, 4, teal)
        case 23:
            linkage((5,14), (11,23), (19,5), (30,8), (35,14))
            pin(&out, 11, 23, r: 3.5)
            pin(&out, 19, 5, r: 3.5)
            line(&out, 35, 14, 38, 9, teal, width: 2)
            line(&out, 35, 14, 38, 19, teal, width: 2)
        default: break
        }
    }

    private func camFollower(_ id: Int, _ out: inout PrimitiveEmitter) {
        rod(&out, 0, 14, 40, 14)
        box(&out, 30, 9, 6, 10, steel)
        box(&out, 32, 10, 2, 8, light)
        if id == 26 {
            box(&out, 5, 5, 21, 18, copper)
            for x: Float in [6,13,20] {
                line(&out, x, 6, x+5, 22, brass, width: 3)
                line(&out, x+1, 7, x+6, 22, dark)
            }
            return
        }
        if id == 27 {
            box(&out, 4, 20, 23, 4, steel)
            rod(&out, 4, 20, 24, 6, width: 4)
            rod(&out, 24, 6, 24, 20)
            pin(&out, 15, 8, r: 3)
            rod(&out, 15, 5, 15, 1)
            return
        }
        let x: Float = id == 28 ? 14 : 12
        disk(&out, x, 14, 10, copper)
        ring(&out, x, 14, 9, brass)
        if id == 29 { // Snail, with a radial drop
            var last = SIMD2<Float>(17,14)
            for i in 1...12 {
                let t = Float(i) * .pi/6
                let radius = 5 + Float(i) * 0.6
                let next = SIMD2<Float>(12 + cos(t) * radius, 14 + sin(t) * radius)
                line(&out, last.x,last.y,next.x,next.y, light, width: 2)
                last = next
            }
            line(&out, 17,14,last.x,last.y,light,width: 2)
        } else if id == 25 {
            ring(&out, 14, 14, 5, dark, width: 3)
            rod(&out, 19,14,34,14)
            pin(&out, 19,14)
        } else if id != 28 {
            disk(&out, 18, 10, 5.5, brass)
            disk(&out, 17, 10, 3, steel)
        }
        pin(&out, id == 28 ? 9 : 12, 14, r: 3)
        switch id {
        case 30: pin(&out, 26, 14, r: 4)
        case 31: rod(&out, 24, 5, 24, 23)
        case 32:
            rod(&out, 25, 9, 32, 23)
            pin(&out, 25, 9, r: 3)
            pin(&out, 32, 23)
        default: break
        }
    }

    private func gearAssembly(_ id: Int, _ out: inout PrimitiveEmitter) {
        rod(&out, 0, 14, 40, 14)
        switch id {
        case 34, 35, 39:
            box(&out, 6, 6, 28, 16, steel)
            for i in 0..<5 {
                let x = Float(i)*5 + 6
                if id == 35 {
                    line(&out, x,6,x+4,14,brass,width: 2.6)
                    line(&out, x,22,x+4,14,light,width: 2.6)
                } else {
                    let y: Float = id == 39 ? 10 : 6
                    line(&out, x,y,x+5,28-y,brass,width: 3.5)
                    line(&out, x+1,y,x+3,14,light,width: 1.2)
                }
            }
            if id == 39 { wheel(&out,20,21,6) }
        case 36, 45, 47, 48:
            ring(&out,20,14,12,brass,width: 2)
            if id == 45 {
                for (x,y): (Float,Float) in [(20,6),(13,18),(27,18)] {
                    ring(&out,x,y,3.5,teal)
                    pin(&out,x,y)
                }
                wheel(&out,20,14,4)
            } else if id == 48 {
                for x: Float in [15,25] { ring(&out,x,14,6,light,width: 2) }
                rod(&out,12,14,28,14)
                pin(&out,20,14)
            } else {
                wheel(&out,id == 36 ? 25 : 22,14,id == 36 ? 6 : 9)
                if id == 47 { pin(&out,20,14) }
            }
        case 37, 38, 46:
            for s: Float in [-1,1] {
                let x = 20+s*9
                let y: Float = id == 38 ? 14+s*3 : 14
                rod(&out,x+s*4,y-5,x+s*4,y+5,width: 6)
                for i in -2...2 {
                    let dy = Float(i)*2
                    line(&out,x+s*4,y+dy,x-s*3,y+dy*2.4,brass,width: 2)
                }
            }
            rod(&out,20,2,20,26)
            if id == 46 { pin(&out,20,21,r: 4) }
            pin(&out,20,7,r: 4)
        case 40:
            box(&out,2,22,36,4,steel)
            for x in 0..<9 { box(&out,Float(x)*4+3,19,2,4,brass) }
            wheel(&out,19,12,9)
        case 41:
            for i in -4...4 {
                let t = Float(i) * .pi/9
                line(&out,15,14,15+cos(t)*13,14+sin(t)*12,copper,width: 2.6)
                disk(&out,15+cos(t)*11,14+sin(t)*10,1.5,brass)
            }
            pin(&out,15,14,r: 4)
            pin(&out,32,14,r: 5)
        case 42:
            for i in 0..<12 {
                let t = Float(i)*Float.pi/6
                line(&out,20+cos(t)*12,14+sin(t)*6,20+cos(t)*16,14+sin(t)*9,brass,width: 3)
            }
            pin(&out,12,14,r: 4)
            pin(&out,28,14,r: 3)
        case 43:
            wheel(&out,8,14,6)
            wheel(&out,20,14,6)
            wheel(&out,32,14,6)
        default:
            wheel(&out,13,14,11,teeth: 12)
            wheel(&out,30,14,6)
            if id == 44 { wheel(&out,13,14,5) }
        }
    }

    private func flexibleDrive(_ id: Int, _ out: inout PrimitiveEmitter) {
        rod(&out,0,14,9,14)
        rod(&out,31,14,40,14)
        if id >= 57 {
            box(&out,8,6,24,16,steel)
            for x: Float in [8,32] { rod(&out,x,3,x,25,width: 4) }
            let windings = id == 57 ? 7 : 3
            for i in 0..<windings {
                let x = Float(i)*3+11
                line(&out,x,6,x+2,22,brass,width: 2)
            }
            line(&out,14,6,3,2,light)
            if id == 58 { line(&out,19,22,36,26,light) }
            return
        }
        let small: Float = id == 53 ? 4 : 7
        if id != 56 {
            for s: Float in [-1,1] {
                let start = 14 + s*small
                let end = 14 + s*(id == 50 ? -7 : 7)
                line(&out,9,start,31,end,brass,width: id == 51 ? 4 : 2)
                if id == 52 || id == 54 {
                    for i in 0..<5 {
                        let x = 12 + Float(i) * 4
                        if id == 52 {
                            box(&out, x - 1, end - s * 2 - 1.5, 2, 3, teal)
                        } else {
                            disk(&out, x, end, 1.6, light)
                        }
                    }
                }
            }
        } else {
            ring(&out,20,14,4,copper,width: 2)
        }
        if id == 55 { pin(&out,20,23,r: 4) }
        for x: Float in [9,31] {
            let r = x == 9 ? small : 7
            ring(&out,x,14,r,brass,width: 2)
            if id == 51 || id == 53 { ring(&out,x,14,r-2,teal) }
            pin(&out,x,14,r: 2.5)
        }
    }

    private func shaftJoint(_ id: Int, _ out: inout PrimitiveEmitter) {
        rod(&out,0,14,40,14,width: 5)
        for x: Float in [7,33] {
            box(&out,x-2,7,4,14,steel)
            box(&out,x-1,8,1,11,light)
        }
        switch id {
        case 59:
            for x: Float in [12,27] { box(&out,x,10,2,8,copper) }
        case 60...62:
            for x: Float in [12,23] { rod(&out,x,5,x,23,width: 5) }
            if id == 60 {
                for y: Float in [8,20] { rod(&out,11,y,26,y) }
            } else if id == 61 {
                for y: Float in [6,11,16] { box(&out,15,y,6,4,teal) }
            } else {
                box(&out,16,2,4,19,copper)
                pin(&out,18,8)
            }
        case 63...65:
            let joints: [Float] = id == 64 ? [13,27] : [20]
            for x in joints {
                if id == 65 { ring(&out,x,14,10,copper,width: 3) }
                rod(&out,x-6,9,x+6,19)
                rod(&out,x-6,19,x+6,9)
                rod(&out,x-6,9,x-6,19)
                rod(&out,x+6,9,x+6,19)
                pin(&out,x,14,r: 3)
            }
        case 66:
            for y: Float in [9,12,15,18] { box(&out,10,y,20,1.8,brass) }
            box(&out,24,6,6,16,copper)
            box(&out,26,7,1,12,light)
        default: break
        }
    }
}
