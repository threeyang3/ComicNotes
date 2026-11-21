#version 460 core

#include <flutter/runtime_effect.glsl>

uniform vec2 u_texture_dimensions;
uniform vec4 u_source;
uniform vec4 u_destination;
uniform float u_gain;
uniform float u_limit;
uniform float u_radius;
uniform sampler2D u_image;

out vec4 frag_color;

const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);

vec4 read_sample(vec2 position, vec2 start, vec2 end) {
  return texture(u_image, clamp(position, start, end) / u_texture_dimensions);
}

void main() {
  vec2 uv = (FlutterFragCoord() - u_destination.xy) / u_destination.zw;
  vec2 position = u_source.xy + uv * u_source.zw;
  // A cropped slice must never sample its neighbor across a removed gutter.
  vec2 inset = min(vec2(0.5), u_source.zw * 0.5);
  vec2 start = u_source.xy + inset;
  vec2 end = u_source.xy + u_source.zw - inset;
  vec4 center = read_sample(position, start, end);
  if (center.a < 0.65) {
    frag_color = center;
    return;
  }

  vec2 horizontal = vec2(u_radius, 0.0);
  vec2 vertical = vec2(0.0, u_radius);
  vec4 left = read_sample(position - horizontal, start, end);
  vec4 right = read_sample(position + horizontal, start, end);
  vec4 above = read_sample(position - vertical, start, end);
  vec4 below = read_sample(position + vertical, start, end);
  vec4 neighbor_alpha = vec4(left.a, right.a, above.a, below.a);
  vec4 premultiplied_luma = vec4(
    dot(left.rgb, LUMA), dot(right.rgb, LUMA),
    dot(above.rgb, LUMA), dot(below.rgb, LUMA)
  );
  vec4 luma = premultiplied_luma / max(neighbor_alpha, vec4(0.01));
  vec3 rgb = center.rgb / center.a;
  float current = dot(rgb, LUMA);
  float average = dot(premultiplied_luma, vec4(1.0)) /
    max(dot(neighbor_alpha, vec4(1.0)), 0.01);
  float lower = min(current, min(min(luma.x, luma.y), min(luma.z, luma.w)));
  float upper = max(current, max(max(luma.x, luma.y), max(luma.z, luma.w)));
  float neighbor_min = min(min(left.a, right.a), min(above.a, below.a));
  float opacity = smoothstep(0.65, 0.98, min(center.a, neighbor_min));
  float edge = smoothstep(0.025, 0.14, upper - lower);
  float delta = (current - average) * (u_gain * edge * opacity);
  if (u_radius > 1.0) {
    // Let the wider pass act most on edges where opposite samples differ.
    // Balanced samples are common in screentones and compression speckle.
    float direction = max(abs(luma.x - luma.y), abs(luma.z - luma.w));
    delta *= mix(0.32, 1.0, smoothstep(0.045, 0.20, direction));
  }

  // Keep local extrema and RGB chroma. Bound the enhancement to avoid ringing
  // and leave already hard outlines, flat regions and transparent edges alone.
  float darkest = min(rgb.r, min(rgb.g, rgb.b));
  float lightest = max(rgb.r, max(rgb.g, rgb.b));
  delta = clamp(delta, max(max(lower - current, -max(0.0, darkest)), -u_limit),
    min(min(upper - current, max(0.0, 1.0 - lightest)), u_limit));
  frag_color = vec4((rgb + delta) * center.a, center.a);
}
