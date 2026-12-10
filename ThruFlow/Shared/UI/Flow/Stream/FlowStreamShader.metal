#include <metal_stdlib>
using namespace metal;

static float hash21(float2 value) {
    value = fract(value * float2(123.34, 456.21));
    value += dot(value, value + 45.32);
    return fract(value.x * value.y);
}

static half4 ribbonColor(
    int index,
    half4 color0,
    half4 color1,
    half4 color2,
    half4 color3,
    half4 color4,
    half4 color5,
    half4 color6
) {
    switch (index) {
        case 0: return color0;
        case 1: return color1;
        case 2: return color2;
        case 3: return color3;
        case 4: return color4;
        case 5: return color5;
        default: return color6;
    }
}

// `reveal` is the same for every pixel of a frame, so these branches are
// coherent on the GPU. At the end points only one variant has been evaluated:
// legacy for a new profile, daily for the rest of the day after the first Block.
static float revealMix(float legacyValue, float dailyValue, float reveal) {
    if (reveal <= 0.0) { return legacyValue; }
    if (reveal >= 1.0) { return dailyValue; }
    return mix(legacyValue, dailyValue, reveal);
}

static half4 revealMix(half4 legacyValue, half4 dailyValue, float reveal) {
    if (reveal <= 0.0) { return legacyValue; }
    if (reveal >= 1.0) { return dailyValue; }
    return mix(legacyValue, dailyValue, half(reveal));
}

[[ stitchable ]] half4 flowStream(
    float2 position,
    half4 sourceColor,
    float2 size,
    float time,
    float motionActivity,
    float progress,
    float identityReveal,
    float volume,
    float detail,
    float depth,
    float glowStrength,
    float waveFrequency,
    float turbulence,
    float impulse,
    float restRequestProgress,
    float regularBreakProgress,
    float longBreakProgress,
    float breakStyle,
    float topology,
    float dailyBend,
    float dailySpacing,
    float paletteRotation,
    half4 color0,
    half4 color1,
    half4 color2,
    half4 color3,
    half4 color4,
    half4 color5,
    half4 color6,
    half4 previousColor0,
    half4 previousColor1,
    half4 previousColor2,
    half4 previousColor3,
    half4 previousColor4,
    half4 previousColor5,
    half4 previousColor6,
    float paletteProgress,
    half4 backgroundColor,
    float darkMode
) {
    constexpr int ribbonCount = 7;
    float2 safeSize = max(size, float2(1.0));
    float2 uv = position / safeSize;
    // New colors enter from the left, with a soft moving boundary. Once the
    // sweep is over every pixel already shows the target palette, so the
    // per-pixel blend is only evaluated while a transition is running.
    if (paletteProgress < 1.0) {
        float paletteEdge = clamp(paletteProgress, 0.0, 1.0) * 1.3 - 0.15;
        half paletteMix = half(1.0 - smoothstep(paletteEdge - 0.15, paletteEdge + 0.15, uv.x));
        color0 = mix(previousColor0, color0, paletteMix);
        color1 = mix(previousColor1, color1, paletteMix);
        color2 = mix(previousColor2, color2, paletteMix);
        color3 = mix(previousColor3, color3, paletteMix);
        color4 = mix(previousColor4, color4, paletteMix);
        color5 = mix(previousColor5, color5, paletteMix);
        color6 = mix(previousColor6, color6, paletteMix);
    }
    float3 accumulated = float3(0.0);
    float3 haloAccumulated = float3(0.0);
    float accumulatedWeight = 0.0;
    float haloWeight = 0.0;
    float dailyReveal = smoothstep(0.0, 1.0, clamp(identityReveal, 0.0, 1.0));
    // Both variants are only needed while the daily identity is being revealed
    // (during the first Block). Outside of it, half of the work is skipped.
    bool usesLegacy = dailyReveal < 1.0;
    bool usesDaily = dailyReveal > 0.0;
    float restingAmount = step(0.5, breakStyle);
    float idleAmount = (1.0 - clamp(motionActivity, 0.0, 1.0))
        * (1.0 - restingAmount);
    float longBreakAmount = step(1.5, breakStyle);
    float requestEnvelope = restRequestProgress >= 0.0 && restRequestProgress <= 1.0
        ? sin(restRequestProgress * 3.14159)
        : 0.0;
    float regularBreakEnvelope = regularBreakProgress >= 0.0 && regularBreakProgress <= 1.0
        ? sin(regularBreakProgress * 3.14159)
        : 0.0;
    float longBreakEnvelope = longBreakProgress >= 0.0 && longBreakProgress <= 1.0
        ? sin(longBreakProgress * 3.14159)
        : 0.0;
    float longBreakBreath = 0.5;
    if (longBreakAmount > 0.5) {
        longBreakBreath += sin(time * 2.4) * 0.5;
    }

    // A new profile opens on the familiar neutral S-stream. The date/profile
    // topology is revealed continuously through the first Block, so Play never
    // replaces the current frame with a different picture.
    float legacySpine = 0.5;
    if (usesLegacy) {
        legacySpine += sin(uv.x * 3.14159 * 1.45 - time * 0.16) * 0.070;
        legacySpine += sin(uv.x * 6.28318 * 0.72 - time * 0.09) * 0.028;
    }

    float directionSign = dailyBend < 0.5 ? -1.0 : 1.0;
    float topologyPhase = topology * 6.2831853;
    float dailySpine = 0.5;
    if (usesDaily) {
        dailySpine += sin(uv.x * 4.10 + topologyPhase - time * 0.105) * mix(0.048, 0.082, topology);
        dailySpine += sin(uv.x * 7.15 - topologyPhase * 0.63 - time * 0.062) * 0.024 * directionSign;
        dailySpine += (uv.x - 0.5) * mix(-0.075, 0.075, dailyBend);
    }
    float spine = revealMix(legacySpine, dailySpine, dailyReveal);

    float envelopeDistance = abs(uv.y - spine);
    float legacyEnvelope = 1.0 - smoothstep(0.30, 0.46, envelopeDistance);
    float envelopeExpansion = regularBreakEnvelope * 0.018
        + longBreakEnvelope * 0.060
        + longBreakAmount * 0.012;
    float dailyEnvelope = 1.0 - smoothstep(
        0.31 + envelopeExpansion * 0.45,
        0.46 + envelopeExpansion,
        envelopeDistance
    );
    float envelope = mix(legacyEnvelope, dailyEnvelope, dailyReveal);
    // Keep the daily lanes close enough that every ribbon remains inside the
    // visible flow envelope while preserving clear gaps between their cores.
    float laneSpan = mix(0.33, 0.40, dailySpacing);

    // Ribbon-independent terms: evaluated once per pixel instead of per ribbon.
    float legacyDepthWave = usesLegacy ? sin(uv.x * 4.2 - time * 0.12) : 0.0;
    float dailyDepthWave = usesDaily ? sin(uv.x * 4.4 - time * 0.11 + topologyPhase) : 0.0;
    float restSpread = requestEnvelope * 0.022
        + regularBreakEnvelope * 0.034
        + longBreakEnvelope * 0.078
        + longBreakAmount * 0.012;
    float thicknessScale = 1.0
        + regularBreakEnvelope * 0.06
        + longBreakEnvelope * 0.18
        + longBreakAmount * 0.035;
    float haloReveal = mix(0.72, 1.0, progress);
    float haloStrength = mix(0.105, 0.230, glowStrength)
        * mix(0.86, 1.08, depth);
    float mistStrength = mix(0.020, 0.060, glowStrength);
    // The seventh ribbon has zero visibility until the daily identity appears.
    int visibleRibbonCount = usesDaily ? ribbonCount : ribbonCount - 1;

    for (int index = 0; index < visibleRibbonCount; index++) {
        float layer = float(index);
        float dailyLane = layer / float(ribbonCount - 1);
        int depthIndex = index % 3;
        float depthLane = float(depthIndex);

        float legacyLane = 0.0;
        float legacySeed = 0.0;
        float legacyPhase = 0.0;
        float legacyCenter = 0.0;
        float legacyThickness = 0.0;
        if (usesLegacy) {
            legacyLane = min(layer, 5.0) / 5.0;
            legacySeed = hash21(float2(layer + 1.0, 3.7));
            float legacyDepthSpeed = depthIndex == 0 ? 0.70 : (depthIndex == 1 ? 1.0 : 1.24);
            legacyPhase = time * mix(0.78, 1.22, legacySeed) * legacyDepthSpeed + layer * 0.91;

            float legacyPrimary = sin(uv.x * 6.28318 * waveFrequency - legacyPhase);
            float legacySecondary = sin(
                uv.x * 12.56636 * (0.72 + legacySeed * 0.34) - legacyPhase * 0.63
            );
            legacyCenter = legacySpine + mix(-0.245, 0.245, legacyLane);
            legacyCenter += (depthLane - 1.0) * legacyDepthWave * 0.018;
            legacyCenter += legacyPrimary * mix(0.035, 0.075, turbulence);
            legacyCenter += legacySecondary * 0.020 * turbulence * detail;

            float legacyDepthScale = depthIndex == 0 ? 1.30 : (depthIndex == 1 ? 0.92 : 0.58);
            legacyThickness = mix(0.070, 0.105, volume) * legacyDepthScale;
        }

        float dailyPhase = 0.0;
        float dailyCenter = 0.0;
        float dailyThickness = 0.0;
        if (usesDaily) {
            float dailySeed = hash21(float2(layer + 1.0, topology * 9.7 + 2.3));
            float dailyDepthSpeed = depthIndex == 0 ? 0.76 : (depthIndex == 1 ? 1.0 : 1.20);
            dailyPhase = time * mix(0.76, 1.18, dailySeed) * dailyDepthSpeed;
            dailyPhase += layer * mix(0.72, 1.12, topology);

            float dailyPrimary = sin(
                uv.x * 6.2831853 * waveFrequency
                    - dailyPhase
                    + topologyPhase * mix(-0.45, 0.45, dailyLane)
            );
            float dailySecondary = sin(
                uv.x * 12.5663706 * mix(0.68, 1.02, dailySeed)
                    - dailyPhase * 0.61
                    + dailyBend * 3.4
            );
            dailyCenter = dailySpine + mix(-laneSpan, laneSpan, dailyLane);
            dailyCenter += (depthLane - 1.0)
                * dailyDepthWave
                * mix(0.006, 0.025, depth);
            dailyCenter += dailyPrimary * mix(0.025, 0.060, turbulence);
            dailyCenter += dailySecondary * mix(0.006, 0.022, detail) * turbulence;

            // Daily ribbons should read as broad streams rather than hairlines.
            // Foreground lanes get the largest correction because their former
            // depth scale made them visually disappear on compact displays.
            float dailyDepthScale = depthIndex == 0 ? 1.20 : (depthIndex == 1 ? 0.98 : 0.78);
            dailyThickness = mix(0.044, 0.066, volume) * dailyDepthScale;
        }

        float center = revealMix(legacyCenter, dailyCenter, dailyReveal);
        // Idle keeps a small readable current instead of looking frozen. It
        // uses the same phase clock as the main stream, so the global 1.25x
        // speed change remains exact without changing render cadence.
        if (idleAmount > 0.5) {
            float idleCurrent = sin(
                uv.x * mix(15.0, 18.0, dailyReveal)
                    - time * 3.4
                    + layer * 0.83
            );
            center += idleCurrent * mix(0.0026, 0.0044, dailyReveal);
        }
        float laneDirection = dailyLane * 2.0 - 1.0;
        center += laneDirection * restSpread;
        if (longBreakAmount > 0.5) {
            center += sin(
                uv.x * 6.28318
                    - time * 2.1
                    + layer * 0.72
            ) * mix(0.005, 0.014, longBreakBreath);
        }

        float thickness = revealMix(legacyThickness, dailyThickness, dailyReveal);
        thickness *= thicknessScale;
        float distanceToBand = abs(uv.y - center);
        float squaredDistance = distanceToBand * distanceToBand;
        float squaredThickness = max(thickness * thickness, 0.0001);

        float legacyBand = 0.0;
        float legacyHalo = 0.0;
        float legacyMist = 0.0;
        float legacyBrightness = 0.0;
        float legacyContribution = 0.0;
        half4 legacySelected = half4(0.0);
        if (usesLegacy) {
            legacyBand = 1.0 - smoothstep(thickness * 0.52, thickness, distanceToBand);
            float legacyGlow = 1.0 - smoothstep(thickness * 0.80, thickness * 1.90, distanceToBand);
            legacyHalo = exp(-squaredDistance / (squaredThickness * 4.20));
            legacyMist = exp(-squaredDistance / (squaredThickness * 12.0));
            float legacyEdgeLight = smoothstep(thickness * 0.62, thickness * 0.18, distanceToBand);

            float firstBlend = 0.5 + sin(uv.x * 4.8 + legacySeed * 6.28318 - time * 0.08) * 0.5;
            float secondBlend = 0.5 + sin(uv.x * 3.6 - legacySeed * 4.2 - time * 0.06) * 0.5;
            half4 firstPair = mix(color0, color1, half(firstBlend));
            half4 secondPair = mix(color2, color3, half(secondBlend));
            legacySelected = mix(
                firstPair,
                secondPair,
                half(fract(legacyLane + progress * 0.45))
            );

            float legacyCurrent = 0.92
                + sin(uv.x * mix(15.0, 26.0, detail) - legacyPhase * 0.70) * 0.08 * detail;
            float legacyDepthOpacity = depthIndex == 0 ? 0.17 : (depthIndex == 1 ? 0.25 : 0.32);
            legacyBrightness = (0.92 + legacyEdgeLight * 0.34 + progress * 0.10)
                * legacyCurrent;
            legacyContribution = legacyBand * legacyDepthOpacity;
            legacyContribution += legacyGlow * mix(0.020, 0.045, detail);
        }

        float dailyBand = 0.0;
        float dailyHalo = 0.0;
        float dailyMist = 0.0;
        float dailyBrightness = 0.0;
        float dailyContribution = 0.0;
        half4 dailySelected = half4(0.0);
        if (usesDaily) {
            dailyBand = 1.0 - smoothstep(thickness * 0.44, thickness, distanceToBand);
            float dailyGlow = 1.0 - smoothstep(thickness * 0.72, thickness * 2.20, distanceToBand);
            dailyHalo = exp(-squaredDistance / (squaredThickness * 5.00));
            dailyMist = exp(-squaredDistance / (squaredThickness * 14.0));
            float dailyEdgeLight = smoothstep(thickness * 0.66, thickness * 0.16, distanceToBand);

            int colorIndex = (index + int(paletteRotation * float(ribbonCount))) % ribbonCount;
            dailySelected = ribbonColor(
                colorIndex,
                color0,
                color1,
                color2,
                color3,
                color4,
                color5,
                color6
            );

            float dailyCurrent = 0.94
                + sin(uv.x * mix(13.0, 25.0, detail) - dailyPhase * 0.72) * 0.06 * detail;
            float dailyDepthOpacity = depthIndex == 0 ? 0.20 : (depthIndex == 1 ? 0.28 : 0.35);
            float dailyProgressReveal = mix(0.58, 1.0, progress);
            dailyProgressReveal *= mix(0.78, 1.0, 1.0 - abs(dailyLane - 0.5) * 2.0);
            dailyBrightness = (
                0.88 + dailyEdgeLight * mix(0.18, 0.34, depth)
            ) * dailyCurrent;
            dailyContribution = dailyBand * dailyDepthOpacity * dailyProgressReveal;
            dailyContribution += dailyGlow
                * mix(0.010, 0.048, glowStrength)
                * dailyProgressReveal;
        }

        half4 selected = revealMix(legacySelected, dailySelected, dailyReveal);
        float brightness = revealMix(legacyBrightness, dailyBrightness, dailyReveal);
        if (idleAmount > 0.5) {
            float idleCurrentLight = 0.5 + sin(
                uv.x * 12.0
                    - time * 4.2
                    + layer * 0.91
            ) * 0.5;
            brightness *= 1.0 + (idleCurrentLight - 0.5) * 0.075;
        }
        float contribution = revealMix(legacyContribution, dailyContribution, dailyReveal);
        float layerVisibility = index < 6 ? 1.0 : dailyReveal;
        contribution *= layerVisibility;
        float band = revealMix(legacyBand, dailyBand, dailyReveal);
        float halo = revealMix(legacyHalo, dailyHalo, dailyReveal);
        float mist = revealMix(legacyMist, dailyMist, dailyReveal);
        float haloContribution = (
            max(halo - band * 0.56, 0.0) * haloStrength
                + mist * mistStrength
        ) * haloReveal * layerVisibility;

        accumulated += float3(selected.rgb) * brightness * contribution;
        haloAccumulated += float3(selected.rgb) * brightness * haloContribution;
        accumulatedWeight += contribution;
        haloWeight += haloContribution;
    }

    float legacyAmbientBlend = usesLegacy
        ? 0.5 + sin(uv.x * 3.4 - time * 0.045) * 0.5
        : 0.0;
    float dailyAmbientBlend = usesDaily
        ? 0.5 + sin(uv.x * 3.1 + topologyPhase - time * 0.040) * 0.5
        : 0.0;
    float ambientBlend = revealMix(legacyAmbientBlend, dailyAmbientBlend, dailyReveal);
    half4 ambientPair = mix(color0, color2, half(ambientBlend));
    half4 ambientAccent = mix(color1, color3, half(1.0 - ambientBlend));
    float ambientAccentMix = mix(0.34, 0.28, dailyReveal);
    float3 ambientColor = float3(
        mix(ambientPair, ambientAccent, half(ambientAccentMix)).rgb
    );
    float legacyAmbientStrength = mix(0.090, 0.145, progress);
    float dailyAmbientStrength = mix(0.045, 0.105, progress);
    float ambientStrength = mix(legacyAmbientStrength, dailyAmbientStrength, dailyReveal);
    float ambientField = mix(
        mix(0.72, 1.0, envelope),
        mix(0.62, 1.0, envelope),
        dailyReveal
    );

    float legacyShimmer = usesLegacy
        ? 0.96 + sin((uv.x + uv.y) * 10.0 - time * 0.42) * 0.04 * detail
        : 0.0;
    float dailyShimmer = usesDaily
        ? 0.97 + sin((uv.x + uv.y) * mix(8.0, 14.0, detail) - time * 0.32) * 0.03 * detail
        : 0.0;
    float shimmer = revealMix(legacyShimmer, dailyShimmer, dailyReveal);
    float3 rendered = (
        accumulated * envelope
            + haloAccumulated * mix(1.08, 1.42, glowStrength)
            + ambientColor * ambientStrength * ambientField
    ) * shimmer;

    if (impulse >= 0.0 && impulse <= 1.0) {
        float pulseDistance = abs(uv.x - impulse);
        float pulse = exp(-pulseDistance * pulseDistance * 180.0) * sin(impulse * 3.14159);
        rendered += rendered * pulse * mix(0.38, 0.34, dailyReveal);
    }

    if (restRequestProgress >= 0.0 && restRequestProgress <= 1.0) {
        // Rest intent travels against the normal completion pulse. It reads as
        // an immediate release, not as confirmation that rest has started.
        float releaseCenter = 1.0 - restRequestProgress;
        float releaseDistance = abs(uv.x - releaseCenter);
        float releaseWave = exp(-releaseDistance * releaseDistance * 120.0)
            * requestEnvelope;
        rendered += rendered * releaseWave * 0.30;
        rendered += ambientColor * releaseWave * 0.045;
    }

    if (regularBreakProgress >= 0.0 && regularBreakProgress <= 1.0) {
        float exhaleDistance = abs(uv.x - 0.5);
        float exhaleCenter = regularBreakProgress * 0.62;
        float exhaleWave = exp(
            -(exhaleDistance - exhaleCenter)
                * (exhaleDistance - exhaleCenter)
                * 105.0
        ) * regularBreakEnvelope;
        rendered += rendered * exhaleWave * 0.22;
        rendered += ambientColor * exhaleWave * 0.035;
    }

    if (longBreakProgress >= 0.0 && longBreakProgress <= 1.0) {
        float fanDistance = abs(uv.x - 0.5);
        float fanCenter = longBreakProgress * 0.68;
        float fanWave = exp(
            -(fanDistance - fanCenter)
                * (fanDistance - fanCenter)
                * 72.0
        ) * longBreakEnvelope;
        float centerBloom = exp(
            -dot(
                float2((uv.x - 0.5) * 1.25, uv.y - spine),
                float2((uv.x - 0.5) * 1.25, uv.y - spine)
            ) * 18.0
        ) * longBreakEnvelope;
        rendered += rendered * fanWave * 0.42;
        rendered += ambientColor * (fanWave * 0.10 + centerBloom * 0.07);
    }

    float regularRestAmount = clamp(restingAmount - longBreakAmount, 0.0, 1.0);
    rendered *= 1.0
        - regularRestAmount * 0.018
        + longBreakAmount * mix(0.025, 0.065, longBreakBreath);

    float peak = max(max(rendered.r, rendered.g), rendered.b);
    float compressionThreshold = mix(0.90, 0.88, dailyReveal);
    if (peak > compressionThreshold) {
        float compressedPeak = compressionThreshold
            + mix(0.07, 0.08, dailyReveal)
                * (1.0 - exp(-(peak - compressionThreshold) * mix(1.7, 1.6, dailyReveal)));
        rendered *= compressedPeak / peak;
    }

    float3 background = float3(backgroundColor.rgb);
    float3 composited;

    if (darkMode > 0.5) {
        composited = background + rendered;
    } else {
        float legacyCoverage = clamp(
            accumulatedWeight * envelope * 1.18
                + haloWeight * 0.42
                + ambientStrength * ambientField * 0.22,
            0.045,
            0.82
        );
        float dailyCoverage = clamp(
            accumulatedWeight * envelope * 1.55
                + haloWeight * 0.52
                + ambientStrength * ambientField * 0.30,
            0.035,
            0.80
        );
        float coverage = mix(legacyCoverage, dailyCoverage, dailyReveal);
        float3 normalizedStream = accumulated / max(accumulatedWeight, 0.001);
        float3 legacyStreamInk = clamp(
            normalizedStream + rendered * 0.30,
            float3(0.0),
            float3(0.84)
        );
        float3 dailyStreamInk = clamp(
            normalizedStream * 0.70 + rendered * 0.34,
            float3(0.0),
            float3(0.80)
        );
        float3 streamInk = mix(legacyStreamInk, dailyStreamInk, dailyReveal);
        composited = mix(background, streamInk, coverage);
    }

    return half4(half3(clamp(composited, float3(0.0), float3(1.0))), half(1.0));
}


// Native Mac entry points reuse the exact SwiftUI stitchable shader above.
// Each float4 slot corresponds to one explicit flowStream argument.
vertex float4 flowStreamVertex(uint vertexID [[vertex_id]]) {
    constexpr float2 vertices[] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    return float4(vertices[vertexID], 0, 1);
}

fragment half4 flowStreamFragment(
    float4 position [[position]], constant float4 *u [[buffer(0)]]
) {
    float2 point = position.xy * u[0].xy / max(u[0].zw, float2(1));
    return flowStream(
        point, half4(0), u[0].xy,
        u[1].x, u[2].x, u[3].x, u[4].x, u[5].x,
        u[6].x, u[7].x, u[8].x, u[9].x, u[10].x,
        u[11].x, u[12].x, u[13].x, u[14].x, u[15].x,
        u[16].x, u[17].x, u[18].x, u[19].x,
        half4(u[20]), half4(u[21]), half4(u[22]), half4(u[23]),
        half4(u[24]), half4(u[25]), half4(u[26]),
        half4(u[27]), half4(u[28]), half4(u[29]), half4(u[30]),
        half4(u[31]), half4(u[32]), half4(u[33]),
        u[34].x, half4(u[35]), u[36].x
    );
}
