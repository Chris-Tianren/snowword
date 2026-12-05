import Metal
import simd

/// Immutable resources are shared across visits. The writable relief belongs to the canvas.
final class SnowfieldMaterial {
    static let pixelFormat: MTLPixelFormat = .bgra8Unorm
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let noise: MTLTexture

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw SetupError.unavailable
        }
        self.device = device
        self.queue = queue
        let library = try device.makeLibrary(source: Self.shader, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "snowfieldVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "snowfieldFragment")
        descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)

        let size = 128
        let texture = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size,
                                                               height: size, mipmapped: false)
        texture.usage = .shaderRead
        guard let noise = device.makeTexture(descriptor: texture) else { throw SetupError.unavailable }
        var seed: UInt32 = 0x764b912d
        let bytes = (0..<(size * size * 4)).map { _ -> UInt8 in
            seed = 1664525 &* seed &+ 1013904223
            return UInt8(truncatingIfNeeded: seed >> 24)
        }
        bytes.withUnsafeBytes {
            noise.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0,
                          withBytes: $0.baseAddress!, bytesPerRow: size * 4)
        }
        self.noise = noise
    }

    func encode(in encoder: MTLRenderCommandEncoder, relief: MTLTexture, extent: CGSize) {
        var size = SIMD2(Float(extent.width), Float(extent.height))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(relief, index: 0)
        encoder.setFragmentTexture(noise, index: 1)
        encoder.setFragmentBytes(&size, length: MemoryLayout.size(ofValue: size), index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    enum SetupError: Error { case unavailable }

    // The SPM executable and packaged app compile the same shader source.
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Vertex {
        float4 position [[position]];
        float2 uv;
    };

    vertex Vertex snowfieldVertex(uint id [[vertex_id]]) {
        const float2 positions[] = { {-1, -1}, {3, -1}, {-1, 3} };
        float2 p = positions[id];
        return {float4(p, 0, 1), p * float2(0.5, -0.5) + 0.5};
    }

    float4 snowNoise(texture2d<float> noise, float2 p) {
        constexpr sampler sampleNoise(coord::normalized, address::repeat, filter::linear);
        float2 f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        return noise.sample(sampleNoise, (floor(p) + f + 0.5) / 128.0) - 0.5;
    }

    fragment half4 snowfieldFragment(Vertex in [[stage_in]],
                                     texture2d<float> relief [[texture(0)]],
                                     texture2d<float> noise [[texture(1)]],
                                     constant float2 &size [[buffer(0)]]) {
        constexpr sampler sampleRelief(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 p = in.uv * size;
        float2 step = max(fwidth(p), float2(0.001));
        // Rotate the noise domains to keep the fine grains from following the screen axes.
        float2 a = float2(dot(p, float2(0.87, 0.5)), dot(p, float2(-0.5, 0.87)));
        float2 b = float2(dot(p, float2(0.97, -0.25)), dot(p, float2(0.25, 0.97)));
        float4 drifts = snowNoise(noise, a * 0.0036 + float2(8.1, 17.7));
        float4 rolls = snowNoise(noise, b * 0.0105 + float2(3.7, 15.3));
        float4 tufts = snowNoise(noise, a * 0.041 + rolls.gb);
        float4 grains = snowNoise(noise, b * 0.38 + tufts.gb * 0.57);
        float4 powder = snowNoise(noise, a * 0.89 + float2(5.3, 20.5));
        float fine = 1.0 - smoothstep(0.7, 1.7, max(step.x, step.y));

        float2 roughEdge = grains.gb * 1.3 + tufts.gb * 1.6;
        float track = relief.sample(sampleRelief, (p + roughEdge) / size).r;
        float compacted = smoothstep(0.2, 5.6, -track);
        // The lip facing the light shelters part of the bed. Sample the joined
        // relief so an erased wall can no longer cast a stripe across a crossing.
        float2 lightward = float2(-0.64, -0.77);
        float2 uv = (p + roughEdge) / size;
        float nearLip = relief.sample(sampleRelief, uv + lightward * 3.5 / size).r;
        float farLip = relief.sample(sampleRelief, uv + lightward * 9.0 / size).r;
        float horizon = max((nearLip - track) / 3.5, (farLip - track) / 9.0);
        float shelter = smoothstep(0.18, 0.98, horizon);
        float height = drifts.r * 23.0 + rolls.r * 6.6 + tufts.r * 0.95
                     + grains.r * (0.19 - 0.08 * compacted) + powder.r * 0.045 * fine + track;
        float3 normal = normalize(float3(-dfdx(height) / step.x, -dfdy(height) / step.y, 1.0));

        float3 light = normalize(float3(-0.51, -0.61, 0.74));
        float slopeLight = dot(normal, light) - light.z;
        float shade = drifts.g * 0.048 + drifts.r * 0.020 + rolls.a * 0.028;
        shade += slopeLight * 0.33 + grains.a * 0.03 + powder.g * (0.014 + 0.018 * fine);
        float glint = smoothstep(0.38, 0.49, powder.a) * smoothstep(0.03, 0.45, grains.b);
        shade += glint * (0.026 + fine * 0.026) * (1.0 - 0.6 * compacted);
        float3 color = float3(0.927, 0.948, 0.968) + shade * float3(1.13, 1.03, 0.85);
        color -= compacted * float3(0.108, 0.087, 0.060);
        color -= shelter * float3(0.099, 0.081, 0.057);
        return half4(half3(clamp(color, 0.0, 1.0)), 1.0h);
    }
    """
}
