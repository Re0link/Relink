#version 460 core
#include <flutter/runtime_effect.glsl>

uniform float inverseSize;
uniform vec2 flow;
out vec4 fragColor;

float hash(vec2 cell) {
  vec3 p = fract(cell.xyx * 0.1031);
  p += dot(p, p.yzx + 33.33);
  return fract((p.x + p.y) * p.z);
}

float mist(vec2 p) {
  vec2 cell = floor(p);
  vec2 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(cell), hash(cell + vec2(1, 0)), f.x),
             mix(hash(cell + vec2(0, 1)), hash(cell + vec2(1, 1)), f.x),
             f.y) - 0.5;
}

void main() {
  vec2 uv = FlutterFragCoord().xy * inverseSize;
  float x = uv.x - 0.5;
  vec2 eddy = vec2(flow.x * flow.x - flow.y * flow.y, 2.0 * flow.x * flow.y);
  float horizon = 0.56 + 0.068 * flow.y - x * (0.19 + 0.21 * flow.x)
                  - x * x * (0.36 + 0.14 * eddy.y);
  float d = uv.y - horizon;
  vec3 blue = mix(vec3(0.0, 0.57, 0.92), vec3(0.0, 0.72, 0.99),
                  smoothstep(-0.18, 0.8, uv.y + x * 0.28));
  vec3 cloud = mix(vec3(0.91, 0.974, 1.0), vec3(0.55, 0.84, 1.0),
                   smoothstep(0.01, 0.50, d + 0.08 * x));
  if (abs(d) < 0.32) {
    vec2 p = vec2(uv.x, d) * vec2(4.8, 7.0) + flow * 0.83;
    float soft = mist(p);
    float curl = mist(p * 2.4 + soft * 1.5 + eddy * 0.56);
    float wisp = mist(p * 5.6 + curl + flow.yx);
    float billow = soft * 0.095 + curl * 0.047 + wisp * 0.021;
    d += billow * (0.55 + 2.0 * x * x);
    cloud += (0.045 * soft + 0.03 * curl) * (1.0 - smoothstep(0.03, 0.22, abs(d)));
  }
  float veil = smoothstep(-0.145, 0.095, d);
  fragColor = vec4(mix(blue, cloud, veil), 1.0);
}
