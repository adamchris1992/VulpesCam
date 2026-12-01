#include <metal_stdlib>
using namespace metal;

struct MonitoringUniforms {
    uint focusPeakingEnabled;
    float focusPeakingSensitivity;
    float3 peakingColor;

    uint falseColorEnabled;

    uint zebrasEnabled;
    float zebraSkinThreshold;
    float zebraHighlightThreshold;
    float zebraPhase;

    uint halationEnabled;
    float halationIntensity;

    uint filmGrainEnabled;
    float filmGrainIntensity;
};

inline float rec709Luma(float3 rgb) {
    return dot(rgb, float3(0.2126, 0.7152, 0.0722));
}

inline float hash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

kernel void vulpesMonitoringKernel(
    texture2d<float, access::read> inTexture [[texture(0)]],
    texture2d<float, access::write> outTexture [[texture(1)]],
    constant MonitoringUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outTexture.get_width();
    uint height = outTexture.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    float4 src = inTexture.read(gid);
    float3 rgb = src.rgb;
    float luma = rec709Luma(rgb);

    // 1. Subtle Halation (warm red-amber bloom on bright highlights)
    if (u.halationEnabled != 0 && u.halationIntensity > 0.001) {
        float3 bloom = float3(0.0);
        int2 offsets[4] = { int2(-3, 0), int2(3, 0), int2(0, -3), int2(0, 3) };
        for (int i = 0; i < 4; i++) {
            int2 coord = clamp(int2(gid) + offsets[i], int2(0), int2(width - 1, height - 1));
            float3 s = inTexture.read(uint2(coord)).rgb;
            float sl = rec709Luma(s);
            if (sl > 0.80) {
                bloom += s * (sl - 0.80);
            }
        }
        rgb += float3(1.0, 0.28, 0.08) * (bloom.r * 0.65 * u.halationIntensity);
        rgb = clamp(rgb, 0.0, 1.0);
        luma = rec709Luma(rgb);
    }

    // 2. Sensor-Matched Film Grain
    if (u.filmGrainEnabled != 0 && u.filmGrainIntensity > 0.001) {
        float n = hash12(float2(gid) + float2(u.zebraPhase * 17.0, u.zebraPhase * 31.0)) - 0.5;
        float midtoneWeight = 1.0 - abs(luma - 0.5) * 1.4;
        rgb = clamp(rgb + n * u.filmGrainIntensity * 0.14 * max(midtoneWeight, 0.25), 0.0, 1.0);
    }

    // 3. False Color (IRE Exposure Map)
    if (u.falseColorEnabled != 0) {
        if (luma < 0.05) {
            // Crushed blacks -> Purple
            rgb = float3(0.55, 0.10, 0.85);
        } else if (luma >= 0.40 && luma <= 0.52) {
            // 18% Middle Grey -> Green
            rgb = float3(0.15, 0.85, 0.30);
        } else if (luma >= 0.55 && luma <= 0.70) {
            // Skin Tones -> Pink
            rgb = float3(1.0, 0.48, 0.68);
        } else if (luma > 0.95) {
            // Clipped Highlights -> Red
            rgb = float3(1.0, 0.12, 0.12);
        } else {
            rgb = float3(luma);
        }
    }

    // 4. Dual-Threshold Zebra Stripes (70% Skin Tones & 95% Highlight Clipping)
    if (u.zebrasEnabled != 0) {
        float diag = fmod(float(gid.x + gid.y) + u.zebraPhase * 12.0, 12.0);
        bool stripeOn = diag < 5.0;
        if (stripeOn) {
            if (luma >= u.zebraHighlightThreshold) {
                rgb = mix(rgb, float3(1.0, 0.15, 0.15), 0.82);
            } else if (luma >= u.zebraSkinThreshold && luma < u.zebraSkinThreshold + 0.08) {
                rgb = mix(rgb, float3(1.0, 0.72, 0.0), 0.72);
            }
        }
    }

    // 5. Focus Peaking (3x3 Sobel Edge Magnitude)
    if (u.focusPeakingEnabled != 0) {
        int2 p = int2(gid);
        int maxX = int(width) - 1;
        int maxY = int(height) - 1;

        float tl = rec709Luma(inTexture.read(uint2(clamp(p + int2(-1, -1), int2(0), int2(maxX, maxY)))).rgb);
        float tc = rec709Luma(inTexture.read(uint2(clamp(p + int2( 0, -1), int2(0), int2(maxX, maxY)))).rgb);
        float tr = rec709Luma(inTexture.read(uint2(clamp(p + int2( 1, -1), int2(0), int2(maxX, maxY)))).rgb);
        float ml = rec709Luma(inTexture.read(uint2(clamp(p + int2(-1,  0), int2(0), int2(maxX, maxY)))).rgb);
        float mr = rec709Luma(inTexture.read(uint2(clamp(p + int2( 1,  0), int2(0), int2(maxX, maxY)))).rgb);
        float bl = rec709Luma(inTexture.read(uint2(clamp(p + int2(-1,  1), int2(0), int2(maxX, maxY)))).rgb);
        float bc = rec709Luma(inTexture.read(uint2(clamp(p + int2( 0,  1), int2(0), int2(maxX, maxY)))).rgb);
        float br = rec709Luma(inTexture.read(uint2(clamp(p + int2( 1,  1), int2(0), int2(maxX, maxY)))).rgb);

        float gx = -tl - 2.0 * ml - bl + tr + 2.0 * mr + br;
        float gy = -tl - 2.0 * tc - tr + bl + 2.0 * bc + br;
        float mag = sqrt(gx * gx + gy * gy);

        float threshold = mix(0.45, 0.10, clamp(u.focusPeakingSensitivity, 0.0, 1.0));
        if (mag > threshold) {
            rgb = mix(rgb, u.peakingColor, 0.90);
        }
    }

    outTexture.write(float4(rgb, src.a), gid);
}
