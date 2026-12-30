#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uInputSize;
uniform sampler2D uInput;
uniform float uPixelRatio;
uniform float uDrop;
uniform vec4 uLensBounds;
uniform vec2 uViewportSize;
uniform float uDark;
uniform vec2 uLensScale;
uniform float uContainSample;
uniform float uTray;
out vec4 fragColor;

vec4 readBackdrop(vec2 pixel) {
  vec2 uv = clamp(pixel, vec2(0.5), uInputSize - 0.5) / uInputSize;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uInput, uv);
}

vec2 mapTexel(vec2 coord, vec2 mapSize) {
  vec2 halfSize = mapSize * .5;
  vec2 p = clamp(coord, vec2(0.0), mapSize - 1.0) - halfSize;
  float axis = max(0.0, halfSize.x - halfSize.y);
  vec2 normal = p - vec2(clamp(p.x, -axis, axis), 0.0);
  float distance = length(normal);
  float depth = halfSize.y - distance;
  vec2 bend = vec2(0.0);
  if (depth > 0.0) {
    float t = max(0.0, 1.0 - depth / mix(15.0, 16.0, uDrop));
    float curve = t * t * (3.0 - 2.0 * t);
    bend = .92 * curve * normal / max(distance, .001);
    bend += .28 * uDrop * p / halfSize;
  }
  return clamp(floor(128.5 + bend * 127.0), 0.0, 255.0) / 255.0;
}

vec2 displacement(vec2 uv) {
  vec2 mapSize = mix(vec2(342.0, 60.0), vec2(88.0, 52.0), uDrop);
  vec2 coord = uv * mapSize - .5;
  vec2 center = coord - mapSize * .5;
  float axis = (mapSize.x - mapSize.y) * .5;
  float distance = length(center - vec2(clamp(center.x, -axis, axis), 0.0));
  if (uDrop < .5 && distance < mapSize.y * .5 - 17.0) {
    return vec2(22.0 / 510.0);
  }
  vec2 cell = floor(coord);
  vec2 t = fract(coord);
  vec2 top = mix(mapTexel(cell, mapSize), mapTexel(cell + vec2(1.0, 0.0), mapSize), t.x);
  vec2 bottom = mix(mapTexel(cell + vec2(0.0, 1.0), mapSize), mapTexel(cell + 1.0, mapSize), t.x);
  return (mix(top, bottom, t.y) - .5) * 22.0;
}

vec3 lightLensEdge(vec2 uv, vec3 backdrop, vec3 glass) {
  float light = min(backdrop.r, min(backdrop.g, backdrop.b));
  float chroma = max(backdrop.r, max(backdrop.g, backdrop.b)) - light;
  if (light <= .85 || chroma >= .12) return glass;
  float neutral = smoothstep(.85, .96, light) * (1.0 - smoothstep(.035, .12, chroma));
  vec2 halfSize = uLensBounds.zw / (2.0 * uPixelRatio * uLensScale);
  vec2 center = uv * 2.0 * halfSize - halfSize;
  float axis = max(0.0, halfSize.x - halfSize.y);
  vec2 normal = center - vec2(clamp(center.x, -axis, axis), 0.0);
  float distance = length(normal);
  float depth = halfSize.y - distance;
  if (depth >= 5.5) return glass;
  float edge = 1.0 - smoothstep(0.0, 5.5, depth);
  float lower = smoothstep(-.25, .95, normal.y / max(distance, .001));
  return glass * (1.0 - neutral * edge * (.025 + .11 * lower));
}

void main() {
  vec2 pixel = FlutterFragCoord().xy;
  bool viewportMatches = all(lessThanEqual(abs(uInputSize - uViewportSize), vec2(2.0)));
  bool localMatches = all(lessThanEqual(abs(uInputSize - uLensBounds.zw), vec2(2.0)));
  bool lensMatches = viewportMatches || localMatches;
  vec2 samplePoint = pixel;
  vec2 uv = vec2(.5);
  float strength = 1.0;
  float coverage = 1.0;
  vec2 scale = uPixelRatio * uLensScale;
  if (lensMatches) {
    vec2 origin = viewportMatches ? uLensBounds.xy : fract(uLensBounds.xy);
    uv = (pixel - origin) / uLensBounds.zw;
    vec2 lensSize = uLensBounds.zw;
    if (uTray > .5) {
      float height = lensSize.y / scale.y;
      float depth = (pixel.y - origin.y) / scale.y;
      coverage = smoothstep(0.0, 9.0, depth);
      if (coverage > 0.0) {
        float top = 1.0 - smoothstep(0.0, 15.0, depth);
        float bottom = 1.0 - smoothstep(0.0, 15.0, height - depth);
        float curve = (depth / height - .5) * .14;
        samplePoint.y += (-.92 * top + .65 * bottom + curve) * 11.0 * scale.y;
        strength = smoothstep(0.0, 12.0, depth);
      }
    } else {
      vec2 shift = displacement(uv) * scale;
      vec2 local = mod(pixel + shift - origin, lensSize * 2.0);
      samplePoint = origin + lensSize - abs(local - lensSize);
    }
    if (uContainSample > .5) {
      vec2 halfSize = lensSize / (2.0 * scale);
      vec2 point = (samplePoint - origin) / scale - halfSize;
      float radius = min(halfSize.x, halfSize.y);
      float axis = halfSize.x - radius;
      vec2 straight = vec2(clamp(point.x, -axis, axis), 0.0);
      vec2 normal = point - straight;
      float insetRadius = max(0.0, radius - 1.0);
      float distanceSquared = dot(normal, normal);
      if (distanceSquared > insetRadius * insetRadius) {
        vec2 contained = straight + normal * (insetRadius * inversesqrt(distanceSquared));
        samplePoint = origin + (halfSize + contained) * scale;
      }
    }
  }
  vec4 color = vec4(0.0);
  if (coverage > 0.0) {
    color = readBackdrop(samplePoint);
    if (lensMatches) {
      float gray = dot(color.rgb, vec3(.213, .715, .072));
      float saturation = uTray > .5 ? mix(1.2, 1.25, uDark)
        : mix(mix(1.95, 2.10, uDark), 2.15, uDrop);
      float brightness = mix(1.03, 1.06, max(uDark, uDrop));
      vec3 glass = clamp(mix(vec3(gray), color.rgb, mix(1.0, saturation, strength))
        * mix(1.0, brightness, strength), 0.0, color.a);
      // Reuse the refracted sample on each frame. The rim needs no second backdrop read.
      color.rgb = uDrop > .5 && uDark < .5 ? lightLensEdge(uv, color.rgb, glass) : glass;
    }
  }
  fragColor = color * coverage;
}
