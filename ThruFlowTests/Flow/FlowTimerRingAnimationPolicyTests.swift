import Testing
@testable import ThruFlow

@MainActor
struct FlowTimerRingAnimationPolicyTests {
    @Test func ordinaryClockTicksAndInitialMountDoNotAnimateOnMac() {
        var policy = FlowTimerRingAnimationPolicy()
        #expect(!policy.animatesProgress(mode: .twentyFiveFive, at: 100))
        policy.observe(mode: .twentyFiveFive, at: 100)
        #expect(!policy.animatesProgress(mode: .twentyFiveFive, at: 101))
        policy.observe(mode: .twentyFiveFive, at: 101)
        #expect(!policy.animatesProgress(mode: .twentyFiveFive, at: 102))
    }

    @Test func modeChangeAnimatesBeforeObservationAndIncludesOverlappingTick() {
        var policy = FlowTimerRingAnimationPolicy()
        policy.observe(mode: .twentyFiveFive, at: 100)
        #expect(policy.animatesProgress(mode: .fiftyTen, at: 101))
        policy.observe(mode: .fiftyTen, at: 101)
        #expect(policy.animatesProgress(mode: .fiftyTen, at: 101.30))
        #expect(!policy.animatesProgress(mode: .fiftyTen, at: 101.39))
        #expect(!policy.animatesProgress(mode: .fiftyTen, at: 102))
    }

    @Test func rapidModeSelectionKeepsTheLatestFullTransitionWindow() {
        var policy = FlowTimerRingAnimationPolicy()
        policy.observe(mode: .twentyFiveFive, at: 100)
        policy.observe(mode: .fiftyTen, at: 101)
        policy.observe(mode: .sprint, at: 101.20)
        #expect(policy.animatesProgress(mode: .sprint, at: 101.50))
        #expect(!policy.animatesProgress(mode: .sprint, at: 101.59))
        #expect(!policy.animatesProgress(mode: .sprint, at: 10_000))
    }

    @Test func defaultCallersKeepLegacyProgressAnimation() {
        var policy = FlowTimerRingAnimationPolicy()
        #expect(policy.animatesProgress(mode: nil, at: 100))
        policy.observe(mode: .fiftyTen, at: 100)
        policy.observe(mode: nil, at: 101)
        #expect(policy.animatesProgress(mode: nil, at: 1_000))
        #expect(!policy.animatesProgress(mode: .sprint, at: 1_000))
    }
}
