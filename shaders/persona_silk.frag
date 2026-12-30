#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 inverseSize;
uniform float t;
uniform float seed;
uniform vec3 trough;
uniform vec3 body;
uniform vec3 ridge;
uniform vec3 tint;
out vec4 fragColor;

// "silk" in persona-cards-v1.html. The folds are continuous, the grain stays put.
void main() {
  // Match the texel centres of the design's 112px canvas when scaling.
  vec2 pixel = clamp(FlutterFragCoord().xy * inverseSize * 112.0 - 0.5, 0.0, 111.0);
  vec2 p = pixel / 112.0;
  float u = dot(p, vec2(1.45, 1.25));
  float v = dot(p, vec2(-0.85, 1.55));
  float warp = sin(u * 2.4 + t * 1.1 + seed) * 0.42
             + cos(v * 2.1 - t * 0.85 + seed * 1.3) * 0.36;
  float wave = sin((u + warp) * 3.1 - v * 1.7 + t * 0.9 + seed * 0.7);
  float twist = cos((v - warp * 0.8) * 2.3 + u * 1.3 - t * 0.7 + seed);
  float fold = 0.5 + 0.5 * sin(u * 2.9 + warp * 2.2 + wave * 0.85);
  vec3 silk = fold < 0.52 ? mix(trough, body, fold / 0.52)
                           : mix(body, ridge, (fold - 0.52) / 0.48);
  silk = mix(silk, tint, 0.1 + 0.1 * twist);
  silk += pow(max(0.0, fold), 2.55) * vec3(24.0, 22.0, 20.0) / 255.0;
  // No fixed shading under the text. The whole crest moves with the fold.
  // SkSL lacks XOR. The high four bits of the HTML grain are sufficient
  // at 7/255 intensity (less than 0.25 of one colour level of error).
  vec2 noise = floor(pixel + 0.5) * vec2(167.0, 143.0);
  const vec4 weights = vec4(128.0, 64.0, 32.0, 16.0);
  vec4 bits = mod(floor(noise.x / weights) + floor(noise.y / weights), 2.0);
  float grain = dot(bits, weights) / 240.0;
  silk += (grain - 0.5) * (7.0 / 255.0);
  fragColor = vec4(silk, 1.0);
}
