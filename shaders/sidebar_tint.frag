#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec4 viewport;
uniform vec4 topTint;
uniform vec4 middleTint;
uniform vec4 bottomTint;
uniform vec4 glow;
uniform vec4 sourceRect;
uniform float adaptation;
uniform sampler2D backdrop;

out vec4 fragColor;

float noise(vec2 position) {
  vec3 hash = fract(position.xyx * 0.1031);
  hash += dot(hash, hash.yzx + 33.33);
  return fract((hash.x + hash.y) * hash.z);
}

void main() {
  vec2 position = FlutterFragCoord().xy;
  bool rtl = viewport.w > 0.5;
  vec2 direction = vec2(rtl ? -0.258819 : 0.258819, 0.965926);
  float t = clamp(dot(position, direction) / dot(viewport.xy, abs(direction))
      + (rtl ? viewport.x * abs(direction.x) / dot(viewport.xy, abs(direction)) : 0.0), 0.0, 1.0);
  vec4 tint = t < 0.54
      ? mix(topTint, middleTint, t / 0.54)
      : mix(middleTint, bottomTint, (t - 0.54) / 0.46);
  vec2 glowCenter = vec2(rtl ? viewport.x - 65.0 : 65.0, 181.0);
  float glowCoverage = 1.0 - clamp(length(position - glowCenter) / 66.5, 0.0, 1.0);
  tint = glow * glowCoverage + tint * (1.0 - glow.a * glowCoverage);

  vec2 uv = sourceRect.xy + (position / viewport.xy) * sourceRect.zw;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  vec4 background = texture(backdrop, uv);
  background.rgb = adaptation < 0.0
      ? background.rgb * -adaptation
      : mix(background.rgb, vec3(background.a), adaptation);
  vec3 color = tint.rgb + background.rgb * (1.0 - tint.a);
  float alpha = tint.a + background.a * (1.0 - tint.a);
  vec2 pixel = floor(position * viewport.z);
  float dither = (noise(pixel) + noise(pixel + vec2(173.0, 71.0)) - 1.0) / 255.0;
  fragColor = vec4(clamp(color + dither, 0.0, alpha), alpha);
}
