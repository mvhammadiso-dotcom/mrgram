// mrgram — liquid glass (suyuq shisha) filtri.
//
// Orqa fon (BackdropFilter) shu shader orqali o'tadi: shisha qirrasida (bezel) yorug'lik
// qavariq sirtda sinadi (Snell qonuni, ior), shuning uchun orqadagi tasvir qirrada egiladi.
// Ustiga yengil xiralik, yorug' aks (specular), ichki soya va tus qo'shiladi.
// Parametrlar namunadagi bilan bir xil: glassThickness, bezelWidth, ior, scaleRatio, blur,
// specularOpacity, specularSat, tint, innerShadow, innerShadowBlur, innerShadowSpread.

#version 460 core
#include <flutter/runtime_effect.glsl>

precision mediump float;

uniform vec2 uSize;        // dvigatel beradi: orqa fon teksturasining o'lchami (fizik px)
uniform vec4 uRect;        // shisha to'rtburchagi: x, y, kenglik, balandlik (fizik px)
uniform vec4 uShape;       // burchak radiusi, bezelWidth, glassThickness, ior
uniform vec4 uOptics;      // scaleRatio, blur (px), specularOpacity, specularSat
uniform vec4 uTint;        // tus rangi (rgb) va tintOpacity (a)
uniform vec4 uInner;       // ichki soya rangi (rgb) va shaffofligi (a)
uniform vec4 uInnerGeo;    // innerShadowBlur, innerShadowSpread, qirra yorug'i kengligi, devicePixelRatio

uniform sampler2D uTexture;

out vec4 fragColor;

float sdRoundRect(vec2 p, vec2 halfSize, float r) {
  vec2 q = abs(p) - halfSize + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec3 sampleAt(vec2 px) {
  vec2 uv = clamp(px / uSize, vec2(0.0), vec2(1.0));
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv).rgb;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 halfSize = uRect.zw * 0.5;
  vec2 p = frag - (uRect.xy + halfSize);
  float radius = min(uShape.x, min(halfSize.x, halfSize.y));
  float sd = sdRoundRect(p, halfSize, radius);

  vec3 base = sampleAt(frag);
  vec3 col = base;
  if (sd <= 1.0) {

  // qirradan ichkariga masofa va tashqariga qaragan normal
  float inside = max(-sd, 0.0);
  vec2 q = abs(p) - halfSize + radius;
  vec2 sgn = vec2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
  vec2 outward = (q.x > 0.0 && q.y > 0.0) ? normalize(q) * sgn : (q.x > q.y ? vec2(sgn.x, 0.0) : vec2(0.0, sgn.y));

  // qavariq "squircle" sirt balandligi: h(t) = (1 - (1 - t)^4)^(1/4), t — bezel ichidagi o'rin
  float bezel = max(uShape.y, 1.0);
  float t = clamp(inside / bezel, 0.0, 1.0);
  float u = 1.0 - t;
  float u4 = u * u * u * u;
  float k = max(1.0 - u4, 0.0005);
  float h = pow(k, 0.25);
  float dh = u * u * u * pow(k, -0.75);
  float slope = uShape.z * dh / bezel;

  // Snell: havodan shishaga kirgan nur sinadi va orqa fonning boshqa nuqtasiga tushadi
  vec3 n = normalize(vec3(outward * slope, 1.0));
  vec3 ray = refract(vec3(0.0, 0.0, -1.0), n, 1.0 / max(uShape.w, 1.0));
  vec2 disp = ray.xy / max(-ray.z, 0.25) * uShape.z * h * uOptics.x;
  float maxDisp = bezel * 1.6;
  float dl = length(disp);
  if (dl > maxDisp) disp *= maxDisp / dl;

  vec2 sp = frag + disp;
  float b = uOptics.y;
  if (b > 0.5) {
    // yengil xiralik (3x3)
    col = sampleAt(sp) * 0.25;
    col += (sampleAt(sp + vec2(b, 0.0)) + sampleAt(sp - vec2(b, 0.0)) + sampleAt(sp + vec2(0.0, b)) + sampleAt(sp - vec2(0.0, b))) * 0.125;
    col += (sampleAt(sp + vec2(b, b)) + sampleAt(sp - vec2(b, b)) + sampleAt(sp + vec2(b, -b)) + sampleAt(sp + vec2(-b, b))) * 0.0625;
  } else {
    col = sampleAt(sp);
  }

  // tus
  col = mix(col, uTint.rgb, uTint.a);

  // ichki soya (shisha qalinligi)
  float shadow = 1.0 - smoothstep(uInnerGeo.y, uInnerGeo.y + max(uInnerGeo.x, 0.5), inside);
  col = mix(col, uInner.rgb, shadow * uInner.a);

  // yorug' aks: chap-yuqori va o'ng-pastki qirralarda
  vec2 light = vec2(-0.7071, -0.7071);
  float facing = dot(outward, light);
  float lightAmt = max(facing, 0.0) + max(-facing, 0.0) * 0.6;
  float rim = 1.0 - smoothstep(0.0, max(uInnerGeo.z, 0.5), inside);
  float glow = (1.0 - t) * (1.0 - t) * 0.45;
  float spec = clamp((rim + glow) * lightAmt * uOptics.z, 0.0, 1.0);
  float lum = dot(col, vec3(0.2126, 0.7152, 0.0722));
  vec3 satCol = clamp(mix(vec3(lum), col, uOptics.w), 0.0, 1.0);
  vec3 specCol = mix(vec3(1.0), satCol, 0.35);
  col = mix(col, specCol, spec);

  // qirrada silliq o'tish
  col = mix(base, col, clamp(0.5 - sd, 0.0, 1.0));
  }
  fragColor = vec4(col, 1.0);
}
