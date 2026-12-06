import CoreVideo
import Foundation

/// Local appearance between two Vision tips in the original, unmirrored camera buffer.
enum AirPinchContact {
    case gap, joined, uncertain

    static func measure(in buffer: CVPixelBuffer, joints: [AirJoint: AirLandmark]) -> Self {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer,.readOnly) == kCVReturnSuccess else { return .uncertain }
        defer { CVPixelBufferUnlockBaseAddress(buffer,.readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return .uncertain }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        func pixelPoint(_ key: AirJoint) -> SIMD2<Double>? {
            guard let j = joints[key], j.confidence >= 0.4 else { return nil }
            return SIMD2(j.position.x*Double(width)-0.5,(1-j.position.y)*Double(height)-0.5)
        }
        func color(_ p: SIMD2<Double>) -> SIMD3<Double>? {
            guard p.x >= 0, p.y >= 0, p.x < Double(width-1), p.y < Double(height-1) else { return nil }
            let x = Int(p.x), y = Int(p.y)
            let f = p - SIMD2(Double(x),Double(y))
            func read(_ i: Int) -> SIMD3<Double> { SIMD3(Double(bytes[i]),Double(bytes[i+1]),Double(bytes[i+2])) }
            let i = y*stride + x*4
            let top = read(i)*(1-f.x) + read(i+4)*f.x
            let bottom = read(i+stride)*(1-f.x) + read(i+stride+4)*f.x
            return top*(1-f.y) + bottom*f.y
        }
        guard let index = pixelPoint(.indexTip), let thumb = pixelPoint(.thumbTip),
              let dip = pixelPoint(.indexDIP), let ip = pixelPoint(.thumbIP) else { return .uncertain }
        let delta = thumb-index
        let length = hypot(delta.x,delta.y)
        guard length >= 2, length < min(hypot(index.x-dip.x,index.y-dip.y),
                                         hypot(thumb.x-ip.x,thumb.y-ip.y)) else { return .uncertain }
        // Reference each finger just inside its pad. Compare against the local scene on
        // either side of the gap, so the test adapts to both lighting and skin tone.
        guard let a = color(index+(dip-index)*0.22), let b = color(thumb+(ip-thumb)*0.22) else { return .uncertain }
        func padDistance(_ c: SIMD3<Double>) -> Double {
            // Light can shade the two pads differently. Intermediate shades are
            // consistent with contact anywhere along the segment between their colors.
            let axis = b-a, delta = c-a
            let t = max(0,min(1,(delta*axis).sum()/max(1,(axis*axis).sum())))
            let residual = delta-axis*t
            return max(abs(residual.x),abs(residual.y),abs(residual.z))
        }
        let center = (index+thumb)*0.5, normal = SIMD2(-delta.y,delta.x)
        let flanks = [-1.0,1.0].compactMap { sign -> Double? in
            let samples = [1.4,2.0,2.6].compactMap { color(center+normal*(sign*$0)) }.map(padDistance).sorted()
            return samples.count == 3 ? samples[1] : nil
        }
        guard let contrast = flanks.max(), contrast >= 10 else { return .uncertain }
        let distances = [0.15,0.33,0.50,0.67,0.85].compactMap { color(index+delta*$0) }.map(padDistance)
        guard distances.count == 5, let peak = distances.max() else { return .uncertain }
        // Reject even a narrow background-colored band. Texture or shading at
        // the pad edges can vary more than the majority of the samples.
        if peak < contrast*0.78 && distances.sorted()[2] < contrast*0.50 { return .joined }
        if distances.filter({ $0 > max(9,contrast*0.65) }).count >= 2 { return .gap }
        return .uncertain
    }
}
