/*
 * LowTide's sea.
 *
 * One fragment shader draws everything in the 3D scene: sky, water, sand and glass.
 * No libraries and no downloads. The outlines of the glass are in shapes.js.
 *
 *   const sea = Sea(canvas, SHAPES)     null if this browser can't draw it
 *   await sea.ready()
 *   sea.state.at = 0.5                  where we are in the story, from 0 (high tide) to 1
 *   sea.state.night = 1                 the last scene of the page
 *   sea.render()                        draws one picture
 */
'use strict';

(() => {
  const PIECES = 7;             // the seven letters, which melt into the seven areas of the map
  const SHARDS = 7;             // what a cleanup takes away
  const COUNT = PIECES + SHARDS;
  const RINGS = 8;              // ripples that follow the pointer
  const TILE = 256;             // size of one outline picture

  // ---------------------------------------------------------------- shaders

  const HEAD = `#version 300 es
precision highp float;
precision highp int;
precision highp sampler2D;
precision highp sampler2DArray;
`;

  // One triangle that covers the whole picture.
  const FULL = `#version 300 es
layout(location = 0) in vec2 corner;
void main() { gl_Position = vec4(corner, 0., 1.); }`;

  // Draws the outlines once, as "how far is the nearest edge".
  // Red: letter. Green: map piece. Blue: the folders inside it. Alpha: a shade for each of those.
  const BAKE = `${HEAD}
uniform sampler2D uLines;
uniform ivec2 uPart[10];
uniform int uParts;
uniform vec2 uHalf;
uniform vec2 uSize;
out vec4 O;

float edge(ivec2 part, vec2 p) {
  float d = 1e9, side = 1.;
  for (int i = 0; i < part.y; i++) {
    int at = part.x + i;
    vec4 s = texelFetch(uLines, ivec2(at & 255, at >> 8), 0);
    vec2 a = s.xy, b = s.zw, e = a - b, w = p - b;
    vec2 k = w - e * clamp(dot(w, e) / max(dot(e, e), 1e-9), 0., 1.);
    d = min(d, dot(k, k));
    bvec3 c = bvec3(p.y >= b.y, p.y < a.y, e.x * w.y > e.y * w.x);
    if (all(c) || all(not(c))) side = -side;
  }
  return side * sqrt(d);
}

void main() {
  vec2 q = gl_FragCoord.xy / uSize * 2. - 1.;
  float letter = edge(uPart[0], q * uHalf.x) / uHalf.x;
  float piece = edge(uPart[1], q * uHalf.y) / uHalf.y;
  float inside = 1., shade = 0.;
  for (int j = 2; j < uParts; j++) {
    float d = edge(uPart[j], q * uHalf.y) / uHalf.y;
    if (d < inside) { inside = d; shade = fract(float(j) * .381966); }
  }
  O = vec4(letter, piece, inside, shade);
}`;

  // A picture of noise that repeats without a seam. Red: height. Green and blue: its slope. Alpha: foam cells.
  const NOISE = `${HEAD}
uniform vec2 uSize;
out vec4 O;

vec2 hash(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * vec3(.1031, .1030, .0973));
  q += dot(q, q.yzx + 33.33);
  return fract((q.xx + q.yz) * q.zy);
}
float grad(vec2 p, float period) {
  vec2 i = floor(p), f = fract(p), u = f * f * f * (f * (f * 6. - 15.) + 10.);
  float v[4];
  for (int k = 0; k < 4; k++) {
    vec2 c = vec2(k & 1, k >> 1);
    vec2 h = hash(mod(i + c, period) + period * 7.) * 6.2831853;
    v[k] = dot(vec2(cos(h.x), sin(h.x)), f - c);
  }
  return mix(mix(v[0], v[1], u.x), mix(v[2], v[3], u.x), u.y);
}
float height(vec2 uv) {
  float sum = 0., size = .5, period = 6.;
  for (int o = 0; o < 5; o++) {
    float n = grad(uv * period, period);
    sum += size * n;
    size *= .47;
    period *= 2.;
  }
  return sum;
}
// Thin wandering lines, like light on the bottom of a pool: zero on a line, higher away from it.
float strands(vec2 uv) {
  vec2 w = vec2(height(uv * 1. + .13), height(uv + .71)) * .11;
  float a = abs(grad((uv + w) * 9., 9.)), b = abs(grad((uv + w.yx + .37) * 13., 13.) * 1.15), c = abs(grad((uv - w + .61) * 21., 21.) * 1.5 + .12);
  float m = min(a, b);
  return min(m, c + .05);
}
void main() {
  vec2 uv = gl_FragCoord.xy / uSize;
  float e = 1. / uSize.x, h = height(uv);
  O = vec4(h, (height(uv + vec2(e, 0.)) - h) / e, (height(uv + vec2(0., e)) - h) / e, strands(uv));
}`;

  const { SHADOW, place, lens } = window.BeachKit, SPOTS = 16;

  /** How far a place is from the edge of a piece of glass. */
  const OUTLINE = `
float outline(int i, vec2 p) {
  vec4 g = uGeo[i];
  float layer = uPos[i].w;
  float a = textureLod(uShape, vec3(p / g.x * .5 + .5, layer), 0.).r * g.x + length(max(abs(p) - g.x, 0.));
  float b = textureLod(uShape, vec3(p / g.y * .5 + .5, layer), 0.).g * g.y + length(max(abs(p) - g.y, 0.));
  return mix(a, b, g.z) - .30 * g.z * (1. - g.z);
}`;

  /** For crabs, shells and coconuts: sunlight that came through a glass letter has its colour. */
  const COLOURED = `
uniform sampler2DArray uShape;
uniform vec4 uPos[${PIECES}], uGeo[${PIECES}], uBase[${PIECES}], uLite[${PIECES}], uExt[${PIECES}];
uniform mat3 uRot[${PIECES}];
uniform vec3 uSunAt;
${OUTLINE}
vec3 coloured(vec3 p) {
  vec3 c = vec3(1.);
  for (int i = 0; i < ${PIECES}; i++) {
    vec3 lo = (p - uPos[i].xyz) * uRot[i], ld = uSunAt * uRot[i];
    float t = -lo.z / ld.z;
    if (t <= .05) continue;
    vec2 q = lo.xy + ld.xy * t;
    if (any(greaterThan(abs(q), uExt[i].xy + .35))) continue;
    float soft = .03 + t * .014;
    c = mix(c, pow(uBase[i].rgb, vec3(.62)) * .95 + uLite[i].rgb * .12, smoothstep(soft, -soft, outline(i, q)) * uLite[i].w);
  }
  return c;
}`;

  const SCENE = `${HEAD}
#define COUNT ${COUNT}
#define RINGS ${RINGS}
#define PIECES ${PIECES}
uniform vec2 uRes, uShift;
uniform float uTime, uTan, uPix, uTide, uWet, uCalm, uNight, uGlow, uSoak;
uniform vec3 uEye;
uniform mat3 uAim;
uniform vec3 uSun, uSunCol, uLow, uMid, uTop, uCloud, uAmb, uDeep, uTurq, uClear, uSand;
uniform vec4 uMoon;
uniform sampler2D uNoise;
uniform sampler2DArray uShape;
uniform int uCount;
uniform vec4 uPos[COUNT];
uniform mat3 uRot[COUNT];
uniform vec4 uGeo[COUNT];
uniform vec4 uBase[COUNT];
uniform vec4 uLite[COUNT];
uniform vec4 uExt[COUNT];
uniform float uDim[COUNT];
uniform vec4 uRing[RINGS];
uniform sampler2D uThings, uThingsFar, uTwins, uTwinsFar;   // palms, crabs, shells and so on, and the same upside down for reflections
uniform vec4 uSpot[${SPOTS}];                                // where something touches the sand
uniform float uBusy;
out vec4 O;
${SHADOW}

// ---- things on the beach

struct Thing { vec3 c; float a; float t; };
Thing thing(sampler2D colour, sampler2D far, vec2 uv) {
  Thing x = Thing(vec3(0.), 0., 1e4);
  if (uBusy < .5) return x;
  vec4 m = textureLod(colour, uv, 0.);
  if (m.a < .01) return x;
  m.rgb /= m.a;
  return Thing(m.rgb * m.rgb * 2., m.a, textureLod(far, uv, 0.).r / m.a);
}
// Where a place in the scene is in the picture.
vec2 onScreen(vec3 p) {
  vec3 q = (p - uEye) * uAim;
  return ((q.xy / (max(q.z, .01) * uTan) - uShift) * uRes.y / uRes + 1.) * .5;
}
float touching(vec2 p) {
  float k = 1.;
  for (int i = 0; i < ${SPOTS}; i++) { vec4 s = uSpot[i]; if (s.w > 0.) { vec2 d = (p - s.xy) / s.z; k *= 1. - s.w * exp(-dot(d, d)); } }
  return k;
}

const float FAR = 900.;
// The beach: nearly flat towards us, steeper out at sea, with soft bays along the water's edge.
float bed(vec2 p) {
  return -1.05 + .0775 * p.y - .0425 * (sqrt(p.y * p.y + 4.) - 2.) + .035 * sin(p.x * .42 + 1.1) + .025 * sin(p.x * .17 - p.y * .31);
}
float slopeAt(float z) { return .0775 - .0425 * z / sqrt(z * z + 4.); }
float lodOf(float foot, float scale) { return max(0., log2(foot * scale * 512.)); }

// ---- sky

vec3 sky(vec3 d, float blur) {
  float h = max(d.y, 0.);
  vec3 c = mix(uLow, uMid, smoothstep(0., .11, h));
  c = mix(c, uTop, smoothstep(.045, .40, h));
  float s = max(dot(d, uSun), 0.), day = 1. - uNight;
  c += uSunCol * day * (.05 * pow(s, 4.) + .12 * pow(s, 30.) + .30 * pow(s, 420.));
  if (blur < .5) {
    vec2 u = d.xz / (h + .13);
    vec2 u1 = u * vec2(.060, .21) + vec2(uTime * .0011, .13), u2 = u * vec2(.21, .62) + vec2(uTime * .0023, .6);
    float n = textureLod(uNoise, u1, 0.).x + .38 * textureLod(uNoise, u2, 0.).x;
    float toSun = textureLod(uNoise, u1 + vec2(-.012, .035), 0.).x + .38 * textureLod(uNoise, u2, 0.).x;
    float cloud = smoothstep(.02, .42, n) * smoothstep(.012, .07, h) * smoothstep(1.3, .3, h);
    vec3 lit = mix(uCloud, uSunCol * .50 + .16, clamp(.18 + .9 * s * s * s + (n - toSun) * 2.2, 0., 1.));
    c = mix(c, lit, cloud * mix(.75, .2, uNight));
    c = mix(c, vec3(2.6, 1.9, 1.15), day * smoothstep(.99955, .99972, s) * (1. - cloud * .6));
    if (uNight > .01) {
      for (float layer = 0.; layer < 2.; layer++) {
        vec2 g = d.xy / (1.2 - d.z * .4) * (130. + layer * 95.) + layer * 17.;
        vec2 id = floor(g), f = fract(g) - .5;
        vec3 q = fract(vec3(id.xyx) * vec3(.1031, .1030, .0973));
        q += dot(q, q.yzx + 33.33);
        vec2 r = fract((q.xx + q.yz) * q.zy);
        float bright = pow(r.y, 5.) * 1.5 + .10, twinkle = .72 + .28 * sin(uTime * (.6 + r.y * 2.) + r.x * 40.);
        c += uNight * step(.80, r.x) * smoothstep(.10 + .10 * bright, 0., length(f - (r - .5) * .6)) * twinkle * bright * smoothstep(.02, .3, h) * (1. - cloud);
      }
    }
  }
  if (uNight > .01) {
    // The moon, with the light on the side it really has tonight.
    vec3 m = uSun, right = normalize(cross(m, vec3(0., 1., 0.))), up = cross(right, m);
    vec2 q = vec2(dot(d, right), dot(d, up)) / uMoon.x;
    float r2 = dot(q, q), front = step(0., dot(d, m));
    c += uNight * uSunCol * (.26 * pow(s, 420.) + .13 * pow(s, 60.) + .05 * pow(s, 9.)) * uMoon.w;
    if (r2 < 1.1 && front > .5) {
      float z = sqrt(max(0., 1. - r2));
      vec3 n = vec3(q, z);
      float lit = smoothstep(-.06, .14, dot(n, vec3(uMoon.y * .93, uMoon.y * .36, uMoon.z)));
      float sea = textureLod(uNoise, q * .11 + .3, 0.).x + .5 * textureLod(uNoise, q * .3 + .1, 0.).x;
      vec3 face = mix(c * 1.12 + .006, vec3(1., .97, .9) * (.86 + .46 * sea) * 1.25, lit);
      c = mix(c, face, uNight * smoothstep(1.02, .96, r2));
    }
  }
  return c;
}

// ---- glass

${OUTLINE}
float solid(int i, vec3 p) {
  float d = outline(i, p.xy), r = uBase[i].w;
  float h = uGeo[i].w + uExt[i].w * smoothstep(0., .9, -d);
  vec2 w = vec2(d + r, abs(p.z) - h + r);
  return min(max(w.x, w.y), 0.) + length(max(w, 0.)) - r;
}
vec3 facing(int i, vec3 p) {
  const vec2 e = vec2(.014, -.014);
  return normalize(e.xyy * solid(i, p + e.xyy) + e.yyx * solid(i, p + e.yyx) + e.yxy * solid(i, p + e.yxy) + e.xxx * solid(i, p + e.xxx));
}

struct Hit { float t; float a; int id; };

// The nearest piece of glass along a ray. "a" is below 1 when the ray only just touches it, which keeps edges smooth.
Hit trace(vec3 o, vec3 d, float far, int steps, float from) {
  Hit h = Hit(far, 0., -1);
  for (int i = 0; i < COUNT; i++) {
    if (i >= uCount) break;
    if (uLite[i].w < .01) continue;
    vec3 lo = (o - uPos[i].xyz) * uRot[i], ld = d * uRot[i];
    vec3 inv = 1. / (ld + vec3(1e-6));
    vec3 a = (-uExt[i].xyz - lo) * inv, b = (uExt[i].xyz - lo) * inv;
    vec3 lo3 = min(a, b), hi3 = max(a, b);
    float t0 = max(max(max(lo3.x, lo3.y), lo3.z), 0.), t1 = min(min(min(hi3.x, hi3.y), hi3.z), h.a > .99 ? h.t : far);
    if (t0 >= t1) continue;
    float t = t0, near = 1e3, at = t0;
    for (int k = 0; k < 40; k++) {
      if (k >= steps) break;
      float s = solid(i, lo + ld * t);
      float w = s / (uPix * (t + from) + 1e-4);
      if (s < .0014) { near = 0.; at = t; break; }
      if (w < near) { near = w; at = t; }
      t += s * .9;
      if (t > t1) break;
    }
    float cover = clamp(1.1 - near, 0., 1.);
    if (cover > .99 && t < t1) { if (t < h.t || h.a < .99) h = Hit(t, 1., i); }
    else if (cover > h.a && h.a < .99) h = Hit(at, cover, i);
  }
  return h;
}

// Sunlight on its way to a point takes on the colour of any glass it passes through.
// The last number is how much of the open sky the glass leaves uncovered there.
vec4 stained(vec3 p, float blur) {
  vec3 c = vec3(1.);
  float open = 1.;
  for (int i = 0; i < COUNT; i++) {
    if (i >= uCount) break;
    vec3 lo = (p - uPos[i].xyz) * uRot[i], ld = uSun * uRot[i];
    float t = -lo.z / ld.z;
    if (t <= 0.) continue;
    vec2 q = lo.xy + ld.xy * t;
    if (any(greaterThan(abs(q), uExt[i].xy + .35))) continue;
    float s = outline(i, q), soft = .012 + t * .010 + blur;
    float in1 = smoothstep(soft, -soft, s) * uLite[i].w;
    float rim = exp(-pow((s + .05 + soft) / (.03 + soft), 2.)) + .35 * exp(-pow((s + .16 + soft) / (.05 + soft), 2.));
    vec3 tint = pow(uBase[i].rgb, vec3(.62)) * .95 + uLite[i].rgb * rim * 1.5;
    c = mix(c, tint, in1);
    open *= mix(1., smoothstep(-.22, .30, s) * .55 + .45, uLite[i].w * smoothstep(.9, .1, t));
  }
  return vec4(c, open);
}

// The folders inside a map piece show as facets in the glass.
vec3 facets(int i, vec3 lp, float front, float px, vec3 col) {
  float melt = uGeo[i].z;
  if (melt < .5 || i >= PIECES) return col;
  vec4 tile = textureLod(uShape, vec3(lp.xy / uGeo[i].y * .5 + .5, uPos[i].w), 0.);
  float cell = tile.b * uGeo[i].y, show = smoothstep(.75, 1., melt) * smoothstep(.5, .95, front);
  vec3 lite = uLite[i].rgb;
  col = mix(col, col * 1.12 + lite * .10, show * smoothstep(px, -px, cell) * (.35 + .65 * tile.a));
  return col + (lite * .30 + .08) * show * smoothstep(px + .005, 0., abs(cell)) * .8;
}

// A map piece is thicker in the middle, so its colour is deeper there. That also makes the names easy to read.
vec3 thickness(int i, vec3 lp) {
  if (uGeo[i].z < .5 || i >= PIECES) return vec3(1.);
  float middle = smoothstep(.06, .62, -outline(i, lp.xy)) * smoothstep(.7, 1., uGeo[i].z);
  return mix(vec3(1.), .24 + uBase[i].rgb * .60, middle * uDim[i]);
}

// Glass without anything behind it: for reflections, and for what lies under water.
vec3 plain(int i, vec3 lp, vec3 ln, vec3 n, vec3 d, float px) {
  float to = max(dot(d, uSun), 0.), up = n.y * .5 + .5;
  vec3 body = mix(uBase[i].rgb, uLite[i].rgb, mix(.10 + .34 * up, .04 + .22 * up, uGeo[i].z));
  vec3 c = body * (uAmb * (.55 + .5 * up) + uSunCol * (.16 + .16 * max(dot(n, uSun), 0.) + .5 * pow(to, 4.)));
  return facets(i, lp, ln.z, px, c * thickness(i, lp)) + uLite[i].rgb * uGlow * .55;
}

// ---- water and sand

vec3 wave(vec2 p, float foot) {
  float deep = clamp((uTide - bed(p)) * .8, 0., 1.);
  float a = mix(.16, 1., deep) * uCalm;
  vec3 s = vec3(0.);
  vec2 k = vec2(.55, 1.);
  float sc = .030;
  vec4 n = textureLod(uNoise, p * k * sc + uTime * vec2(.0021, -.0074), lodOf(foot, sc));
  s += .30 * a * vec3(n.x, n.yz * k * sc);
  sc = .083;
  n = textureLod(uNoise, p * k * sc + uTime * vec2(-.0065, -.0190), lodOf(foot, sc));
  s += .085 * a * vec3(n.x, n.yz * k * sc);
  sc = .21; k = vec2(.8, 1.);
  n = textureLod(uNoise, p * k * sc + uTime * vec2(.0180, -.0360), lodOf(foot, sc));
  s += .030 * a * vec3(n.x, n.yz * k * sc);
  sc = .57;
  n = textureLod(uNoise, p * k * sc + uTime * vec2(-.045, -.060), lodOf(foot, sc));
  s += .008 * mix(.5, 1., a) * vec3(n.x, n.yz * k * sc);
  for (int i = 0; i < RINGS; i++) {
    vec4 r = uRing[i];
    if (r.w < .002) continue;
    vec2 v = p - r.xy;
    float far = length(v) + 1e-4, front = r.z * 1.15, off = (far - front) / (.22 + r.z * .16);
    float env = r.w * exp(-off * off) * exp(-r.z * 1.3);
    s += .02 * env * vec3(sin(off * 5.), v / far * cos(off * 5.) * 5. / (.22 + r.z * .16));
  }
  return s;
}

vec3 ribs(vec2 p, float foot) {
  vec4 n = textureLod(uNoise, p * .041 + .1, lodOf(foot, .041));
  vec4 m = textureLod(uNoise, p * .13 + .37, lodOf(foot, .13));
  float ph = p.y * 12. + n.x * 21. + m.x * 4.;
  float keep = smoothstep(.34, .07, foot);
  float s = sin(ph), c = cos(ph);
  vec2 g = vec2(0., 12.) + 21. * .041 * n.yz + 4. * .13 * m.yz;
  return vec3(.011 * (s + .3 * s * s), .011 * (c + .6 * s * c) * g) * keep;
}

/** What a flat surface mirrors. Wet sand is rough, so it only shows what is closer than the reach. */
vec3 mirror(vec3 p, vec3 r, float from, float reach) {
  Hit h = trace(p, r, 60., 24, from);
  vec3 c = h.a > .99 ? vec3(0.) : sky(r, 1.);
  if (h.id >= 0) {
    vec3 lp = (p + r * h.t - uPos[h.id].xyz) * uRot[h.id], ln = facing(h.id, lp);
    c = mix(c, plain(h.id, lp, ln, uRot[h.id] * ln, r, .02), h.a * uLite[h.id].w);
  }
  if (uBusy > .5) {
    vec3 into = vec3(r.x, -r.y, r.z);
    Thing m = thing(uTwins, uTwinsFar, onScreen(p));
    float gap = m.a > 0. ? clamp(m.t - from, 0., 14.) : 1.2;
    m = thing(uTwins, uTwinsFar, onScreen(p + into * gap));
    if (m.a > 0. && m.t - from < h.t + .3) c = mix(c, m.c, m.a * smoothstep(reach, reach * .5, m.t - from));
  }
  return c;
}

float sunlight(vec3 r, float rough) {
  float s = max(dot(r, uSun), 0.);
  float k = 1. / (rough * rough);
  return pow(s, k) * k * .012;
}

vec3 sand(vec3 p, vec3 d, float foot, float under, vec4 sunTint, float from) {
  vec3 rib = ribs(p.xz, foot);
  vec4 big = textureLod(uNoise, p.xz * .06 + .5, lodOf(foot, .06));
  // Turned and mixed, so that no pattern repeats.
  vec4 fine = textureLod(uNoise, mat2(.8, .6, -.6, .8) * p.xz * 1.7, lodOf(foot, 1.7));
  float grain = .6 * textureLod(uNoise, mat2(.28, .96, -.96, .28) * p.xz * 5.3, lodOf(foot, 5.3)).x + .7 * textureLod(uNoise, mat2(.6, -.8, .8, .6) * p.xz * 3.7, lodOf(foot, 3.7)).x;
  float wet = max(under, smoothstep(.05, -.09, p.y - uWet + big.x * .16));
  float tilt = slopeAt(p.z);
  vec3 flatN = normalize(vec3(0., 1., -tilt));
  vec3 n = normalize(vec3(-rib.y - fine.y * .008, 1., -tilt - rib.z - fine.z * .008));
  vec3 skin = uSand * (.93 + .22 * big.x + .16 * fine.x + .34 * grain);
  skin = mix(skin, skin * vec3(.50, .47, .46), wet * uSoak);
  float nl = max(dot(n, uSun), 0.), lit = shadow(p, spin(gl_FragCoord.xy));
  vec3 c = skin * (uAmb * sunTint.a * (1. - rib.x * 9.) * touching(p.xz) + uSunCol * nl * sunTint.rgb * lit);
  if (under < .5 && wet > .01) {
    // Water left behind lies in the hollows and shines like a mirror.
    float pool = smoothstep(-.35, .5, -rib.x * 70. + big.x * 2.6 + .18);
    vec3 fn = normalize(mix(n, flatN, .55 + .45 * pool));
    float f = .025 + .975 * pow(1. - max(dot(-d, fn), 0.), 5.);
    vec3 r = reflect(d, fn);
    r.y = abs(r.y) + .001;
    // From above there's hardly a reflection, so it isn't worth looking for one.
    float much = clamp(f * mix(.5, 1., pool) + .05 * pool, 0., 1.) * wet;
    c = mix(c, much > .076 ? mirror(p + fn * .01, r, from, 4.4) : sky(r, 1.), much);
    c += uSunCol * sunlight(r, mix(.16, .05, pool)) * f * wet * sunTint.rgb * 1.2 * lit;
  }
  return c;
}

struct Land { float t; float deep; vec3 p; vec3 n; int kind; };

Land land(vec3 o, vec3 d) {
  Land g = Land(1e4, 0., o + d * 1e4, vec3(0., 1., 0.), 0);
  if (d.y > -1e-4) return g;
  float tw = (uTide - o.y) / d.y, ts = max((-1.05 - o.y) / d.y, 0.);
  if (tw < 0.) tw = 1e4;
  for (int i = 0; i < 4; i++) {
    vec3 q = o + d * ts;
    ts = clamp(ts - (q.y - bed(q.xz)) / min(d.y - slopeAt(q.z) * d.z, -.004), 0., 1e4);
  }
  if (min(ts, tw) > FAR) return g;
  float slant = 1. / sqrt(max(abs(d.y), .03));
  if (tw < ts * 1.5 + 2.) {
    float t = min(tw, FAR);
    vec3 w = vec3(0.);
    for (int i = 0; i < 3; i++) {
      vec3 q = o + d * t;
      w = wave(q.xz, t * uPix * slant);
      t = clamp((uTide + w.x - o.y) / d.y, 0., FAR);
    }
    vec3 p = o + d * t;
    float deep = uTide + w.x - bed(p.xz);
    if (deep > 0.) return Land(t, deep, p, normalize(vec3(-w.y, 1., -w.z)), 2);
  }
  if (ts < FAR) return Land(ts, 0., o + d * ts, vec3(0., 1., 0.), 1);
  return g;
}

vec3 shade(Land g, vec3 d) {
  if (g.kind == 0) return sky(d, 0.);
  float foot = g.t * uPix / sqrt(max(abs(d.y), .03));
  if (g.kind == 1) return sand(g.p, d, foot, 0., stained(g.p, 0.), g.t);

  // Water. Look down through the surface first.
  vec3 n = g.n;
  float facingUs = max(dot(-d, n), 0.);
  float f = .02 + .98 * pow(1. - facingUs, 5.);
  f *= .86;
  vec3 r = refract(d, n, .752);
  float k = r.y - slopeAt(g.p.z) * r.z;
  float down = k < -.02 ? min((bed(g.p.xz) - g.p.y) / k, 24.) : 24.;
  vec3 q = g.p + r * down;
  vec4 light = stained(g.p - vec3(0., g.deep * .5, 0.), .03);
  vec3 tint = light.rgb;
  float shallow = exp(-g.deep * 1.1);
  vec3 soak = exp(-down * uClear);
  // Light bends at the surface and draws moving lines on the sand.
  float n1 = textureLod(uNoise, q.xz * .060 + uTime * vec2(.0040, .0026), lodOf(foot, .06)).w, n2 = textureLod(uNoise, q.xz * .083 - uTime * vec2(.0034, .0048), lodOf(foot, .083)).w;
  float net2 = pow(clamp(1. - (n1 + n2) * 2.4, 0., 1.), 3.) * smoothstep(0., .22, g.deep) * shallow;
  vec3 c = down < 8. ? sand(q, r, foot, 1., vec4(tint * (.80 + 1.9 * net2), light.a * (.92 + 1.15 * net2)), g.t) : uDeep;
  Hit h = trace(g.p, r, down, 24, g.t);
  if (h.id >= 0) {
    vec3 lp = (g.p + r * h.t - uPos[h.id].xyz) * uRot[h.id], ln = facing(h.id, lp);
    c = mix(c, plain(h.id, lp, ln, uRot[h.id] * ln, d, foot * 1.4) * (1. + 1.3 * net2), h.a * uLite[h.id].w);
    down = mix(down, h.t * .12, h.a);
    soak = exp(-down * uClear);
  }
  vec3 body = mix(uDeep, uTurq, shallow) * mix(vec3(1.), tint, .45);
  if (uBusy > .5) {
    vec2 bend = n.xz * vec2(1., .5) * min(g.deep, 1.2) * .10 / (g.t * uTan * .2 + .2);
    Thing u = thing(uThings, uThingsFar, onScreen(g.p) + bend);
    if (u.a > 0. && u.t > g.t) { c = mix(c, u.c * (1. + 1.3 * net2), u.a); soak = mix(soak, exp(-(u.t - g.t) * uClear), u.a); }
  }
  c = mix(body, c, soak);

  // Then add what the surface reflects.
  vec3 m = reflect(d, n);
  m.y = abs(m.y) + .002;
  vec3 up = g.t < 70. && f > .05 ? mirror(g.p + vec3(0., .01, 0.), m, g.t, 1e4) : sky(m, 1.);
  c = mix(c, up, f);
  float rough = clamp(.055 + foot * .16, .055, .24);
  c += uSunCol * sunlight(m, rough) * (f + .05) * mix(.9, 1.5, smoothstep(5., 60., g.t)) * mix(tint, vec3(1.), .25);

  // Foam where the water ends: a bright rim, then lace that thins out.
  vec2 drift = g.p.xz + vec2(sin(uTime * .11) * .4, -uTime * .06);
  float lace = min(textureLod(uNoise, drift * .11, lodOf(foot, .11)).w, textureLod(uNoise, drift * .23 + .4, lodOf(foot, .23)).w + .03);
  float rag = textureLod(uNoise, drift * .16 + .2, lodOf(foot, .16)).x;
  float d1 = g.deep + rag * .05;
  float edge = clamp(1. - d1 / (.115 + .03 * sin(uTime * .37 + g.p.x * .5)), 0., 1.);
  float bubbles = textureLod(uNoise, drift * .9, lodOf(foot, .9)).w;
  float foam = smoothstep(.40 * edge * edge + .02 * edge, .0, lace * (.75 + bubbles * 1.3));
  foam = max(foam * step(.001, edge), smoothstep(.022, .002, d1)) * smoothstep(110., 20., g.t);
  c = mix(c, uAmb * .92 + uSunCol * .26 * tint, foam * .9);
  return c;
}

vec3 haze(vec3 c, vec3 d, float t) {
  float k = .92 - .92 * exp(-t * t * .000016);
  vec3 air = sky(normalize(vec3(d.x, .012, d.z)), 1.);
  return mix(c, air, clamp(k, 0., 1.));
}

vec3 view(Land g, vec3 d) { return g.kind == 0 ? sky(d, 0.) : haze(shade(g, d), d, g.t); }

void main() {
  vec2 uv = (gl_FragCoord.xy * 2. - uRes) / uRes.y + uShift;
  vec3 o = uEye, d = normalize(uAim * vec3(uv * uTan, 1.));
  Land g = land(o, d);
  Hit h = trace(o, d, g.t, 40, 0.);
  vec3 c = vec3(0.);
  Thing near = thing(uThings, uThingsFar, gl_FragCoord.xy / uRes);
  if (near.a > .99 && near.t < min(g.t, h.id >= 0 ? h.t : 1e4)) { O = vec4(haze(near.c, d, near.t), 1.); return; }
  if (h.a < .99) c = view(g, d);
  if (near.a > 0. && near.t < g.t && near.t > h.t) { c = mix(c, haze(near.c, d, near.t), near.a); near.a = 0.; }
  if (h.id >= 0) {
    int i = h.id;
    vec3 p = o + d * h.t, lp = (p - uPos[i].xyz) * uRot[i];
    vec3 ln = facing(i, lp), n = uRot[i] * ln;
    float side = max(dot(-d, n), 0.);
    // Bend the ray and follow it to the other side of the glass.
    vec3 bent = refract(d, n, .80), lb = bent * uRot[i];
    float thick = .02;
    for (int k = 0; k < 9; k++) {
      float s = -solid(i, lp + lb * thick);
      thick += max(s, .012);
      if (s < .002 && k > 1) break;
    }
    vec3 q = p + bent * thick;
    vec3 on = normalize(mix(d, bent, .75));
    Land g2 = land(q, on);
    vec3 behind;
    if (g2.kind == 0) behind = sky(on, 1.);
    else if (g2.kind == 1) behind = sand(g2.p, on, .30 + g2.t * uPix * 3., 0., vec4(1.), g2.t);
    else {
      float fs = .02 + .8 * pow(1. - abs(on.y), 5.);
      vec3 below = mix(uSand * (uAmb * .8 + uSunCol * .5), uDeep * 1.5, 1. - exp(-g2.deep * 2.2));
      behind = mix(below, sky(reflect(on, normalize(g2.n + vec3(0., 5., 0.))), 1.), fs);
    }
    if (uBusy > .5) {
      // What stands behind the glass, seen through it.
      Thing b = thing(uThings, uThingsFar, gl_FragCoord.xy / uRes);
      float gap = b.a > 0. && b.t > h.t ? b.t - h.t : 1.5;
      b = thing(uThings, uThingsFar, onScreen(q + on * gap));
      if (b.a > 0. && b.t > h.t + thick * .5 && b.t < h.t + g2.t + .2) behind = mix(behind, haze(b.c, d, b.t), b.a);
    }
    if (i >= PIECES) behind = mix(behind, uAmb * .62 + uSunCol * .34, .88);
    float lit = shadow(p + n * .02, spin(gl_FragCoord.xy));
    vec3 sunCol = uSunCol * mix(.32, 1., lit);
    vec3 base = uBase[i].rgb, lite = uLite[i].rgb;
    vec4 mott = textureLod(uNoise, lp.xy * .19 + float(i) * .17, 0.);
    float melt = uGeo[i].z;
    vec3 keep = exp(log(max(base, .012)) * thick * mix(1.55, 2.3, melt));
    float to = max(dot(d, uSun), 0.), wrap = dot(n, uSun) * .5 + .5, upw = n.y * .5 + .5;
    vec3 inner = mix(base, lite, clamp(.16 + .55 * mott.x + .30 * upw, 0., 1.));
    vec3 milk = inner * (uAmb * (.30 + .45 * upw) + sunCol * (.16 * wrap * wrap + .60 * pow(to, 6.) * exp(-thick * 1.2)));
    vec3 col = behind * keep * 1.12 + milk * mix(.52, .66, melt);
    col = facets(i, lp, ln.z, max(h.t * uPix, .006) * 1.4, col * thickness(i, lp));
    // Reflections: the sky, and one soft bright window of light that makes it look wet.
    float f = .04 + .96 * pow(1. - side, 5.);
    vec3 m = reflect(d, n);
    vec3 seen = m.y > 0. ? sky(m, 1.) : mix(uDeep * 1.5, uSand * uAmb, .5);
    col = mix(col, seen, f * .8);
    float pane = smoothstep(.80, .93, dot(m, normalize(vec3(-.55, .78, mix(.55, -.10, melt)))));
    col += (sunCol * .20 + uAmb * .16) * pane * mix(.75, .55, melt);
    col += sunCol * (sunlight(m, .22) * .10 + sunlight(m, .06) * .10);
    col += lite * pow(1. - side, 2.5) * .30 * (uAmb * .8 + sunCol * .3);
    col += (lite * .8 + base * .5) * uGlow * (.55 + .9 * exp(-thick * 1.6) + .5 * mott.x);
    // The part that was under water is darker and shinier for a while.
    float wet = smoothstep(.04, -.04, p.y - uWet + mott.x * .06) * (1. - melt);
    col *= 1. - .10 * wet;
    col = haze(col, d, h.t);
    float a = h.a * uLite[i].w;
    if (a < .99 && h.a > .99) c = view(g, d);
    c = mix(c, col, a);
  }
  if (near.a > 0. && near.t < g.t) c = mix(c, haze(near.c, d, near.t), near.a);
  O = vec4(max(c, 0.), 1.);
}`;

  const SHRINK = `${HEAD}
uniform sampler2D uFrom; uniform vec2 uStep; uniform float uCut;
out vec4 O;
void main() {
  vec2 uv = gl_FragCoord.xy * uStep;
  vec3 c = vec3(0.);
  for (int y = -1; y <= 1; y += 2) for (int x = -1; x <= 1; x += 2) c += min(textureLod(uFrom, uv + vec2(x, y) * uStep * .5, 0.).rgb, 24.);
  c *= .25;
  float l = max(c.r, max(c.g, c.b));
  O = vec4(c * smoothstep(uCut, uCut * 2.2, l), 1.);
}`;

  const BLUR = `${HEAD}
uniform sampler2D uFrom; uniform vec2 uStep;
out vec4 O;
void main() {
  vec2 size = vec2(textureSize(uFrom, 0)), uv = gl_FragCoord.xy / size;
  vec3 c = textureLod(uFrom, uv, 0.).rgb * .1964;
  c += (textureLod(uFrom, uv + uStep * 1.411, 0.).rgb + textureLod(uFrom, uv - uStep * 1.411, 0.).rgb) * .2969;
  c += (textureLod(uFrom, uv + uStep * 3.294, 0.).rgb + textureLod(uFrom, uv - uStep * 3.294, 0.).rgb) * .0945;
  c += (textureLod(uFrom, uv + uStep * 5.176, 0.).rgb + textureLod(uFrom, uv - uStep * 5.176, 0.).rgb) * .0104;
  O = vec4(c, 1.);
}`;

  // Smooths edges, adds the glow and turns light into screen colours.
  const FINISH = `${HEAD}
uniform sampler2D uFrom, uBloom;
uniform vec2 uRes; uniform float uTime, uGain, uFade;
out vec4 O;
vec3 tone(vec3 c) {
  c *= uGain;
  const float knee = .55;
  c = mix(c, knee + (1. - knee) * (1. - exp(-(c - knee) / (1. - knee))), step(knee, c));
  c = pow(max(c, 0.), vec3(1. / 2.2));
  c = mix(c, c * c * (3. - 2. * c), .22);
  float l = dot(c, vec3(.2126, .7152, .0722));
  return clamp(mix(vec3(l), c, 1.12), 0., 1.);
}
vec3 at(vec2 uv) { return tone(textureLod(uFrom, uv, 0.).rgb); }
float luma(vec3 c) { return dot(c, vec3(.299, .587, .114)); }
void main() {
  vec2 px = 1. / vec2(textureSize(uFrom, 0)), uv = gl_FragCoord.xy / uRes;
  vec3 m = at(uv);
  vec3 a = at(uv + vec2(-1., -1.) * px), b = at(uv + vec2(1., -1.) * px), c = at(uv + vec2(-1., 1.) * px), e = at(uv + vec2(1., 1.) * px);
  float la = luma(a), lb = luma(b), lc = luma(c), le = luma(e), lm = luma(m);
  float lo = min(lm, min(min(la, lb), min(lc, le))), hi = max(lm, max(max(la, lb), max(lc, le)));
  vec3 col = m;
  if (hi - lo > .045) {
    vec2 dir = vec2(-((la + lb) - (lc + le)), (la + lc) - (lb + le));
    float cut = 1. / (min(abs(dir.x), abs(dir.y)) + max((la + lb + lc + le) * .03125, .0078));
    dir = clamp(dir * cut, -6., 6.) * px;
    vec3 x = .5 * (at(uv + dir * (1. / 3. - .5)) + at(uv + dir * (2. / 3. - .5)));
    vec3 y = x * .5 + .25 * (at(uv - dir * .5) + at(uv + dir * .5));
    float ly = luma(y);
    col = ly < lo || ly > hi ? x : y;
  }
  vec3 glow = textureLod(uBloom, uv, 0.).rgb;
  col = 1. - (1. - col) * (1. - clamp(tone(glow * .55), 0., 1.) * .62);
  vec2 q = uv - .5;
  col *= 1. - dot(q, q) * .22;
  float dither = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(.06711056, .00583715)) + fract(uTime) * .7));
  col += (dither - .5) / 160.;
  O = vec4(col, 1.) * uFade;
}`;

  // ---------------------------------------------------------------- small helpers

  const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
  const mix = (a, b, t) => a + (b - a) * t;
  const mix3 = (a, b, t) => a.map((v, i) => mix(v, b[i], t));
  const ramp = (v, a, b) => { const t = clamp((v - a) / (b - a)); return t * t * (3 - 2 * t); };
  const norm = v => { const l = Math.hypot(...v); return v.map(x => x / l); };
  const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
  const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  /** "#1775BE" as light, not as a screen colour. */
  const light = hex => [1, 3, 5].map(i => { const v = parseInt(hex.slice(i, i + 2), 16) / 255; return v <= .04045 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4; });

  /** The app's own sea glass colours. */
  const HUES = {
    ocean: ['#5CC3F2', '#1775BE'], coral: ['#FFB199', '#D4452F'], lagoon: ['#5FE0B8', '#0A8463'], amber: ['#FFE08A', '#EFA022'],
    violet: ['#CBA6FF', '#8648D2'], kelp: ['#A5E07A', '#35852C'], rose: ['#FFA6E0', '#BD359A'], stone: ['#DCEAF2', '#86A6BC'],
  };
  for (const k in HUES) HUES[k] = HUES[k].map(light);

  /** The same beach as in the shader. */
  const bed = (z, x = 0) => -1.05 + .0775 * z - .0425 * (Math.sqrt(z * z + 4) - 2) + .035 * Math.sin(x * .42 + 1.1) + .025 * Math.sin(x * .17 - z * .31);
  const slopeAt = z => .0775 - .0425 * z / Math.sqrt(z * z + 4);

  // ---------------------------------------------------------------- the scene

  function Sea(canvas, shapes, options = {}) {
    const gl = canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false, stencil: false, powerPreference: 'high-performance', preserveDrawingBuffer: !!options.keep });
    if (!gl) return null;
    const half = gl.getExtension('EXT_color_buffer_float') || gl.getExtension('EXT_color_buffer_half_float');
    if (!half) return null;
    gl.getExtension('OES_texture_float_linear');
    const parallel = gl.getExtension('KHR_parallel_shader_compile');

    const compile = source => {
      const make = (type, text) => { const s = gl.createShader(type); gl.shaderSource(s, text); gl.compileShader(s); return s; };
      const p = gl.createProgram();
      p.parts = [make(gl.VERTEX_SHADER, FULL), make(gl.FRAGMENT_SHADER, source)];
      p.parts.forEach(s => gl.attachShader(p, s));
      gl.linkProgram(p);
      return p;
    };
    const finish = p => {
      if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(p.parts.map(s => gl.getShaderInfoLog(s)).join('\n') || gl.getProgramInfoLog(p));
      p.at = {};
      for (let i = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS) - 1; i >= 0; i--) {
        const name = gl.getActiveUniform(p, i).name;
        p.at[name.replace('[0]', '')] = gl.getUniformLocation(p, name);
      }
      return p;
    };
    const programs = { bake: compile(BAKE), noise: compile(NOISE), scene: compile(SCENE), shrink: compile(SHRINK), blur: compile(BLUR), finish: compile(FINISH) };
    const beach = window.Beach(gl, { light: COLOURED, shadeSize: options.small ? 1024 : 2048 });

    const corners = gl.createVertexArray();
    gl.bindVertexArray(corners);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    gl.disable(gl.DEPTH_TEST);

    const texture = (target, filter, wrap) => {
      const t = gl.createTexture();
      gl.bindTexture(target, t);
      gl.texParameteri(target, gl.TEXTURE_MIN_FILTER, filter === 'mips' ? gl.LINEAR_MIPMAP_LINEAR : filter);
      gl.texParameteri(target, gl.TEXTURE_MAG_FILTER, filter === 'mips' ? gl.LINEAR : filter);
      gl.texParameteri(target, gl.TEXTURE_WRAP_S, wrap);
      gl.texParameteri(target, gl.TEXTURE_WRAP_T, wrap);
      return t;
    };
    const frame = gl.createFramebuffer();
    const drawTo = (tex, w, h, layer) => {
      gl.bindFramebuffer(gl.FRAMEBUFFER, tex ? frame : null);
      if (tex && layer !== undefined) gl.framebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, tex, 0, layer);
      else if (tex) gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
      gl.viewport(0, 0, w, h);
    };
    const bind = (unit, target, tex) => { gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(target, tex); };
    const draw = () => { gl.bindVertexArray(corners); gl.drawArrays(gl.TRIANGLES, 0, 3); };

    // ---- outlines

    let noise, outlines, layout;
    /** A phone gets a tall map, and "Low" on top of "Tide". */
    const isTall = () => canvas.clientWidth / canvas.clientHeight < .9;

    function ring(at, radii, k) {
      const n = radii.length, p = radii.map((r, i) => { const a = i / n * 2 * Math.PI; return [(at[0] + Math.cos(a) * r) * k, (at[1] - Math.sin(a) * r) * k]; });
      // The same rounding as in the app: a curve through the middle of every side.
      const out = [];
      for (let i = 0; i < n; i++) {
        const a = p[(i + n - 1) % n], b = p[i], c = p[(i + 1) % n];
        out.push([(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], [(a[0] + 6 * b[0] + c[0]) / 8, (a[1] + 6 * b[1] + c[1]) / 8]);
      }
      return out;
    }
    const sides = loops => loops.flatMap(l => l.map((p, i) => [...p, ...l[(i + 1) % l.length]]));

    function bake() {
      const tall = isTall(), map = tall ? shapes.tall : shapes.wide, k = tall ? .0098 : .0096;
      const lines = [], parts = [];
      const add = loops => { const s = sides(loops); const part = [lines.length, s.length]; lines.push(...s); return part; };
      layout = { tall, k, map, letters: [], pieces: [], shards: [] };
      shapes.letters.forEach((letter, i) => {
        const loops = letter.lines.map(l => Array.from({ length: l.length / 2 }, (_, j) => [l[2 * j] / 1000, l[2 * j + 1] / 1000]));
        const piece = map[i], reach = Math.max(...piece.r) * k * 1.1;
        parts.push({ half: [1.45, reach], list: [add(loops), add([ring([0, 0], piece.r, k)]), ...piece.inner.map(c => add([ring(c.at, c.r, k)]))] });
        layout.letters.push({ x: letter.x / 1000, w: letter.w / 2000, top: letter.top / 1000 });
        layout.pieces.push({ x: piece.at[0] * k, y: piece.at[1] * k, reach });
      });
      // Shards are plain pebbles, each with its own bumps.
      for (let s = 0; s < SHARDS; s++) {
        const r = Array.from({ length: 48 }, (_, j) => { const a = j / 48 * 2 * Math.PI; return 1 + .10 * Math.sin(a * 2 + s * 1.7) + .06 * Math.sin(a * 3 + s * 2.9) + .025 * Math.sin(a * 5 + s); });
        const part = add([ring([0, 0], r, 1)]);
        parts.push({ half: [1.35, 1.35], list: [part, part] });
      }
      const rows = Math.ceil(lines.length / 256), data = new Float32Array(rows * 256 * 4);
      lines.forEach((l, i) => data.set(l, i * 4));
      const lineTex = texture(gl.TEXTURE_2D, gl.NEAREST, gl.CLAMP_TO_EDGE);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA32F, 256, rows, 0, gl.RGBA, gl.FLOAT, data);

      if (outlines) gl.deleteTexture(outlines);
      outlines = texture(gl.TEXTURE_2D_ARRAY, gl.LINEAR, gl.CLAMP_TO_EDGE);
      gl.texStorage3D(gl.TEXTURE_2D_ARRAY, 1, gl.RGBA16F, TILE, TILE, COUNT);
      const p = programs.bake;
      gl.useProgram(p);
      bind(0, gl.TEXTURE_2D, lineTex);
      gl.uniform1i(p.at.uLines, 0);
      gl.uniform2f(p.at.uSize, TILE, TILE);
      parts.forEach((part, layer) => {
        drawTo(outlines, TILE, TILE, layer);
        gl.uniform2fv(p.at.uHalf, part.half);
        gl.uniform1i(p.at.uParts, part.list.length);
        gl.uniform2iv(p.at.uPart, new Int32Array(part.list.flat()));
        draw();
      });
      gl.deleteTexture(lineTex);
      layout.halves = parts.map(q => q.half);
    }

    function makeNoise() {
      noise = texture(gl.TEXTURE_2D, 'mips', gl.REPEAT);
      gl.texStorage2D(gl.TEXTURE_2D, 10, gl.RGBA16F, 512, 512);
      gl.useProgram(programs.noise);
      gl.uniform2f(programs.noise.at.uSize, 512, 512);
      drawTo(noise, 512, 512);
      draw();
      bind(0, gl.TEXTURE_2D, noise);
      gl.generateMipmap(gl.TEXTURE_2D);
    }

    // ---- pictures on the way to the screen

    /** A picture of the things on the beach: their colours, and how far away they are. With `smooth`, edges get several samples. */
    function layer(make, w, h, smooth) {
      const l = { w, h, colour: make(w, h, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE), far: make(w, h, gl.R16F, gl.RED, gl.HALF_FLOAT), frames: [], buffers: [] };
      const most = [gl.RGBA8, gl.R16F, gl.DEPTH_COMPONENT24].map(f => gl.getInternalformatParameter(gl.RENDERBUFFER, f, gl.SAMPLES)?.[0] || 0), n = Math.min(smooth, ...most);
      const attach = (format, at, samples) => { const b = gl.createRenderbuffer(); gl.bindRenderbuffer(gl.RENDERBUFFER, b); gl.renderbufferStorageMultisample(gl.RENDERBUFFER, samples, format, w, h); gl.framebufferRenderbuffer(gl.FRAMEBUFFER, at, gl.RENDERBUFFER, b); l.buffers.push(b); };
      const open = () => { const f = gl.createFramebuffer(); gl.bindFramebuffer(gl.FRAMEBUFFER, f); l.frames.push(f); return f; };
      const plain = open();
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, l.colour, 0);
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT1, gl.TEXTURE_2D, l.far, 0);
      l.draw = plain;
      if (n > 1) { l.draw = open(); l.plain = plain; attach(gl.RGBA8, gl.COLOR_ATTACHMENT0, n); attach(gl.R16F, gl.COLOR_ATTACHMENT1, n); }
      attach(gl.DEPTH_COMPONENT24, gl.DEPTH_ATTACHMENT, n > 1 ? n : 0);
      gl.drawBuffers([gl.COLOR_ATTACHMENT0, gl.COLOR_ATTACHMENT1]);
      return l;
    }
    const free = l => { gl.deleteTexture(l.colour); gl.deleteTexture(l.far); l.frames.forEach(f => gl.deleteFramebuffer(f)); l.buffers.forEach(b => gl.deleteRenderbuffer(b)); };
    const NOTHING = new Float32Array(4), FARTHEST = new Float32Array([1]);
    function drawLayer(l, paint) {
      gl.bindFramebuffer(gl.FRAMEBUFFER, l.draw);
      gl.viewport(0, 0, l.w, l.h);
      gl.clearBufferfv(gl.COLOR, 0, NOTHING); gl.clearBufferfv(gl.COLOR, 1, NOTHING); gl.clearBufferfv(gl.DEPTH, 0, FARTHEST);
      paint();
      if (!l.plain) return;
      // Several samples become one, first for the colours and then for the distances.
      gl.bindFramebuffer(gl.READ_FRAMEBUFFER, l.draw); gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, l.plain);
      for (const [i, out] of [[0, [gl.COLOR_ATTACHMENT0, gl.NONE]], [1, [gl.NONE, gl.COLOR_ATTACHMENT1]]]) { gl.readBuffer(gl.COLOR_ATTACHMENT0 + i); gl.drawBuffers(out); gl.blitFramebuffer(0, 0, l.w, l.h, 0, 0, l.w, l.h, gl.COLOR_BUFFER_BIT, gl.NEAREST); }
      gl.drawBuffers([gl.COLOR_ATTACHMENT0, gl.COLOR_ATTACHMENT1]);
    }

    let size = null, scale = options.scale || 1;
    function resize() {
      const w = Math.max(2, Math.round(canvas.clientWidth * scale)), h = Math.max(2, Math.round(canvas.clientHeight * scale));
      if (size && size.w === w && size.h === h) return;
      if (size) { [size.full, ...size.small].forEach(t => gl.deleteTexture(t)); [size.things, size.twins].forEach(free); }
      canvas.width = w; canvas.height = h;
      const make = (a, b, inner = gl.RGBA16F, format = gl.RGBA, type = gl.HALF_FLOAT) => { const t = texture(gl.TEXTURE_2D, gl.LINEAR, gl.CLAMP_TO_EDGE); gl.texImage2D(gl.TEXTURE_2D, 0, inner, a, b, 0, format, type, null); return t; };
      const sw = Math.max(2, w >> 2), sh = Math.max(2, h >> 2);
      size = { w, h, sw, sh, full: make(w, h), small: [make(sw, sh), make(sw, sh)], things: layer(make, w, h, w * h < 2.1e6 ? 4 : scale < 1.25 && w * h < 4.2e6 ? 2 : 0), twins: layer(make, Math.max(2, w >> 1), Math.max(2, h >> 1), 0) };
    }

    // ---------------------------------------------------------------- choreography

    const DAWN = {
      sun: norm([-.30, .128, -1]), sunCol: [1.55, .92, .50], low: light('#FFC07C'), mid: light('#FFD0C9'), top: light('#5FBDEC'), cloud: light('#F7A0A6'), amb: [.66, .78, .90],
      deep: light('#0C7CC0'), turq: light('#36BBD8'), clear: [1.9, .42, .14], sand: light('#F6DDBA'), soak: .80, gain: 1,
    };
    const MORNING = {
      sun: norm([-.62, .62, -.55]), sunCol: [1.16, .96, .72], low: light('#FFE9CC'), mid: light('#D3EEF8'), top: light('#4DB2E6'), cloud: light('#FFFFFF'), amb: [.60, .74, .90],
      deep: light('#0E86CE'), turq: light('#31BFDA'), clear: [1.9, .40, .12], sand: light('#FAE6C6'), soak: .34, gain: 1,
    };
    const NIGHT = {
      sun: [0, 0, -1], sunCol: [.62, .70, .86], low: light('#2F7CA6'), mid: light('#0F4470'), top: light('#04162B'), cloud: light('#3A6E92'), amb: [.12, .20, .30],
      deep: light('#07304C'), turq: light('#0C4A66'), clear: [1.7, .60, .40], sand: light('#8E8A86'), soak: .92, gain: 1,
    };
    const blend = (a, b, t) => Object.fromEntries(Object.keys(a).map(k => [k, typeof a[k] === 'number' ? mix(a[k], b[k], t) : k === 'sun' ? norm(mix3(a[k], b[k], t)) : mix3(a[k], b[k], t)]));

    /** What a cleanup takes: a pebble for each kind of file, and the piece it comes out of. The sizes are the app's sample data. */
    const LOOSE = [
      { from: 1, gb: 9.8, hue: 'ocean', off: [-.55, .35] }, { from: 5, gb: 8.4, hue: 'ocean', off: [.05, .25] }, { from: 1, gb: 6.4, hue: 'kelp', off: [.5, -.35] }, { from: 6, gb: 6.2, hue: 'amber', off: [0, .1] },
      { from: 1, gb: 4.9, hue: 'amber', off: [.55, .55] }, { from: 5, gb: 3.1, hue: 'coral', off: [-.1, -.5] }, { from: 5, gb: .9, hue: 'stone', off: [.5, -.2] },
    ];

    const state = {
      at: 0, night: 0, time: 0, look: [0, 0], fade: 1, moon: [.045, 1, 0, 1],
      lift: new Array(PIECES).fill(0),        // map pieces under the pointer
      sink: new Array(PIECES).fill(0),        // how far each letter is under water
      rings: [], ring: 0,
      isCalm: false,                          // for people who asked for less motion
      pointer: null,                          // where the pointer is on the beach
      free: null,                             // where the words leave sand free, as parts of the picture
    };
    const pos = new Float32Array(COUNT * 4), rot = new Float32Array(COUNT * 9), geo = new Float32Array(COUNT * 4), base = new Float32Array(COUNT * 4), lite = new Float32Array(COUNT * 4), ext = new Float32Array(COUNT * 4), rings = new Float32Array(RINGS * 4), dim = new Float32Array(COUNT);
    let view = null, clock = 0;

    // Palms, crabs, shells, coconuts and gulls live in beach.js. `on` is for the sounds.
    const on = {}, tell = name => (...rest) => on[name]?.(...rest);
    const life = window.Life((x, z) => bed(z, x), { step: tell('step'), snap: tell('snap'), thud: tell('thud'), splash: (x, z, k) => { addRing(x, z, 1 + 1.8 * k); tell('splash')(x, z, k); } });
    function addRing(x, z, strength) {
      state.rings[state.ring] = { x, z, t: state.time, s: strength };
      state.ring = (state.ring + 1) % RINGS;
    }

    /** Turns "tip" (lying down), "roll" and "yaw" into the three directions of an object. */
    function turn(i, tip, roll, yaw) {
      // The object's own x, y and z in the world.
      const ct = Math.cos(tip), st = Math.sin(tip), cr = Math.cos(roll), sr = Math.sin(roll), cy = Math.cos(yaw), sy = Math.sin(yaw);
      const put = (v, c) => { rot[i * 9 + c * 3] = v[0]; rot[i * 9 + c * 3 + 1] = v[1]; rot[i * 9 + c * 3 + 2] = v[2]; };
      const world = ([x, y, z]) => {
        [x, y] = [x * cr - y * sr, x * sr + y * cr];
        [y, z] = [y * ct - z * st, y * st + z * ct];
        [x, z] = [x * cy + z * sy, -x * sy + z * cy];
        return [x, y, z];
      };
      put(world([1, 0, 0]), 0); put(world([0, 1, 0]), 1); put(world([0, 0, 1]), 2);
    }

    /** Where everything is at this moment of the story. */
    function choreograph() {
      const s = state.at, n = state.night, tall = layout.tall, t = state.time;
      const aspect = canvas.clientWidth / canvas.clientHeight;
      const out = ramp(s, .05, .30);               // the tide goes out
      const melt = ramp(s, .31, .50);              // letters become the map
      const over = ramp(s, .28, .48);              // the camera moves above the beach
      const pop = ramp(s, .62, .69);               // loose pieces come up
      const waveIn = ramp(s, .685, .735), waveOut = ramp(s, .755, .83);
      const back = ramp(s, .885, .945);            // one comes back
      const colours = n ? { ...NIGHT, sun: norm(tall ? [.075, .17, -1] : [.245 * aspect, .205, -1]) } : blend(DAWN, MORNING, ramp(s, .16, .46));

      // Tide
      const swash = .030 * Math.sin(t * .62) + .014 * Math.sin(t * 1.13 + 1);
      const low = -1.40;
      let tide = mix(-.36, low, out), wet = Math.max(tide, mix(-.30, -.52, ramp(s, .18, .5)));
      const flood = (waveIn - waveOut) + .62 * (ramp(s, .855, .90) - ramp(s, .93, .985));
      const crest = tall ? -.16 : -.20;
      tide = mix(tide, crest, flood);
      wet = Math.max(wet, tide);
      if (n) { tide = -.36; wet = -.30; }
      tide += swash * mix(1, 1.5, out);

      // Letters, then map pieces
      const mapZ = tall ? 1.2 : 1.0;
      const gone = LOOSE.map((l, i) => ramp(s, .745 + i * .004, .79 + i * .006) - (i === 3 ? back : 0));
      const lost = new Array(PIECES).fill(0);
      LOOSE.forEach((l, i) => { lost[l.from] += l.gb * Math.max(ramp(s, .62, .69) - (i === 3 ? ramp(s, .925, .955) : 0), 0); });
      view.free = 81.8 + LOOSE.reduce((sum, l, i) => sum + l.gb * clamp(gone[i]), 0);
      for (let i = 0; i < PIECES; i++) {
        const L = layout.letters[i], P = layout.pieces[i], gb = layout.map[i].gb;
        const m = n ? 0 : ramp(melt, i * .045, .73 + i * .045), arc = Math.sin(Math.PI * m);
        const shrink = Math.sqrt(1 - lost[i] / gb);
        // On a phone "Low" stands on "Tide".
        const row = tall ? (i < 3 ? 1 : 0) : 0;
        const x = tall ? (i < 3 ? L.x + 3.17 : L.x - 2.89) : L.x;
        // Glass letters float at high tide, and settle on the sand when the water leaves.
        const float = .034 * Math.sin(t * .8 + i * 1.1) + .016 * Math.sin(t * 1.37 + i * 2.3), ground = bed(0, x) + .965, afloat = tide + .66;
        const lifted = clamp((afloat - ground) / .3), stand = [x, Math.max(ground, afloat) + float * lifted + row * 2.13 - state.sink[i], 0];
        const lie = [P.x, 0, mapZ - P.y];
        const bob = state.lift[i];
        const z = mix(stand[2], lie[2], m);
        const y = mix(stand[1], bed(lie[2], lie[0]) + .20, m) + arc * (.9 + .25 * (i % 3)) + bob * .32 * m;
        pos.set([mix(stand[0], lie[0], m), y, z, i], i * 4);
        turn(i, -m * (Math.PI / 2 - Math.atan(slopeAt(lie[2]))) + bob * .05 + lifted * .035 * Math.sin(t * .7 + i * 1.7), arc * .5 * (i % 2 ? 1 : -1) + lifted * .03 * Math.sin(t * .63 + i * 2.1), arc * .25 * (i % 2 ? -1 : 1) + lifted * .05 * Math.sin(t * .41 + i));
        const fill = ramp(m, .12, .88), sB = layout.halves[i][1] * shrink;
        const hue = HUES[layout.map[i].hue];
        dim[i] = /amber|stone/.test(layout.map[i].hue) ? 0 : tall ? 1.12 : .92;   // these two have dark names
        geo.set([layout.halves[i][0], sB, fill, mix(.27, .17, fill)], i * 4);
        base.set([...hue[1], mix(.20, .15, fill)], i * 4);
        lite.set([...hue[0], 1], i * 4);
        const wide = mix(L.w + .04, P.reach * shrink, fill) + .02, high = mix(1.27, P.reach * shrink, fill) + .02;
        ext.set([Math.max(wide, L.w * (1 - fill)), Math.max(high, 1.27 * (1 - fill)), mix(.29, .30, fill), mix(.02, .10, fill)], i * 4);
      }
      // Loose pieces
      let count = PIECES;
      if (!n && pop > 0 && s < .995) {
        LOOSE.forEach((l, j) => {
          const i = PIECES + j, P = layout.pieces[l.from], away = clamp(gone[j]), returning = j === 3 ? ramp(s, .93, .955) : 0;
          const r = Math.sqrt(l.gb / Math.PI) * (tall ? .30 : .294), show = pop * (1 - returning);
          const x0 = P.x + l.off[0], z0 = mapZ - P.y - l.off[1];
          const z = z0 - away * (tall ? 13 : 11), x = x0 + away * (Math.sin(j * 2.4) * 1.4);
          const y = mix(bed(z0) + .2 + (.62 + .06 * Math.sin(t * 1.3 + j * 1.9)) * pop, Math.max(tide + .02, bed(z) + .1), ramp(away, 0, .25));
          pos.set([x, y, z, i], i * 4);
          turn(i, -Math.PI / 2 + Math.atan(slopeAt(z)) + .25 * Math.sin(t * .9 + j) * pop + away * .4, j + away * 2.2 + t * .1, 0);
          geo.set([1.35 * r, 1.35 * r, 0, r * .34], i * 4);
          const hue = HUES[l.hue];
          base.set([...hue[1], r * .30], i * 4);
          lite.set([...hue[0], show * (1 - ramp(away, .8, 1))], i * 4);
          ext.set([1.22 * r, 1.22 * r, r * .45, r * .08], i * 4);
        });
        count = COUNT;
      }

      // Camera
      const tan0 = tall ? Math.tan(24 * Math.PI / 180) : Math.tan(17.5 * Math.PI / 180);
      const word = tall ? 3.25 : 6.1, map = tall ? 3.3 : 5.0;
      const dist0 = word / (tall ? .86 : .80) / (tan0 * aspect);
      const share = tall ? .87 : .57;                 // how much of the width the map gets
      const dist1 = Math.max(map / share / (tan0 * aspect), (tall ? 7.8 + clamp((760 - canvas.clientHeight) / 93) : 3.35) / tan0);
      // On a phone the words are below, so everything moves up to leave room for them.
      const height = canvas.clientHeight, upLetters = -.28 + .08 * clamp((height - 667) / 177), upMap = -(1 - 164 / height - 3.75 / (dist1 * tan0));
      const settle = ramp(s, 0, .30), drift = Math.sin(t * .11) * .12;
      const px = state.look[0], py = state.look[1];
      const eye0 = [mix(0, -.6, settle) + px * .55 + drift, mix(tall ? 1.5 : 1.05, tall ? 1.9 : 1.55, settle) - py * .22, dist0 * mix(1, .93, settle)];
      const look0 = [mix(0, .1, settle), tall ? .95 : mix(.10, -.02, settle), 0];
      const angle = tall ? 1.12 : .98;
      const near = mix(1, .94, ramp(s, .5, .62)) * mix(1, 1.03, ramp(s, .82, .98));
      const eye1 = [px * .7 + drift, bed(mapZ) + Math.sin(angle) * dist1 * near - py * .35, mapZ + Math.cos(angle) * dist1 * near];
      const look1 = [0, bed(mapZ), mapZ + (tall ? .2 : .1)];
      let eye = mix3(eye0, eye1, over), look = mix3(look0, look1, over);
      let shift = [mix(0, tall ? 0 : -.36 * aspect, over), mix(tall ? upLetters : -.06 - .22 * clamp((560 - height) / 170), tall ? upMap : -.02, over)];
      if (n) {
        eye = [px * .5 + drift, 1.0 - py * .2, dist0 * 1.12];
        look = [0, .55, 0];
        shift = [0, tall ? .10 : .06];
      }
      const f = norm([look[0] - eye[0], look[1] - eye[1], look[2] - eye[2]]), r = norm(cross(f, [0, 1, 0])), u = cross(r, f);
      Object.assign(view, { eye, f, r, u, tan: tan0, shift, aspect, tide, wet, colours, count, melt, pop, gone, back, out, over, flood });
      // The beach is planted for the first picture of the story, or for the night.
      const dt = clamp(t - clock, 0, .05), first = n ? { dist: dist0 * 1.12, eye: 1, pitch: .45 / (dist0 * 1.12), shift: shift[1] } : { dist: dist0, eye: tall ? 1.5 : 1.05, pitch: (tall ? .55 : .95) / dist0, shift: tall ? upLetters : -.06 - .22 * clamp((560 - height) / 170) };
      clock = t;
      // How far down the sand the picture reaches, for a camera that looks from `from` to `to`.
      const reachOf = (from, to, up) => { const a = norm([0, to[1] - from[1], to[2] - from[2]]), k = (up - 1) * tan0; return from[2] + (a[2] + a[1] * k) * (-.72 - from[1]) / (a[1] - a[2] * k); };
      const bottom = reachOf([0, bed(mapZ) + Math.sin(angle) * dist1 * .94, mapZ + Math.cos(angle) * dist1 * .94], look1, tall ? upMap : -.02), lowest = reachOf([0, tall ? 1.9 : 1.55, dist0 * .93], [0, tall ? .95 : -.02, 0], first.shift);
      // On a tall screen the crabs go where the words leave sand free.
      const sand = (from, to, up, [x0, x1, y0, y1]) => {
        const a = norm([0, to[1] - from[1], to[2] - from[2]]);
        const at = (x, y) => { const k = (1 - 2 * y + up) * tan0; let h = -.9, t = 0, z = 0; for (let i = 0; i < 3; i++) { t = (h - from[1]) / Math.min(a[1] - a[2] * k, -.02); z = from[2] + (a[2] + a[1] * k) * t; h = bed(z); } return [(2 * x - 1) * aspect * tan0 * t, z]; };
        return [at(x0, (y0 + y1) / 2)[0], at(x1, (y0 + y1) / 2)[0], at(0, y0)[1], at(0, y1)[1]];
      };
      const fromLow = [[0, 1.9, dist0 * .93], [0, .95, 0], upLetters], fromMap = [[0, bed(mapZ) + Math.sin(angle) * dist1 * .94, mapZ + Math.cos(angle) * dist1 * .94], look1, upMap], f0 = state.free;
      const free = tall && f0 ? { low: sand(...fromLow, f0.low), map: sand(...fromMap, f0.map), back: sand(...fromMap, f0.back) } : null;
      life.step(dt, { ...first, s, night: n, free, tall, t, aspect, tan: tan0, tide, tide0: -.36, over, out, bottom, lowest, pointer: state.pointer, isCalm: state.isCalm });
    }

    /** From a place in the scene to a place on the canvas, in CSS pixels. */
    function project(p) {
      const v = [p[0] - view.eye[0], p[1] - view.eye[1], p[2] - view.eye[2]], z = dot(v, view.f);
      if (z < .01) return null;
      const x = (dot(v, view.r) / z / view.tan - view.shift[0]) / view.aspect, y = dot(v, view.u) / z / view.tan - view.shift[1];
      return [(x * .5 + .5) * canvas.clientWidth, (.5 - y * .5) * canvas.clientHeight];
    }
    /** From a place on the canvas to a place on the beach or the water. */
    function reach(px, py) {
      const x = (px / canvas.clientWidth * 2 - 1) * view.aspect + view.shift[0], y = 1 - py / canvas.clientHeight * 2 + view.shift[1];
      const d = norm([0, 1, 2].map(i => view.f[i] + view.r[i] * x * view.tan + view.u[i] * y * view.tan));
      if (d[1] > -.001) return null;
      const tw = (view.tide - view.eye[1]) / d[1];
      let ts = (-1.05 - view.eye[1]) / d[1];
      for (let i = 0; i < 4; i++) { const z = view.eye[2] + d[2] * ts; ts -= (view.eye[1] + d[1] * ts - bed(z, view.eye[0] + d[0] * ts)) / Math.min(d[1] - slopeAt(z) * d[2], -.004); }
      const t = Math.min(ts, tw);
      return Number.isFinite(t) && t > 0 && t < 200 ? { x: view.eye[0] + d[0] * t, z: view.eye[2] + d[2] * t, isWater: tw < ts } : null;
    }

    /** Where the labels go: the seven map pieces, then the seven loose ones. */
    function marks() {
      const list = [];
      for (let i = 0; i < COUNT; i++) {
        const isLoose = i >= PIECES, at = project([pos[i * 4], pos[i * 4 + 1] + (isLoose ? .12 : .2), pos[i * 4 + 2]]);
        const show = isLoose ? (i < view.count ? ramp(lite[i * 4 + 3], .55, 1) * view.pop : 0) : ramp(geo[i * 4 + 2], .9, 1) * ramp(view.melt, .75, 1);
        list.push({ at, show: at ? show : 0, size: isLoose ? 1 : geo[i * 4 + 1] / layout.halves[i][1] });
      }
      return list;
    }
    /** The map piece under a place on the canvas, or -1. */
    function pieceAt(px, py) {
      if (view.melt < .98) return -1;
      const x = (px / canvas.clientWidth * 2 - 1) * view.aspect + view.shift[0], y = 1 - py / canvas.clientHeight * 2 + view.shift[1];
      const d = [0, 1, 2].map(i => view.f[i] + view.r[i] * x * view.tan + view.u[i] * y * view.tan);
      for (let i = 0; i < PIECES; i++) {
        const t = (pos[i * 4 + 1] + .15 - view.eye[1]) / d[1], dx = view.eye[0] + d[0] * t - pos[i * 4], dy = pos[i * 4 + 2] - (view.eye[2] + d[2] * t);
        const r = layout.map[i].r, a = (Math.atan2(-dy, dx) / (2 * Math.PI) + 1) % 1;
        if (Math.hypot(dx, dy) < r[Math.floor(a * r.length) % r.length] * layout.k * geo[i * 4 + 1] / layout.halves[i][1]) return i;
      }
      return -1;
    }
    /** The letter under a place on the canvas, or -1. */
    function letterAt(px, py) {
      if (view.melt > .02) return -1;
      for (let i = 0; i < PIECES; i++) {
        const p = [pos[i * 4], pos[i * 4 + 1], pos[i * 4 + 2]], c = project(p), e = project([p[0] + layout.letters[i].w, p[1] + 1, p[2]]);
        if (c && e && Math.abs(px - c[0]) < e[0] - c[0] && Math.abs(py - c[1]) < c[1] - e[1]) return i;
      }
      return -1;
    }

    // ---------------------------------------------------------------- drawing

    const spots = new Float32Array(SPOTS * 4);
    /** The things on the beach get their own pictures first: from the sun, from us, and upside down. The scene then puts them where they belong. */
    function drawBeach(c) {
      const { eye, r, u, f, tan, shift, aspect, tide, over } = view, tall = layout.tall;
      const air = { ...c, glow: state.night ? .03 : 0 }, cam = { cam: lens(eye, r, u, f, tan, aspect, shift), eye, tide };
      beach.shadows(life.things, c.sun, mix3([tall ? 0 : 1, 0, 3], tall ? [0, 0, 5] : [-2.5, 0, 1.5], over), tall ? 18 : mix(20, 25, over), 70, state.time);
      const glass = at => {
        bind(4, gl.TEXTURE_2D_ARRAY, outlines);
        gl.uniform1i(at.uShape, 4);
        gl.uniform3fv(at.uSunAt, c.sun);
        for (const [name, list] of [['uPos', pos], ['uGeo', geo], ['uBase', base], ['uLite', lite], ['uExt', ext]]) gl.uniform4fv(at[name], list.subarray(0, PIECES * 4));
        gl.uniformMatrix3fv(at.uRot, false, rot.subarray(0, PIECES * 9));
      };
      drawLayer(size.things, () => beach.draw(life.things, cam, air, state.time, false, glass));
      drawLayer(size.twins, () => beach.draw(life.things, cam, air, state.time, true, glass));
      spots.fill(0);
      life.spots.slice(0, SPOTS).forEach((s, i) => spots.set(s, i * 4));
    }

    function render() {
      resize();
      if (layout.tall !== isTall()) bake();
      view = view || {};
      choreograph();
      const c = view.colours, p = programs.scene, at = p.at;
      drawBeach(c);
      state.rings.forEach((r, i) => rings.set([r.x, r.z, state.time - r.t, r.s], i * 4));
      gl.useProgram(p);
      bind(0, gl.TEXTURE_2D, noise);
      bind(1, gl.TEXTURE_2D_ARRAY, outlines);
      gl.uniform1i(at.uNoise, 0);
      gl.uniform1i(at.uShape, 1);
      [['uThings', size.things.colour], ['uThingsFar', size.things.far], ['uTwins', size.twins.colour], ['uTwinsFar', size.twins.far]].forEach(([name, t], i) => { bind(2 + i, gl.TEXTURE_2D, t); gl.uniform1i(at[name], 2 + i); });
      beach.tellShadows(at, 6);
      gl.uniform4fv(at.uSpot, spots);
      gl.uniform1f(at.uBusy, 1);
      gl.uniform2f(at.uRes, size.w, size.h);
      gl.uniform2fv(at.uShift, view.shift);
      gl.uniform1f(at.uTime, state.time);
      gl.uniform1f(at.uTan, view.tan);
      gl.uniform1f(at.uPix, 2 * view.tan / size.h);
      gl.uniform1f(at.uTide, view.tide);
      gl.uniform1f(at.uWet, view.wet);
      gl.uniform1f(at.uSoak, c.soak);
      gl.uniform1f(at.uCalm, state.night ? .7 : 1);
      gl.uniform1f(at.uNight, state.night);
      gl.uniform1f(at.uGlow, state.night ? .55 : 0);
      gl.uniform3fv(at.uEye, view.eye);
      gl.uniformMatrix3fv(at.uAim, false, [...view.r, ...view.u, ...view.f]);
      gl.uniform3fv(at.uSun, c.sun); gl.uniform3fv(at.uSunCol, c.sunCol);
      gl.uniform3fv(at.uLow, c.low); gl.uniform3fv(at.uMid, c.mid); gl.uniform3fv(at.uTop, c.top); gl.uniform3fv(at.uCloud, c.cloud);
      gl.uniform3fv(at.uAmb, c.amb); gl.uniform3fv(at.uDeep, c.deep); gl.uniform3fv(at.uTurq, c.turq); gl.uniform3fv(at.uClear, c.clear); gl.uniform3fv(at.uSand, c.sand);
      gl.uniform4fv(at.uMoon, state.moon);
      gl.uniform1i(at.uCount, view.count);
      gl.uniform4fv(at.uPos, pos); gl.uniformMatrix3fv(at.uRot, false, rot); gl.uniform4fv(at.uGeo, geo);
      gl.uniform1fv(at.uDim, dim); gl.uniform4fv(at.uBase, base); gl.uniform4fv(at.uLite, lite); gl.uniform4fv(at.uExt, ext); gl.uniform4fv(at.uRing, rings);
      drawTo(size.full, size.w, size.h);
      draw();
      beach.freeShadows(6);

      // Glow: a small, blurred copy of the brightest light.
      const s = programs.shrink, b = programs.blur, f = programs.finish;
      gl.useProgram(s);
      bind(0, gl.TEXTURE_2D, size.full);
      gl.uniform1i(s.at.uFrom, 0);
      gl.uniform2f(s.at.uStep, 1 / size.sw, 1 / size.sh);
      gl.uniform1f(s.at.uCut, state.night ? .35 : .95);
      drawTo(size.small[0], size.sw, size.sh);
      draw();
      gl.useProgram(b);
      gl.uniform1i(b.at.uFrom, 0);
      for (const r of [1, 2.2]) for (const dir of [0, 1]) {
        bind(0, gl.TEXTURE_2D, size.small[dir]);
        gl.uniform2f(b.at.uStep, dir ? 0 : r / size.sw, dir ? r / size.sh : 0);
        drawTo(size.small[1 - dir], size.sw, size.sh);
        draw();
      }
      gl.useProgram(f);
      bind(0, gl.TEXTURE_2D, size.full);
      bind(1, gl.TEXTURE_2D, size.small[0]);
      gl.uniform1i(f.at.uFrom, 0);
      gl.uniform1i(f.at.uBloom, 1);
      gl.uniform2f(f.at.uRes, size.w, size.h);
      gl.uniform1f(f.at.uTime, state.time);
      gl.uniform1f(f.at.uGain, c.gain);
      gl.uniform1f(f.at.uFade, state.fade);
      drawTo(null, size.w, size.h);
      draw();
    }

    let isReady = false;
    function prepare() {
      Object.values(programs).forEach(finish);
      beach.finish();
      makeNoise();
      bake();
      isReady = true;
    }

    return {
      gl, state, on, life, project, reach, marks, pieceAt, letterAt, layout: () => layout, view: () => view,
      get isReady() { return isReady; },
      /** Waits for the graphics driver without freezing the page. */
      ready() {
        return new Promise((resolve, reject) => {
          const look = () => {
            // While the graphics driver is busy, there's time to make the palms and the crabs.
            if (beach.work()) return setTimeout(look);
            if (parallel && ![...Object.values(programs), ...Object.values(beach.programs)].every(p => gl.getProgramParameter(p, parallel.COMPLETION_STATUS_KHR))) return setTimeout(look, 30);
            try { prepare(); resolve(); } catch (error) { reject(error); }
          };
          look();
        });
      },
      render,
      /** Draws two pictures and tells how many milliseconds the second one took. The first one is always slow. */
      cost() {
        const pixel = new Uint8Array(4), draw = () => { const start = performance.now(); render(); gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, pixel); return performance.now() - start; };
        const first = draw();
        return first > 1500 ? first : draw();
      },
      setScale(v) { scale = v; },
      ripple(x, y, strength) {
        const at = view && reach(x, y);
        if (at?.isWater) this.ring(at.x, at.z, strength);
        return !!at?.isWater;
      },
      ring: addRing,
      /** The crab, shell, coconut or palm under a place on the canvas, or null. */
      thingAt: (x, y) => view && life.at(x, y, project),
      /** Pokes one of them: crabs snap, shells hop, and the palm lets a coconut fall. */
      poke(thing) {
        if (thing.kind === 'crab') thing.crab.poke();
        if (thing.kind === 'shell') { thing.shell.up = 2.6; thing.shell.spin = 1.6; }
        if (thing.kind === 'nut') thing.nut.v[1] = 2.4;
        if (thing.kind === 'palm') life.drop();
        on.poke?.(thing);
      },
      letterX: i => pos[i * 4],
    };
  }

  window.Sea = Sea;
})();
