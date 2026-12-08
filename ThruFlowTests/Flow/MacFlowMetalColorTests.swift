#if os(macOS)
import AppKit
import Metal
import SwiftUI
import Testing
@testable import ThruFlow

@Suite(.serialized) @MainActor
struct MacFlowMetalColorTests {
    @Test func nativePixelsMatchTheOriginalSwiftUIShader() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let resources = try #require(MacFlowMetalResources.shared)
        for dark in [false, true] {
            for reveal in [0.0, 0.5, 1.0] {
                for scale in [1, 2] {
                    try comparePixels(resources: resources, dark: dark, reveal: reveal, scale: scale)
                }
            }
        }
    }

    private func comparePixels(
        resources: MacFlowMetalResources, dark: Bool, reveal: Double, scale: Int
    ) throws {
        let width = 128, height = 48
        let pixelWidth = width * scale, pixelHeight = height * scale
        let colors = [Color(red: 0.2, green: 0.5, blue: 0.8),
                      Color(red: 0.8, green: 0.35, blue: 0.15),
                      Color(red: 0.3, green: 0.7, blue: 0.4)]
        let palette = (0..<7).map { colors[$0 % colors.count] }
        let previous = (0..<7).map { colors[($0 + 1) % colors.count] }
        let background = dark ? Color(red: 0.025, green: 0.032, blue: 0.052)
                              : Color(red: 0.91, green: 0.93, blue: 0.96)
        // Fixed phase, mixed palettes and active transients exercise nonlinear
        // shader math; a constant color alone cannot detect the working space.
        let scalars: [Float] = [
            0, 1.234, 1, 0.4, Float(reveal), 0.58, 0.46, 0.5, 0.55, 0.96,
            0.62, 0.4, 0.5, 0.6, -1, 1, 0.6, 0.3, 0.7, 0.4
        ]
        var uniforms = [SIMD4<Float>](repeating: .zero, count: 37)
        var arguments = [Shader.Argument.float2(CGSize(width: width, height: height))]
        for index in 1..<20 {
            arguments.append(.float(scalars[index]))
            uniforms[index].x = scalars[index]
        }
        for (index, color) in (palette + previous).enumerated() {
            arguments.append(.color(color))
            uniforms[20 + index] = MacFlowMetalStream.shaderColor(color, in: EnvironmentValues())
        }
        arguments.append(.float(0.45))
        arguments.append(.color(background))
        arguments.append(.float(dark ? 1 : 0))
        let shader = Shader(function: ShaderLibrary.default.flowStream, arguments: arguments)
        let renderer = ImageRenderer(content: Rectangle().fill(background)
            .frame(width: CGFloat(width), height: CGFloat(height))
            .colorEffect(shader).compositingGroup())
        renderer.scale = CGFloat(scale)
        let image = try #require(renderer.cgImage)
        #expect(image.width == pixelWidth && image.height == pixelHeight)
        let expected = try rgba(image)

        uniforms[0] = SIMD4(Float(width), Float(height), Float(pixelWidth), Float(pixelHeight))
        uniforms[34].x = 0.45
        uniforms[35] = MacFlowMetalStream.shaderColor(background, in: EnvironmentValues())
        uniforms[36].x = dark ? 1 : 0
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: MacFlowMetalResources.pixelFormat,
            width: pixelWidth, height: pixelHeight, mipmapped: false
        )
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        let texture = try #require(resources.device.makeTexture(descriptor: descriptor))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let command = try #require(resources.queue.makeCommandBuffer())
        let encoder = try #require(command.makeRenderCommandEncoder(descriptor: pass))
        encoder.setRenderPipelineState(resources.pipeline)
        uniforms.withUnsafeBytes {
            encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        #expect(command.status == .completed)
        var actual = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
        texture.getBytes(&actual, bytesPerRow: pixelWidth * 4,
                         from: MTLRegionMake2D(0, 0, pixelWidth, pixelHeight), mipmapLevel: 0)
        var maximumDifference = 0
        for offset in stride(from: 0, to: actual.count, by: 4) {
            // Metal storage is BGRA, the comparison bitmap is sRGB RGBA.
            let rgba = [actual[offset + 2], actual[offset + 1], actual[offset], actual[offset + 3]]
            for channel in 0..<4 {
                maximumDifference = max(maximumDifference,
                    abs(Int(rgba[channel]) - Int(expected[offset + channel])))
            }
        }
        #expect(maximumDifference <= 2,
                "Pixel mismatch: dark=\(dark), reveal=\(reveal), scale=\(scale), max=\(maximumDifference)")
    }

    private func rgba(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try bytes.withUnsafeMutableBytes { storage in
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(
                data: storage.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }
}
#endif
