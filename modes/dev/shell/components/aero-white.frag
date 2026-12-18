#version 440
// Rebuild with /usr/lib/qt6/bin/qsb --qt6 --qsbversion 64 -o aero-white.frag.qsb aero-white.frag
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 extent;
    float corner;
    float density;
};

void main() {
    vec2 halfSize = extent * 0.5;
    float r = clamp(corner, 0.0, min(halfSize.x, halfSize.y));
    vec2 p = (qt_TexCoord0 - 0.5) * extent;
    vec2 q = abs(p) - halfSize + r;
    vec2 arc = max(q, 0.0);
    float depth = r - length(arc) - min(max(q.x, q.y), 0.0);
    float aa = max(fwidth(depth), 0.001);
    float coverage = smoothstep(-0.45 * aa, 0.55 * aa, depth);

    // Follow the rounded contour so the highlights wrap around the ends of pills.
    vec2 axis = q.x > q.y ? vec2(1, 0) : vec2(0, 1);
    vec2 normal = sign(p) * (length(arc) > 0.001 ? normalize(arc) : axis);
    float light = dot(normal, vec2(-0.6, -0.8));
    float key = max(light, 0.0);
    float bounce = max(-light, 0.0);
    float rim = 1.0 - smoothstep(1.05 - 0.5 * aa, 1.05 + 0.5 * aa, depth);
    float bevel = exp(-max(depth, 0.0) / clamp(r * 0.22, 1.5, 6.0));
    float glint = rim * (0.12 + 0.48 * pow(key, 4.0) + 0.32 * pow(bounce, 5.0));
    float inner = bevel * (0.035 + 0.16 * key + 0.10 * bounce);

    // A curved horizon gives short controls a glossy upper face. On tall
    // panels let it dissolve into the header, clear of the content below.
    float compact = 1.0 - smoothstep(56.0, 144.0, extent.y);
    float y = qt_TexCoord0.y;
    float x = qt_TexCoord0.x * 2.0 - 1.0;
    float horizon = 0.43 + 0.065 * x * x;
    float cap = 1.0 - smoothstep(horizon - 0.018, horizon + 0.018, y);
    float header = 1.0 - smoothstep(0.0, 115.0, y * extent.y);
    float gloss = mix(0.105 * header, cap * (0.24 - 0.26 * y), compact);

    // Two oblique window reflections, softened and spaced further apart
    // on larger panes. Keep the lighting static so idle surfaces stay cheap.
    float span = extent.x + extent.y * 0.52;
    float u = (p.x + 0.52 * p.y) / span + 0.5;
    float wide = smoothstep(0.10, 0.23, u) - smoothstep(0.32, 0.34, u);
    float narrow = smoothstep(0.355, 0.365, u) - smoothstep(0.38, 0.43, u);
    float streak = (0.083 * wide + 0.055 * narrow)
                 * mix(0.55 + 0.45 * header, 1.0, compact)
                 * smoothstep(40.0, 135.0, extent.x);

    // Hyprland supplies the backdrop. Preserve its 0.4 blur threshold.
    vec3 tint = vec3(mix(0.09, 0.13, compact));
    vec4 glass = vec4(tint * density, density);
    float pool = smoothstep(0.50, 1.0, y) * compact * (1.0 - x * x);
    glass = mix(glass, vec4(1.0), 0.13 * pool + 0.045 * bevel * bounce);
    glass = mix(glass, vec4(1.0), 0.90 * (gloss + streak));
    fragColor = mix(glass, vec4(1.0), min(glint + inner + 0.12 * rim, 1.0))
              * coverage * qt_Opacity;
}
