#if os(macOS)
import os
import AppKit
import MetalKit
import SwiftUI

/// SwiftUI supplies semantic changes; MetalKit owns the display cadence.
struct MacFlowMetalStream: NSViewRepresentable {
    let resources: MacFlowMetalResources
    let state: FlowVisualState
    let appearance: DailyFlowAppearance
    let colors: [Color]
    let previousColors: [Color]
    let background: Color
    let isActive: Bool
    let mode: FlowMode
    let breakStyle: FlowStreamBreakStyle
    let paused: Bool
    let renderingEnabled: Bool
    let lowPower: Bool
    let dark: Bool
    let reduceMotion: Bool
    let paletteTransition: FlowPaletteTransition
    let reactionState: FlowStreamReactionState
    let impulseStartedAt: Date?
    let clock: FlowAnimationClock
    let label: String
    let value: String
    let onFailure: () -> Void

    func makeNSView(context: Context) -> MacFlowMetalView {
        MacFlowMetalView(resources: resources)
    }

    func updateNSView(_ view: MacFlowMetalView, context: Context) {
        // One float4 slot per original shader argument. Match the original
        // colorEffect's nonlinear sRGB working space (covered by pixel tests).
        var uniforms = [SIMD4<Float>](repeating: .zero, count: 37)
        let scalars: [Double] = [
            0, 0, isActive ? 1 : 0, state.progress, state.identityReveal,
            state.volume, state.detail, state.depth, state.glow,
            state.waveFrequency, state.turbulence, -1, -1, -1, -1,
            Double(breakStyle.rawValue), appearance.topology, appearance.bend,
            appearance.spacing, appearance.paletteRotation
        ]
        for (index, value) in scalars.enumerated() { uniforms[index].x = Float(value) }
        for (index, color) in (colors + previousColors).enumerated() {
            uniforms[20 + index] = Self.shaderColor(color, in: context.environment)
        }
        uniforms[35] = Self.shaderColor(background, in: context.environment)
        uniforms[36].x = dark ? 1 : 0
        view.updateAccessibility(label: label, value: value)
        view.update(self, uniforms: uniforms)
    }

    static func dismantleNSView(_ view: MacFlowMetalView, coordinator: ()) { view.stop() }

    static func shaderColor(_ color: Color, in environment: EnvironmentValues) -> SIMD4<Float> {
        let value = color.resolve(in: environment)
        return SIMD4(value.red, value.green, value.blue, value.opacity)
    }
}

/// A failed pipeline selects the original SwiftUI renderer instead.
@MainActor
final class MacFlowMetalResources {
    static let shared: MacFlowMetalResources? = MacFlowMetalResources()
    static let pixelFormat: MTLPixelFormat = .bgra8Unorm
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let vertex = library.makeFunction(name: "flowStreamVertex"),
              let fragment = library.makeFunction(name: "flowStreamFragment"),
              let stream = library.makeFunction(name: "flowStream") else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        // Stitchable functions are visible functions; the native fragment must
        // explicitly link its callee rather than silently falling back at runtime.
        let linked = MTLLinkedFunctions()
        linked.functions = [stream]
        descriptor.fragmentLinkedFunctions = linked
        descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }
}

@MainActor
final class MacFlowMetalView: MTKView, MTKViewDelegate {
    private let resources: MacFlowMetalResources
    private var input: MacFlowMetalStream?
    private var uniforms = [SIMD4<Float>](repeating: .zero, count: 37)
    private var observer: NSObjectProtocol?
    private var stopped = false
    private var failed = false
    private var failureScheduled = false
    private var wasEligible = false
    private var awaitingFirstActiveFrame = false
    private var modeFrom = SIMD2<Float>.zero
    private var modeTo = SIMD2<Float>.zero
    private var modeStartedAt: TimeInterval?
    private let inFlight = DispatchSemaphore(value: 3)

    init(resources: MacFlowMetalResources) {
        self.resources = resources
        super.init(frame: .zero, device: resources.device)
        colorPixelFormat = MacFlowMetalResources.pixelFormat
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        framebufferOnly = true
        autoResizeDrawable = true
        enableSetNeedsDisplay = false
        isPaused = true
        delegate = self
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityIdentifier("flow.stream")
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // Preserve native parent gestures while exposing one accessible image.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func updateAccessibility(label: String, value: String) {
        if accessibilityLabel() != label { setAccessibilityLabel(label) }
        guard accessibilityValueDescription() != value else { return }
        let hadValue = accessibilityValue() != nil
        setAccessibilityValue(value)
        setAccessibilityValueDescription(value)
        if hadValue && window != nil {
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }

    func update(_ next: MacFlowMetalStream, uniforms: [SIMD4<Float>]) {
        let now = ProcessInfo.processInfo.systemUptime
        let current = modeValues(at: now)
        let target = SIMD2(Float(next.state.waveFrequency), Float(next.state.turbulence))
        if input == nil || next.paused {
            modeStartedAt = nil
            modeFrom = target
            modeTo = target
        } else if input?.mode != next.mode {
            modeFrom = current
            modeTo = target
            modeStartedAt = now
        }
        if input?.paused != next.paused { next.clock.suspend() }
        if next.isActive && input?.isActive != true { awaitingFirstActiveFrame = true }
        if !next.isActive { awaitingFirstActiveFrame = false }
        input = next
        self.uniforms = uniforms
        preferredFramesPerSecond = Int(1 / FlowRenderCadence.frameInterval(isActive: next.isActive, lowPower: next.lowPower))
        synchronizeVisibility(redrawPaused: false)
        if isPaused, eligible { draw() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let window {
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.synchronizeVisibility() }
            }
        }
        synchronizeVisibility()
    }

    private var eligible: Bool {
        guard !stopped, !failed, input?.renderingEnabled == true, let window else { return false }
        return window.isVisible && !window.isMiniaturized &&
            window.occlusionState.contains(.visible) && !NSApp.isHidden && !isHiddenOrHasHiddenAncestor
    }

    private func synchronizeVisibility(redrawPaused: Bool = true) {
        let eligible = self.eligible
        let becameEligible = eligible && !wasEligible
        wasEligible = eligible
        let pause = input?.paused != false || !eligible
        if pause != isPaused { input?.clock.suspend() }
        isPaused = pause
        if pause { input?.clock.suspend() }
        // A static Reduce Motion frame also needs to catch up after attachment
        // or occlusion, even when no new SwiftUI input arrives.
        if redrawPaused, pause, becameEligible { draw() }
    }

    func stop() {
        stopped = true
        isPaused = true
        input?.clock.suspend()
        input = nil
        delegate = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    private func modeValues(at now: TimeInterval) -> SIMD2<Float> {
        guard let start = modeStartedAt else { return modeTo }
        let progress = min(1, max(0, (now - start) / 0.8))
        if progress >= 1 { modeStartedAt = nil }
        let blend = Float(UnitCurve.easeInOut.value(at: progress))
        return modeFrom + (modeTo - modeFrom) * blend
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        if isPaused, eligible { draw() }
    }

    func draw(in view: MTKView) {
        guard eligible, let input, bounds.width > 0, bounds.height > 0,
              inFlight.wait(timeout: .now()) == .success else { return }
        // An absent drawable is normal while the window changes surfaces.
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable else {
            inFlight.signal()
            return
        }
        guard let command = resources.queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            inFlight.signal()
            scheduleFailure()
            return
        }
        let now = Date.now
        let uptime = ProcessInfo.processInfo.systemUptime
        uniforms[0] = SIMD4(Float(bounds.width), Float(bounds.height), Float(drawableSize.width), Float(drawableSize.height))
        uniforms[1].x = Float(input.clock.phase(at: uptime, visualState: input.state, isPaused: isPaused))
        let mode = modeValues(at: uptime)
        uniforms[9].x = mode.x
        uniforms[10].x = mode.y
        uniforms[11].x = Float(FlowStreamReactionTiming.progress(at: now, since: input.impulseStartedAt, duration: 1.8))
        uniforms[12].x = input.reduceMotion ? -1 : Float(input.reactionState.progress(for: .requested, at: now))
        uniforms[13].x = input.reduceMotion ? -1 : Float(input.reactionState.progress(for: .started(isLong: false), at: now))
        uniforms[14].x = input.reduceMotion ? -1 : Float(input.reactionState.progress(for: .started(isLong: true), at: now))
        uniforms[34].x = Float(input.paletteTransition.progress(at: now))
        encoder.setRenderPipelineState(resources.pipeline)
        uniforms.withUnsafeBytes { bytes in
            encoder.setFragmentBytes(bytes.baseAddress!, length: bytes.count, index: 0)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        command.present(drawable)
        let semaphore = inFlight
        command.addCompletedHandler { [weak self] buffer in
            semaphore.signal()
            if buffer.status == .error {
                Task { @MainActor [weak self] in self?.scheduleFailure() }
            }
        }
        command.commit()
        if awaitingFirstActiveFrame {
            awaitingFirstActiveFrame = false
            FlowPerformanceSignposts.signposter.emitEvent("MacFlowFirstActiveFrameSubmitted")
        }
    }

    private func scheduleFailure() {
        guard !failureScheduled, !failed, !stopped else { return }
        failureScheduled = true
        isPaused = true
        input?.clock.suspend()
        // draw() can be entered from updateNSView; publish fallback selection
        // in a later actor turn, never during a SwiftUI view update.
        Task { @MainActor [weak self] in self?.fail() }
    }

    private func fail() {
        guard !failed, !stopped else { return }
        failed = true
        isPaused = true
        input?.clock.suspend()
        input?.onFailure()
    }
}
#endif
