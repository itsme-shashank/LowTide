/*
 * LowTide's beach: coconut palms, crabs, shells, starfish, coconuts and gulls.
 *
 * Every shape is made here from formulas, so there are no model files to download.
 *
 *   const beach = Beach(gl)        draws with this WebGL context, or is null if it can't
 *   await beach.ready()
 *   const crab = Crab({ x: 2, z: 5 })
 *   crab.step(dt, world)           walks, waves, looks around and runs away
 *   beach.draw([crab.thing], …)
 */
'use strict';

(() => {
  const BONES = 27, TRUNK = 255;
  const TAU = 2 * Math.PI, { sin, cos, abs, min, max, hypot, PI } = Math;
  const clamp = (v, a = 0, b = 1) => min(b, max(a, v));
  const mix = (a, b, t) => a + (b - a) * t;
  const ramp = (v, a, b) => { const t = clamp((v - a) / (b - a)); return t * t * (3 - 2 * t); };
  const bell = (v, w) => Math.exp(-(v * v) / (w * w));
  const rgb = hex => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255);
  const blend = (a, b, t) => [mix(a[0], b[0], t), mix(a[1], b[1], t), mix(a[2], b[2], t)];
  const add = (a, b, k = 1) => [a[0] + b[0] * k, a[1] + b[1] * k, a[2] + b[2] * k];
  const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
  const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
  const unit = v => { const l = hypot(v[0], v[1], v[2]) || 1; return [v[0] / l, v[1] / l, v[2] / l]; };
  /** Numbers that look random but are the same on every visit. */
  const dice = seed => () => { seed = seed + 0x6D2B79F5 | 0; let t = Math.imul(seed ^ seed >>> 15, 1 | seed); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };

  // ---------------------------------------------------------------- making shapes

  /** Collects triangles. Every point has a place, a direction, a colour and a few numbers for the shader. */
  function Shape() {
    const pos = [], nor = [], col = [], ext = [], index = [];
    const put = (p, n, c, o) => {
      pos.push(p[0], p[1], p[2]);
      nor.push(n[0], n[1], n[2], o.shade ?? 1);          // how much open sky it sees
      col.push(c[0], c[1], c[2], o.gloss ?? .3);
      ext.push(o.bone ?? 0, o.along ?? 0, o.phase ?? 0, o.leaf ?? 0);
      return pos.length / 3 - 1;
    };
    /** A bent sheet: at(u, v) gives the place, and paint(u, v, place, direction) the colour. */
    function sheet(nu, nv, at, paint, o = {}) {
      const w = nu + 1, pts = [], first = pos.length / 3;
      for (let j = 0; j <= nv; j++) for (let i = 0; i < w; i++) pts.push(at(i / nu, j / nv));
      const p = (i, j) => pts[j * w + i];
      for (let j = 0; j <= nv; j++) for (let i = 0; i < w; i++) {
        const l = i ? i - 1 : o.round ? nu - 1 : 0, r = i < nu ? i + 1 : o.round ? 1 : nu, d = max(j - 1, 0), t = min(j + 1, nv);
        let across = sub(p(r, j), p(l, j));
        if (hypot(...across) < 1e-5) across = sub(p(r, j ? j - 1 : 1), p(l, j ? j - 1 : 1));   // at a pole
        let n = unit(cross(across, sub(p(i, t), p(i, d))));
        if (o.inside) n = n.map(v => -v);
        const v = paint(i / nu, j / nv, p(i, j), n), extra = v.length > 3 ? { ...o, ...v[3] } : o;
        put(p(i, j), n, v, extra);
      }
      for (let j = 0; j < nv; j++) for (let i = 0; i < nu; i++) { const a = first + j * w + i, b = a + 1, c = a + w, d = c + 1; if (o.inside) index.push(a, c, b, b, c, d); else index.push(a, b, c, b, d, c); }
    }
    /** A tube along a path. radius(v, angle) may be one number, or two for a flat tube. */
    function tube(path, radius, nu, nv, paint, o = {}) {
      const at = Array.from({ length: nv + 1 }, (_, j) => path(j / nv)), frames = [];
      let side = o.side || [0, 1, 0];
      for (let j = 0; j <= nv; j++) {
        const t = unit(sub(at[min(j + 1, nv)], at[max(j - 1, 0)]));
        side = unit(add(side, t, -dot(side, t)));
        frames.push([side, cross(t, side)]);
      }
      sheet(nu, nv, (u, v) => {
        const j = Math.round(v * nv), a = u * TAU, r = radius(v, a), [ra, rb] = r.length ? r : [r, r], [n, b] = frames[j];
        return add(add(at[j], n, cos(a) * ra), b, sin(a) * rb);
      }, paint, { ...o, round: true });
    }
    const ball = (c, r, paint, nu = 18, nv = 12, o = {}) => {
      const [rx, ry, rz] = r.length ? r : [r, r, r];
      sheet(nu, nv, (u, v) => { const s = sin(PI * v); return [c[0] + rx * s * cos(u * TAU), c[1] + ry * cos(PI * v), c[2] + rz * s * sin(u * TAU)]; }, paint, { ...o, round: true });
    };
    return { pos, nor, col, ext, index, put, sheet, tube, ball };
  }

  // ---- palm

  /** A coconut palm. Bone 0 is the crown, bones 1 to 6 are its coconuts, and the trunk follows a curve. */
  function palm(fronds, leaflets, seed) {
    const s = Shape(), roll = dice(seed);
    // Trunk: the scars of old leaves are rings, and it's wider at the bottom.
    const bark = rgb('#8a735c'), pale = rgb('#c3ab8b'), dark = rgb('#54402f'), RINGS = 34, few = fronds < 12;
    s.sheet(few ? 7 : 14, few ? 12 : RINGS * 4, (u, v) => {
      const a = u * TAU, ring = v * RINGS % 1, step = few ? 0 : .012 * (1 - ring) + .006 * bell(ring - .12, .12);
      const r = .115 + .13 * Math.exp(-v * 9) + .02 * bell(v - 1, .06) + step + .006 * sin(a * 3 + v * 9);
      return [cos(a) * r, v, sin(a) * r];
    }, (u, v) => {
      const ring = v * RINGS % 1, c = blend(blend(bark, pale, clamp(.18 + .55 * ring + .25 * sin(u * 31 + v * 57))), dark, few ? .1 : .75 * bell(ring - .03, .10));
      return [...blend(c, rgb('#7d8a4a'), .5 * ramp(v, .93, 1)), { shade: mix(1, .5, ramp(v, .93, 1)) }];
    }, { bone: TRUNK, gloss: .12, round: true, inside: true });

    // The heart of the crown, with brown fibre.
    s.ball([0, .02, 0], [.17, .26, .17], (u, v) => blend(rgb('#8c7a45'), rgb('#6f8a3c'), v < .5 ? 1 : 0), few ? 6 : 12, few ? 4 : 8, { shade: .55, gloss: .1 });

    const young = rgb('#8fbf3f'), green = rgb('#3f8a2c'), deep = rgb('#23611f'), old = rgb('#b9a24a'), dead = rgb('#a27a45'), rib = rgb('#a8b85a');
    for (let i = 0; i < fronds; i++) {
      const tier = (i + .5) / fronds, az = i * 2.39996 + roll() * .3, isDead = !few && i >= fronds - 1;
      const pitch0 = mix(1.32, -.02, tier ** .85) - (isDead ? .75 : 0), droop = mix(1.0, 1.75, tier) + roll() * .3, long = (2.15 + .55 * sin(PI * min(1, tier + .25))) * (.93 + .14 * roll());
      const twist = (roll() - .5) * .7, phase = roll(), swing = (roll() - .5) * .5;
      const tone = isDead ? dead : blend(blend(young, green, ramp(tier, 0, .3)), blend(deep, old, ramp(tier, .82, 1) * .5), ramp(tier, .3, .95));
      // The rib of the leaf: goes out and up, then bends under its own weight.
      const N = few ? 6 : 16, line = [[0, .06, 0]], ways = [];
      for (let k = 0; k < N; k++) {
        const v = (k + .5) / N, pitch = pitch0 - droop * v ** 1.35, a = az + swing * v * v;
        const d = [cos(pitch) * cos(a), sin(pitch), cos(pitch) * sin(a)];
        ways.push(d); line.push(add(line[k], d, long / N));
      }
      const on = v => { const x = clamp(v) * N, k = min(N - 1, Math.floor(x)); return add(line[k], sub(line[k + 1], line[k]), x - k); };
      const way = v => { const x = clamp(v * N - .5, 0, N - 1), k = min(N - 2, Math.floor(x)); return unit(add(ways[k], sub(ways[k + 1], ways[k]), x - k)); };
      const shadeAt = v => mix(.42, 1, ramp(v, .02, .4)) * mix(1, .74, tier);
      s.tube(on, v => (isDead ? .8 : 1) * [.036 * (1 - v) + .005, .024 * (1 - v) + .004][0], few ? 3 : 5, few ? 5 : 12, (u, v) => [...blend(isDead ? dead : rib, tone, v * .7), { along: v * long / 2.7, shade: shadeAt(v) }], { phase, gloss: .35, side: [0, 1, 0] });
      // Leaflets on both sides. Each one is folded along its middle and hangs down at the end.
      for (let k = 0; k < leaflets; k++) for (const side of [-1, 1]) {
        const v = .10 + .90 * (k + .5 + side * .12) / leaflets, d = way(v), base = on(v);
        const level = unit(cross(d, [0, 1, 0])), over = cross(level, d);
        const turn = twist * v, right = add(level.map(x => x * cos(turn)), over, sin(turn)), top = add(over.map(x => x * cos(turn)), level, -sin(turn));
        const sweep = mix(.30, 1.12, v) + (roll() - .5) * .16, rise = mix(.42, -.20, tier) - (isDead ? .8 : 0) + (roll() - .5) * .14;
        const out = unit(add(add(right.map(x => x * side * cos(sweep)), d, sin(sweep)), top, rise));
        const size = .92 * Math.pow(max(0, sin(PI * (.16 + .80 * v))), .8) * (.9 + .2 * roll()) * (isDead ? .7 : 1), hang = mix(.16, .52, tier) + .2 * v + roll() * .1;
        const across = unit(add(d, out, -dot(d, out))), face = unit(cross(across, out)).map(x => x * (dot(cross(across, out), top) < 0 ? -1 : 1));
        const wide = (few ? .16 : .062) * (.75 + .5 * sin(PI * clamp(.2 + v * .7))) * (isDead ? .6 : 1), light = roll() * .30;
        // The end is never thinner than a pixel, because then it would sparkle.
        const rows = few ? [[0, .5], [.45, 1], [1, .4]] : [[0, .45], [.28, 1], [.68, .74], [1, .24]], ids = [];
        const place = q => add(add(base, out, size * q), [0, -1, 0], size * hang * q * q);
        const along = clamp((v * long + size * .3) / 2.7);
        for (const [q, w] of rows) {
          const c = place(q), tint = blend(blend(tone, young, light * .8), old, .35 * ramp(q, .8, 1)), o = { along, phase, leaf: max(.1, q), gloss: .42, shade: shadeAt(v) * mix(.72, 1, q) };
          if (few) ids.push([-1, 1].map(e => s.put(add(c, across, e * wide * w / 2), face, tint, o)));
          else ids.push([-1, 0, 1].map(e => s.put(add(add(c, across, e * wide * w / 2), face, e ? 0 : -.3 * wide * w), unit(add(face, across, e * .45)), e ? tint : blend(tint, young, .3), o)));
        }
        for (let r = 0; r + 1 < ids.length; r++) { const a = ids[r], b = ids[r + 1]; for (let e = 0; e + 1 < a.length; e++) s.index.push(a[e], a[e + 1], b[e], a[e + 1], b[e + 1], b[e]); }
      }
    }
    if (!few) for (let k = 0; k < 6; k++) nut(s, k + 1, k % 3 === 1 ? .42 : .12 + .1 * roll());
    return s;
  }

  /** One coconut, with a radius of 1. Its three eyes are at the top. */
  function nut(s, bone, green = 0) {
    const husk = rgb('#7a4c28'), light = rgb('#b27c46'), dark = rgb('#3a2212'), leaf = rgb('#93a03c'), eyes = [0, 1, 2].map(i => { const a = i * TAU / 3 + .5; return unit([cos(a) * .34, 1, sin(a) * .34]); });
    s.sheet(28, 20, (u, v) => {
      const a = u * TAU, t = sin(PI * v), y = cos(PI * v), r = 1 + .035 * cos(a * 3) * t + .008 * sin(a * 37 + y * 5) * t;
      const n = unit([t * cos(a), y, t * sin(a)]), pit = eyes.reduce((m, e) => max(m, bell(1 - dot(n, e), .012)), 0);
      return [n[0] * r * (1 - pit * .09), y * 1.12 * (1 - pit * .09), n[2] * r * (1 - pit * .09)];
    }, (u, v, p) => {
      const a = u * TAU, n = unit([p[0], p[1] / 1.12, p[2]]), pit = eyes.reduce((m, e) => max(m, bell(1 - dot(n, e), .014)), 0);
      const hair = .5 + .5 * sin(a * 41 + 5 * sin(v * 9) + 3 * sin(a * 7)), c = blend(blend(husk, light, clamp(.10 + .55 * hair * hair + .25 * v)), leaf, green);
      return blend(c, dark, max(pit, .35 * ramp(v, .75, 1)));
    }, { bone, gloss: .2, round: true });
  }

  /** Half a coconut, open side up: husk outside, white flesh inside. */
  function halfNut() {
    const s = Shape(), white = rgb('#fffaf0'), husk = rgb('#6d4324'), light = rgb('#b07b48'), rim = [[1, 0], [.965, .03], [.90, .035], [.87, .02], [.845, .012], [.80, -.02]];
    s.sheet(40, 12, (u, v) => { const a = u * TAU, r = sin(PI / 2 * v) * (1 + .02 * cos(a * 3)), y = -cos(PI / 2 * v) * .92; return [cos(a) * r, y, sin(a) * r]; },
      (u, v) => { const a = u * TAU, hair = .5 + .5 * sin(a * 43 + 4 * sin(v * 8)); return [...blend(husk, light, hair * hair * .6), { shade: mix(.5, 1, v) }]; }, { gloss: .16, round: true, inside: true });
    s.sheet(40, rim.length - 1, (u, v) => { const a = u * TAU, [r, y] = rim[Math.round(v * (rim.length - 1))], k = 1 + .02 * cos(a * 3) + .006 * sin(a * 29); return [cos(a) * r * k, y + .008 * sin(a * 17), sin(a) * r * k]; },
      (u, v) => blend(light, white, ramp(v, .42, .6)), { gloss: .4, round: true, inside: true });
    s.sheet(40, 12, (u, v) => { const a = u * TAU, r = .80 * cos(PI / 2 * v) * (1 + (.02 * cos(a * 3) + .006 * sin(a * 29)) * (1 - v)), y = -.02 + .008 * sin(a * 17) * (1 - v) ** 4 - sin(PI / 2 * v) * .66; return [cos(a) * r, y, sin(a) * r]; },
      (u, v) => [...blend(white, rgb('#e6eaea'), v * .6), { shade: mix(1, .62, v) }], { gloss: .8, round: true, inside: true });
    return s;
  }

  // ---- crab

  /** Lengths of the crab's parts. Its shell is 1 wide, and it looks towards +z. */
  const CRAB = { hipX: .385, hipY: -.045, hips: [.17, .045, -.08, -.195], upper: .30, lower: .47, arm: .25, palm: .235, eye: [.150, .085, .275] };
  // Bones: 0 body, 1 and 2 eyes, then for each side (left first) arm, palm and finger, then for each of the eight legs an upper and a lower part.
  const ARM = side => 3 + side * 3, LEG = (side, i) => 9 + (side * 4 + i) * 2;

  function crab() {
    const s = Shape(), red = rgb('#f2542d'), deep = rgb('#b92a14'), warm = rgb('#ff8a4c'), cream = rgb('#ffe2bd'), tip = rgb('#5a1a10'), black = rgb('#0d0b10');
    // The outline of the shell seen from above: wide, a little narrower at the back, with small teeth at the front corners.
    const edge = a => {
      const c = cos(a), d = sin(a), e = 2 / 2.35, x = Math.sign(c) * abs(c) ** e, z = Math.sign(d) * abs(d) ** e;
      const teeth = 1 + .022 * ramp(z, .05, .35) * ramp(z, .92, .6) * (.5 + .5 * cos(a * 26));
      return [.50 * x * (1 - .20 * ramp(-z, .05, 1) - .10 * ramp(z, .45, 1)) * teeth, .335 * z * (z > 0 ? 1 - .05 * (1 - x * x) : 1) * teeth];
    };
    s.sheet(56, 30, (u, v) => {
      const [ex, ez] = edge(u * TAU), isTop = v < .56, t = isTop ? v / .56 : (1 - v) / .44, r = sin(PI / 2 * t) ** (isTop ? .86 : .7);
      const x = ex * r, z = ez * r, h = cos(PI / 2 * t);
      let y = isTop ? .185 * h ** .82 : -.125 * h ** .7;
      if (isTop) y += h ** .5 * (.036 * bell(abs(x) - .235, .13) * bell(z + .02, .17) + .036 * bell(x, .13) * bell(z - .10, .12) + .018 * bell(x, .10) * bell(z + .17, .09) - .020 * bell(abs(x) - .125 - .35 * abs(z - .03), .022) * bell(z - .02, .16));
      return [x, y, z];
    }, (u, v, p) => {
      if (v > .60) return [...blend(cream, warm, .25), { shade: .55, gloss: .45 }];
      const c = blend(blend(red, deep, clamp(.55 * ramp(p[1], .16, .02) + .2)), warm, clamp(.75 * bell(abs(p[0]) - .235, .10) * bell(p[2] + .01, .12) + .7 * bell(p[0], .09) * bell(p[2] - .10, .09)));
      return [...blend(c, cream, .55 * ramp(v, .50, .57)), { phase: .62 * ramp(p[1], .03, .13) }];
    }, { gloss: .8, round: true });
    // Eyes on stalks. Each has its own bone, so that it can look around and hide.
    for (const side of [0, 1]) {
      const bone = 1 + side;
      s.tube(v => [0, v * .125, v * .02], v => .030 - .006 * sin(PI * v), 10, 5, (u, v) => blend(warm, cream, v * .8), { bone, gloss: .6 });
      s.ball([0, .170, .024], [.062, .070, .062], (u, v, p) => p[1] < .135 ? blend(cream, black, ramp(p[1], .118, .135)) : black, 18, 14, { bone, gloss: 1 });
    }

    // Claws. The right one is bigger, like on many crabs.
    for (const side of [0, 1]) {
      const m = side ? 1 : -1, big = side ? 1.14 : .94, bone = ARM(side), len = CRAB.arm, hand = CRAB.palm;
      s.tube(v => [v * len, .022 * sin(PI * v), 0], v => [.046 + .020 * sin(PI * v * .8), .040 + .016 * sin(PI * v * .8)], 12, 8, (u, v) => blend(blend(deep, red, v), cream, .5 * ramp(v, .86, 1)), { bone, gloss: .7 });
      s.ball([len, .004, 0], .066, () => blend(red, warm, .4), 12, 8, { bone, gloss: .7 });
      // The hand grows into the lower finger.
      const path = v => [big * mix(.02, .46, v), big * (.012 * sin(PI * v) + (v > .5 ? .085 * (v - .5) ** 1.4 * 2 : 0) - .040 * bell(v - .62, .2)), big * m * -.05 * v * v];
      s.tube(path, v => {
        const bulge = .052 + .098 * bell(v - .33, .24), finger = .054 * (1 - ramp(v, .52, 1.02)) + .006, k = ramp(v, .46, .66);
        return [big * mix(bulge * 1.12, finger, k), big * mix(bulge * .80, finger * .92, k)];
      }, 18, 22, (u, v) => { const a = u * TAU; return blend(blend(blend(red, warm, .35 + .3 * cos(a)), cream, .62 * ramp(v, .55, .86)), deep, .35 * ramp(-cos(a), .3, 1) * (1 - v)); }, { bone: bone + 1, gloss: .85 });
      s.tube(v => [big * (v * .25), big * (.055 * sin(PI * min(1, v * 1.08)) - .025 * v), big * m * -.028 * v * v], v => big * (.050 * (1 - ramp(v, .25, 1.02)) + .007), 12, 12, (u, v) => blend(blend(red, warm, .5), cream, .75 * ramp(v, .3, .8)), { bone: bone + 2, gloss: .85 });
    }

    // Eight legs. The lower part ends in a dark point.
    for (const side of [0, 1]) for (let i = 0; i < 4; i++) {
      const bone = LEG(side, i), k = i === 3 ? .92 : 1, a = CRAB.upper, b = CRAB.lower;
      s.tube(v => [v * a, .018 * sin(PI * v), 0], v => { const r = k * (.028 + .026 * sin(PI * min(1, v * .85 + .12))); return [r * 1.22, r * .82]; }, 10, 8, (u, v) => blend(blend(deep, red, v * 1.2), cream, .45 * ramp(v, .84, 1)), { bone, gloss: .7 });
      s.ball([a, 0, 0], .037 * k, () => blend(red, cream, .3), 8, 6, { bone, gloss: .6 });
      s.tube(v => [v * b, .050 * sin(PI * v) * (1 - v * .4), 0], v => { const r = k * (.034 * (1 - v) ** .75 + .012 * bell(v - .42, .14) + .003); return [r * 1.15, r * .85]; }, 10, 14, (u, v) => blend(blend(blend(red, warm, v), cream, .55 * bell(v - .5, .10)), tip, ramp(v, .70, .92)), { bone: bone + 1, gloss: .65 });
    }
    return s;
  }

  // ---- things the sea leaves behind

  /** A scallop. The hinge is at the back, and it's 2 long. */
  function scallop() {
    const s = Shape(), pink = rgb('#ff9f8f'), pale = rgb('#fff1e2'), rose = rgb('#e8607a'), RIBS = 13, WIDE = 1.12;
    const at = (u, v) => {
      const a = (u - .5) * 2 * WIDE, rib = cos((u - .5) * TAU * RIBS), reach = 1.72 * (1 - .13 * (a / WIDE) ** 4) * (1 + .018 * rib), r = v * reach;
      const dome = .46 * Math.sqrt(max(0, 1 - v ** 2.4)) * (.25 + .75 * ramp(v, 0, .45)) * (1 - .35 * (a / WIDE) ** 2);
      return [sin(a) * r * .74, dome + .045 * rib * v ** .8 * (1 - .35 * v), cos(a) * r - .95];
    };
    const paint = (u, v) => {
      const rib = .5 + .5 * cos((u - .5) * TAU * RIBS), bands = .5 + .5 * sin(v * 24 + 2 * sin(v * 9)), c = blend(blend(pale, pink, ramp(v, .05, .75)), rose, .55 * bands * ramp(v, .2, .9));
      return [...blend(blend(c, rose, .30 * (1 - rib)), pale, .55 * ramp(v, .93, 1)), { shade: mix(.72, 1, rib) }];
    };
    s.sheet(RIBS * 8, 18, at, paint, { gloss: .55, inside: true });
    // The two ears at the hinge.
    for (const m of [-1, 1]) s.sheet(4, 6, (u, v) => [m * (.02 + .33 * v) * (1 - .10 * u), .11 * (1 - v * .8) * (1 - (u - .3) ** 2) + .01 * cos(u * 9), -.97 + u * (.24 + .02 * v) + .05 * v * v], (u, v) => [...blend(pink, rose, .30 + .30 * sin(v * 26)), { shade: .8 }], { gloss: .5, inside: m > 0 });
    return s;
  }

  /** Shells that grow along a spiral. The axis is x, with the point at +x, and the opening looks towards +z. */
  function spiral(o) {
    const s = Shape(), { turns, grow, reach, tall, wide, high, lip = 0, knobs = 0, tail = 0, paint, across = 26 } = o, end = turns * TAU, k = Math.log(grow) / TAU;
    s.sheet(across, Math.round(turns * 30), (u, v) => {
      const t = v * end, size = Math.exp(k * (t - end)), a = u * TAU, open = ramp(t, end - 1.5, end);
      let r = reach + wide * cos(a), h = high * sin(a);
      if (knobs) { const n = t / TAU * knobs, on = bell((n % 1) - .5, .20) * bell(a - .95, .42); r += on * .22 * reach; h += on * .20 * high; }
      if (lip) { const out = max(0, cos(a - .15)); r += lip * open * out ** 1.4; h += lip * .55 * open * sin(a) * (.35 + out); }
      if (tail) { const low = bell(a - 4.55, .62); h -= tail * low; r -= reach * .52 * low; }
      const turn = PI - .35 + end - t;      // the opening is at the bottom and looks at you
      return [size * -(h + tall) + tall * .55, size * r * cos(turn), size * r * sin(turn)];
    }, (u, v) => paint(u, v, v * end, end), { round: true, gloss: o.gloss ?? .6, inside: true });
    return s;
  }
  const conch = () => {
    const cream = rgb('#fff0d8'), tan = rgb('#e39a58'), brown = rgb('#a35a2c'), pink = rgb('#ff8a86');
    return spiral({ turns: 7, grow: 1.56, reach: .29, tall: .86, wide: .29, high: .66, lip: .34, knobs: 7, tail: .50, gloss: .6, across: 34, paint: (u, v, t, end) => {
      const a = u * TAU, band = .5 + .5 * sin(a * 5 + .6 * sin(t * 3)), flame = .5 + .5 * sin(t * 4.4 + 1.8 * sin(a * 3)), open = ramp(t, end - .42, end);
      return blend(blend(blend(cream, tan, .72 * ramp(flame, .42, .85) + .12 * band), brown, .42 * ramp(flame * (.6 + .4 * band), .62, .92)), pink, .95 * open);
    } });
  };
  const turret = () => {
    const cream = rgb('#fff4e3'), lilac = rgb('#c9a0dc'), plum = rgb('#8a5aa8');
    return spiral({ turns: 9.5, grow: 1.28, reach: .165, tall: 1.55, wide: .175, high: .215, gloss: .7, across: 18, paint: (u, v, t) => { const a = u * TAU; return blend(blend(cream, lilac, .8 * bell(a - 1.5, .7)), plum, .55 * bell(a - 5.0, .35) + .22 * ramp(sin(t * 7), .4, 1)); } });
  };
  const moonSnail = () => {
    const cream = rgb('#fff6e6'), honey = rgb('#eab06a'), blue = rgb('#7fa6c4');
    return spiral({ turns: 5, grow: 2.0, reach: .43, tall: .30, wide: .44, high: .50, gloss: .95, across: 28, paint: (u, v, t) => { const a = u * TAU; return blend(blend(cream, honey, .75 * ramp(sin(t * 1.0 + a), -.2, 1)), blue, .55 * bell(a - 1.2, .45)); } });
  };

  /** A starfish with a radius of 1. Its arms bend a little, and it has rows of small knobs. */
  function star(seed) {
    const s = Shape(), roll = dice(seed), orange = rgb('#ff8a3d'), deep = rgb('#d9481f'), pale = rgb('#ffe3b0'), ARMS = 5;
    const arm = Array.from({ length: ARMS }, () => ({ bend: (roll() - .5) * .95, long: .92 + .14 * roll(), lift: roll() * .05 }));
    const width = x => .255 * (1 - clamp(x)) ** .78 + .035 * (1 - clamp(x)) + .012;
    // How far the edge is from the middle, in each direction.
    const reach = off => { let lo = .1, hi = 1; for (let i = 0; i < 18; i++) { const r = (lo + hi) / 2; if (r * sin(off) < width(r * cos(off)) && r * cos(off) < .985) lo = r; else hi = r; } return lo; };
    const bent = (i, x, y, across) => { const { bend, long, lift } = arm[i], a = i * TAU / ARMS + .3 + bend * x * x * .55, b = i * TAU / ARMS + .3 + bend * x * x * 1.4; return [cos(a) * x * long - sin(b) * across, y + lift * x * x, sin(a) * x * long + cos(b) * across]; };
    const top = (x, q) => (.20 * (1 - x * .72)) * Math.sqrt(max(0, 1 - q * q)) + .018 * bell(q, .2) * (1 - x);
    const PER = 22;
    s.sheet(ARMS * PER, 11, (u, v) => {
      const f = u * ARMS * PER, i = Math.floor(f / PER + .5) % ARMS, off = (f / PER + .5) % 1 - .5, a = off * TAU / ARMS, r = v * reach(abs(a)), x = r * cos(a), across = r * sin(a);
      return bent(i, x, top(x, across / max(width(x), 1e-3)), across);
    }, (u, v, p) => { const off = abs((u * ARMS + .5) % 1 - .5) * 2; return blend(blend(orange, deep, .55 * v * off + .15), pale, .35 * ramp(v, .86, 1)); }, { gloss: .35, round: true });
    const knob = (i, x, q, r) => { const c = bent(i, x, top(x, q) - r * .15, q * width(x)); s.ball(c, [r, r * .95, r], () => pale, 6, 4, { gloss: .5 }); };
    for (let i = 0; i < ARMS; i++) for (let k = 0; k < 11; k++) { const x = .06 + k * .082; knob(i, x, 0, .026 * (1 - x * .55)); if (k > 1 && k < 10) for (const m of [-1, 1]) { knob(i, x - .03, m * .52, .018 * (1 - x * .5)); if (k < 8) knob(i, x, m * .84, .013); } }
    return s;
  }

  // ---- gull

  /** A gull that looks towards +z. Bones: 0 body, 1 and 2 the left wing, 3 and 4 the right wing. */
  function gull() {
    const s = Shape(), white = rgb('#ffffff'), grey = rgb('#9fb0be'), ink = rgb('#1c232b'), beak = rgb('#ffb02e');
    s.tube(v => [0, .02 * sin(PI * v) + .035 * ramp(v, .8, 1), mix(-.52, .50, v)], v => { const r = .115 * sin(PI * clamp(v * .93 + .05)) ** .75; return [r * (v > .8 ? .92 : 1), r * (v < .22 ? 1.5 - v * 2 : 1)]; }, 12, 16, (u, v) => v < .06 ? grey : white, { gloss: .2 });
    s.tube(v => [0, .035 - .03 * v * v, mix(.46, .64, v)], v => .026 * (1 - v) + .004, 6, 4, (u, v) => blend(beak, rgb('#e2572b'), ramp(v, .5, .8)), { gloss: .5 });
    for (const m of [-1, 1]) s.ball([m * .062, .068, .40], .017, () => ink, 6, 5, { gloss: 1 });
    for (const side of [0, 1]) {
      const m = side ? 1 : -1, wing = (bone, x0, x1, z0, z1, c0, c1, t0, t1, to) => s.sheet(8, 6, (u, v) => {
        const x = mix(x0, x1, u), chord = mix(c0, c1, u ** to), z = mix(z0, z1, u) - v * chord, thick = mix(t0, t1, u) * sin(PI * min(1, v * 1.4 + .12)) * (1 - v);
        return [m * x, thick, z];
      }, (u, v, p) => bone % 2 ? blend(grey, white, ramp(v, .72, .95)) : blend(blend(grey, white, ramp(v, .72, .95)), ink, ramp(u, .55, .72)), { bone, gloss: .2, leaf: .35 });
      wing(1 + side * 2, .04, .56, .20, .27, .40, .33, .035, .025, 1);
      wing(2 + side * 2, 0, .78, .27, -.12, .33, .03, .025, .004, .8);
    }
    return s;
  }

  // ---- a small island, far away

  function island() {
    const s = Shape(), sand = rgb('#f3dcb0'), green = rgb('#5b8a3c'), rock = rgb('#8a7a6a');
    s.sheet(40, 10, (u, v) => { const a = u * TAU, r = v * (1 + .10 * sin(a * 2 + 1) + .05 * sin(a * 5)); return [cos(a) * r, .125 * (1 - v ** 1.7) - .03 * v + .012 * sin(a * 3) * (1 - v), sin(a) * r * .55]; }, (u, v) => blend(blend(green, sand, ramp(v, .42, .60)), rock, .25 * ramp(v, .9, 1)), { gloss: .1, round: true });
    const roll = dice(5);
    for (let i = 0; i < 26; i++) { const a = roll() * TAU, r = Math.sqrt(roll()) * .42, w = .05 + .07 * roll(); s.ball([cos(a) * r, .10 + w * .3, sin(a) * r * .5], [w, w * .75, w], (u, v) => blend(rgb('#8fb14c'), rgb('#33602a'), v), 7, 5, { gloss: .1 }); }
    return s;
  }

  const SHAPES = {
    palm: () => palm(19, 34, 7), farPalm: () => palm(9, 9, 3), nut: () => { const s = Shape(); nut(s, 0); return s; }, half: halfNut, crab, scallop, conch, turret, snail: moonSnail, star: () => star(11), gull, island,
    floor: () => { const s = Shape(); s.sheet(1, 1, (u, v) => [(u - .5) * 80, 0, (v - .5) * 40], () => [1, 1, 1], { inside: true }); return s; },
  };
  /** Shells are smooth and coloured inside, like mother of pearl. */
  const INSIDE = { conch: [...rgb('#ff9d92'), .92], turret: [...rgb('#efe0f4'), .8], snail: [...rgb('#d9a06a'), .8], scallop: [...rgb('#fff3ea'), .9] };
  /** All shapes in one buffer, made once for the whole page. */
  let made = null;
  const waiting = Object.keys(SHAPES), done = {};
  /** Makes one shape. Returns false when all of them are there. */
  function work() {
    if (made) return false;
    const name = waiting.shift();
    if (name) { done[name] = SHAPES[name](); return true; }
    const list = Object.entries(done), points = list.reduce((n, [, s]) => n + s.pos.length / 3, 0), corners = list.reduce((n, [, s]) => n + s.index.length, 0);
    const bytes = new ArrayBuffer(points * 28), f = new Float32Array(bytes), h = new Int16Array(bytes), b = new Uint8Array(bytes), index = new Uint32Array(corners), parts = {};
    let at = 0, from = 0;
    for (const [name, s] of list) {
      const n = s.pos.length / 3;
      for (let i = 0; i < n; i++) for (let k = 0, o = at + i; k < 4; k++) {
        if (k < 3) f[o * 7 + k] = s.pos[i * 3 + k];
        h[o * 14 + 6 + k] = clamp(s.nor[i * 4 + k], -1, 1) * 32767;
        b[o * 28 + 20 + k] = clamp(s.col[i * 4 + k]) * 255;
        b[o * 28 + 24 + k] = k ? clamp(s.ext[i * 4 + k]) * 255 : s.ext[i * 4];
      }
      s.index.forEach((v, i) => { index[from + i] = v + at; });
      parts[name] = { from: from * 4, count: s.index.length, inner: INSIDE[name] };
      at += n; from += s.index.length;
    }
    made = { bytes, index, parts, points };
    return false;
  }

  // ---------------------------------------------------------------- shaders

  /** Soft shadows from the sun's own picture of the beach. sea.js uses this too, for the sand and the glass. */
  const SHADOW = `
uniform highp sampler2DShadow uShade;
uniform highp sampler2D uShadeFar, uShadeNear;   // near: a small picture that says where nothing is in the way
uniform mat4 uShadeCam;   // from a place in the scene to a place in the sun's picture
uniform vec4 uShadeIs;    // width of that picture, its depth, softness, and 1 when there's something in it
float spin(vec2 px) { return fract(52.9829189 * fract(dot(px, vec2(.06711056, .00583715)))) * 6.2831853; }
float shadow(vec3 p, float angle) {
  if (uShadeIs.w < .5) return 1.;
  vec3 q = (uShadeCam * vec4(p, 1.)).xyz;
  if (q.x < .01 || q.y < .01 || q.x > .99 || q.y > .99 || q.z > 1.) return 1.;
  if (textureLod(uShadeNear, q.xy, 0.).r > q.z) return 1.;
  float near = 0., found = 0.;
  for (int i = 0; i < 6; i++) {
    float a = angle + float(i) * 2.39996, r = float(i) * .026 / uShadeIs.x;
    float z = textureLod(uShadeFar, q.xy + vec2(cos(a), sin(a)) * r, 0.).r;
    if (z < q.z - .0008) { near += z; found++; }
  }
  if (found < .5) return 1.;
  // The further away the thing is, the softer its shadow.
  float gap = (q.z - near / found) * uShadeIs.y, wide = clamp(gap * uShadeIs.z, .006, .20) / uShadeIs.x, lit = 0.;
  for (int i = 0; i < 9; i++) {
    float a = angle + float(i) * 2.39996, r = sqrt((float(i) + .5) / 9.) * wide;
    lit += textureLod(uShade, vec3(q.xy + vec2(cos(a), sin(a)) * r, q.z - .0006), 0.);
  }
  return lit / 9.;
}`;

  /** Makes the small picture: the nearest thing in every block of the big one. */
  const NEAREST = `#version 300 es
precision highp float;
precision highp int;
uniform highp sampler2D uFrom;
uniform ivec2 uBlock;   // size of a block, and how much to look around it
out vec4 O;
void main() {
  ivec2 at = ivec2(gl_FragCoord.xy) * uBlock.x - uBlock.y, most = textureSize(uFrom, 0) - 1;
  int n = uBlock.x + 2 * uBlock.y;
  float z = 1.;
  for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) z = min(z, texelFetch(uFrom, clamp(at + ivec2(x, y), ivec2(0), most), 0).r);
  O = vec4(z < 1. ? z - .001 : 2.);
}`;
  const FULL = `#version 300 es
void main() { gl_Position = vec4(vec2((gl_VertexID << 1) & 2, gl_VertexID & 2) * 2. - 1., 0., 1.); }`;

  const VERTEX = light => `#version 300 es
precision highp float;
precision highp int;
precision highp sampler2D;
precision highp sampler2DArray;
layout(location = 0) in vec3 aPos;
layout(location = 1) in vec4 aNrm;
layout(location = 2) in vec4 aCol;
layout(location = 3) in vec4 aExt;
uniform mat4 uCam;
uniform vec4 uBone[${BONES * 3}];
uniform vec3 uTrunk[3];
uniform vec2 uWind;   // strength, time
uniform vec2 uFlip;   // height of the mirror, and 1 when this is the reflection
centroid out vec3 vPos, vNrm, vOwn, vLight, vExt;
centroid out vec4 vCol;
centroid out float vDots;
${light}
void main() {
  int b = int(aExt.x * 255. + .5);
  vec3 p, n = aNrm.xyz;
  if (b == ${TRUNK}) {
    // A trunk follows a curve from the ground to its crown.
    float h = aPos.y, k = 1. - h;
    vec3 up = normalize((uTrunk[1] - uTrunk[0]) * k + (uTrunk[2] - uTrunk[1]) * h), x = normalize(cross(up, vec3(0., 0., 1.))), z = cross(x, up);
    p = uTrunk[0] * k * k + uTrunk[1] * 2. * k * h + uTrunk[2] * h * h + (x * aPos.x + z * aPos.z) * length(uBone[0].xyz);
    n = x * n.x + up * n.y + z * n.z;
  } else {
    vec4 r0 = uBone[b * 3], r1 = uBone[b * 3 + 1], r2 = uBone[b * 3 + 2], q = vec4(aPos, 1.);
    p = vec3(dot(r0, q), dot(r1, q), dot(r2, q));
    n = vec3(dot(r0.xyz, n), dot(r1.xyz, n), dot(r2.xyz, n));
  }
  n = normalize(n);
  if (aExt.y > 0.) {
    float a = aExt.y * aExt.y * uWind.x, t = uWind.y, ph = aExt.z * 6.2832;
    p += a * vec3(.17 * sin(t * .83 + ph) + .06 * sin(t * 2.1 + ph * 2.3), .13 * sin(t * 1.07 + ph * 1.7 + 1.), .11 * sin(t * .71 + ph * 1.3 + 2.));
    p += n * aExt.w * uWind.x * .024 * sin(t * 6.1 + ph * 9. + aExt.y * 17.);
  }
  vPos = p; vNrm = n; vOwn = aPos; vCol = aCol; vExt = vec3(aNrm.w, aExt.w, aExt.y); vDots = aExt.y > 0. ? 0. : aExt.z;
  vLight = ${light ? 'coloured(p)' : 'vec3(1.)'};
  if (uFlip.y > .5) p.y = 2. * uFlip.x - p.y;
  gl_Position = uCam * vec4(p, 1.);
}`;

  const FRAGMENT = isAlone => `#version 300 es
precision highp float;
precision highp int;
centroid in vec3 vPos, vNrm, vOwn, vLight, vExt;
centroid in vec4 vCol;
centroid in float vDots;
uniform vec3 uEye, uSun, uSunCol, uLow, uMid, uTop, uAmb, uSand, uTint;
uniform vec4 uInner;   // colour of the inside of a shell
uniform vec2 uFlip;
uniform float uTide, uTime, uGlow;
uniform highp sampler2D uGrain;
${SHADOW}
layout(location = 0) out vec4 O;
${isAlone ? '' : 'layout(location = 1) out vec4 oFar;'}
vec3 air(float h) { return mix(mix(uLow, uMid, smoothstep(0., .11, h)), uTop, smoothstep(.045, .40, h)); }
${TONE}
void main() {
  if (uFlip.y > .5 && vPos.y < uFlip.x) discard;
  vec3 v = (uFlip.y > .5 ? vec3(uEye.x, 2. * uFlip.x - uEye.y, uEye.z) : uEye) - vPos;
  float far = length(v), gloss = vCol.a, shade = vExt.x, leaf = smoothstep(.02, .12, vExt.y);
  v /= far;
  vec3 n = normalize(vNrm), ink = vCol.rgb;
  float side = dot(n, v);
  bool isInside = gl_FrontFacing == (uFlip.y > .5);
  if (side < 0. && (leaf > 0. || isInside)) n = -n;
  if (isInside && uInner.a > 0.) { ink = mix(ink, uInner.rgb, uInner.a); gloss = .95; }
  // Fine grain, so that nothing looks like plastic.
  vec3 w = abs(n); w /= w.x + w.y + w.z;
  vec3 g = textureLod(uGrain, vOwn.zy * 1.7, 0.).xyz * w.x + textureLod(uGrain, vOwn.xz * 1.7, 0.).xyz * w.y + textureLod(uGrain, vOwn.xy * 1.7, 0.).xyz * w.z - .5;
  if (vDots > 0.) ink = mix(ink, vec3(1., .90, .74), vDots * smoothstep(.60, .66, textureLod(uGrain, vOwn.xz * 2.3 + .2, 0.).z));
  float rough = (1. - gloss) * (1. - leaf);
  n = normalize(n + g * mix(.03, .55, rough));
  ink *= 1. + g.z * mix(.10, .75, rough);
  vec3 base = pow(max(ink, 0.), vec3(2.2)) * uTint;
  float isWet = smoothstep(.02, -.05, vPos.y - uTide), nl = dot(n, uSun), up = n.y * .5 + .5;
  float open = shadow(vPos + n * .02, spin(gl_FragCoord.xy));
  vec3 sun = uSunCol * vLight * open;
  vec3 c = base * (mix(uSand * (uAmb * .42 + uSunCol * .14), uAmb, up) * shade + sun * clamp((nl + .12) / 1.12, 0., 1.) * mix(.55, 1., shade));
  // Light shines through a leaf.
  vec3 through = pow(ink, vec3(1.5)) * vec3(1.10, 1.22, .30);
  c += leaf * through * sun * (.62 * max(-nl, 0.) + .75 * pow(max(dot(-v, uSun), 0.), 5.)) * mix(.4, 1., shade);
  c += base * uGlow;
  // The sun and the sky in a wet or polished surface.
  vec3 h = normalize(v + uSun), r = reflect(-v, n);
  float power = exp2(mix(3.2, 8.6, gloss)), shine = pow(max(dot(n, h), 0.), power) * (power + 8.) * .040 * (.04 + .96 * pow(1. - max(dot(v, h), 0.), 5.));
  c += sun * shine * smoothstep(-.05, .1, nl) * shade * (1. - isWet) * mix(.5, 1.5, gloss);
  float f = (.04 + .96 * pow(1. - clamp(dot(n, v), 0., 1.), 5.)) * gloss * mix(1., .4, leaf);
  vec3 seen = mix(uSand * (uAmb * .5 + uSunCol * .2), air(max(r.y, 0.)), smoothstep(-.12, .12, r.y));
  // A soft bright window of light, like on the glass letters.
  seen += (uSunCol * .5 + uAmb * .4) * smoothstep(.80, .95, dot(r, vec3(-.569, .807, .155))) * gloss;
  if (gloss > .985) c += (uSunCol * .5 + uAmb * .6) * smoothstep(.945, .965, dot(r, vec3(-.44, .72, .54)));
  c = mix(c, seen * shade, clamp(f * (1. - isWet) + .05 * gloss * smoothstep(.80, .95, dot(r, vec3(-.569, .807, .155))), 0., 1.));
  ${isAlone ? 'O = vec4(tone(c), 1.);' : 'O = vec4(sqrt(clamp(c, 0., 2.) * .5), 1.); oFar = vec4(far, 0., 0., 1.);'}
}`;

  /** The same screen colours as in sea.js. */
  const TONE = `vec3 tone(vec3 c) {
  const float knee = .55;
  c = mix(c, knee + (1. - knee) * (1. - exp(-(c - knee) / (1. - knee))), step(knee, c));
  c = pow(max(c, 0.), vec3(1. / 2.2));
  c = mix(c, c * c * (3. - 2. * c), .22);
  return clamp(mix(vec3(dot(c, vec3(.2126, .7152, .0722))), c, 1.12), 0., 1.);
}`;

  /** For a part of the page without a sea: only the shadows on the ground, so that the page shows through. */
  const FLOOR = `#version 300 es
precision highp float;
precision highp int;
centroid in vec3 vPos;
uniform vec4 uSpot[12];
uniform vec4 uInk;
${SHADOW}
out vec4 O;
void main() {
  float dark = 1. - shadow(vPos + vec3(0., .004, 0.), spin(gl_FragCoord.xy)), near = 0.;
  for (int i = 0; i < 12; i++) { vec4 s = uSpot[i]; if (s.w > 0.) { vec2 d = (vPos.xz - s.xy) / s.z; near = max(near, s.w * exp(-dot(d, d))); } }
  float a = uInk.a * (1. - (1. - .62 * dark) * (1. - .55 * near));
  O = vec4(uInk.rgb * a, a);
}`;

  // ---------------------------------------------------------------- drawing

  /** Three rows of numbers that move, turn and size a shape. The directions are where its own x, y and z go. */
  const row = (out, i, x, y, z, at) => { for (let k = 0; k < 3; k++) { const o = i * 12 + k * 4; out[o] = x[k]; out[o + 1] = y[k]; out[o + 2] = z[k]; out[o + 3] = at[k]; } };
  /** Puts a shape somewhere: turned by yaw, then tipped forwards and sideways. */
  function place(out, i, at, size = 1, yaw = 0, tip = 0, roll = 0) {
    const cy = cos(yaw), sy = sin(yaw), ct = cos(tip), st = sin(tip), cr = cos(roll), sr = sin(roll);
    const go = ([x, y, z]) => { [x, y] = [x * cr - y * sr, x * sr + y * cr]; [y, z] = [y * ct - z * st, y * st + z * ct]; [x, z] = [x * cy + z * sy, -x * sy + z * cy]; return [x * size, y * size, z * size]; };
    row(out, i, go([1, 0, 0]), go([0, 1, 0]), go([0, 0, 1]), at);
  }
  /** The matrix of a camera, for the graphics card. x and y are shifted like in sea.js. */
  function lens(eye, r, u, f, tan, aspect, shift, near = .1, far = 400) {
    const a = 1 / (tan * aspect), b = 1 / tan, c = (far + near) / (far - near), d = -2 * far * near / (far - near);
    const rows = [r.map((v, i) => v * a - f[i] * shift[0] / aspect), u.map((v, i) => v * b - f[i] * shift[1]), f.map(v => v * c), f].map((v, i) => [...v, -dot(v, eye) + (i === 2 ? d : 0)]);
    return new Float32Array([0, 1, 2, 3].flatMap(k => rows.map(row => row[k])));
  }

  function Beach(gl, { light = '', isAlone = false, shadeSize = 2048 } = {}) {
    const compile = (vertex, fragment) => {
      const make = (type, text) => { const s = gl.createShader(type); gl.shaderSource(s, text); gl.compileShader(s); return s; };
      const p = gl.createProgram();
      p.parts = [make(gl.VERTEX_SHADER, vertex), make(gl.FRAGMENT_SHADER, fragment)];
      p.parts.forEach(s => gl.attachShader(p, s));
      gl.linkProgram(p);
      return p;
    };
    // The small pictures of the shadows hold numbers that aren't whole. Without this they can't be drawn into.
    if (!gl.getExtension('EXT_color_buffer_float') && !gl.getExtension('EXT_color_buffer_half_float')) throw new Error('This graphics driver can\'t keep shadows.');
    const programs = { paint: compile(VERTEX(light), FRAGMENT(isAlone)), cast: compile(VERTEX(''), '#version 300 es\nprecision highp float;\nvoid main() {}'), nearest: compile(FULL, NEAREST) };
    if (isAlone) programs.floor = compile(VERTEX(''), FLOOR);
    let vao, frame, map, grain, compare, small;
    const cam = { shade: new Float32Array(16), size: 20, depth: 40 };

    function prepare() {
      while (work());
      vao = gl.createVertexArray();
      gl.bindVertexArray(vao);
      gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
      gl.bufferData(gl.ARRAY_BUFFER, made.bytes, gl.STATIC_DRAW);
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gl.createBuffer());
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, made.index, gl.STATIC_DRAW);
      [[3, gl.FLOAT, false, 0], [4, gl.SHORT, true, 12], [4, gl.UNSIGNED_BYTE, true, 20], [4, gl.UNSIGNED_BYTE, true, 24]].forEach(([n, type, isUnit, at], i) => { gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, n, type, isUnit, 28, at); });
      gl.bindVertexArray(null);

      map = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, map);
      gl.texStorage2D(gl.TEXTURE_2D, 1, gl.DEPTH_COMPONENT24, shadeSize, shadeSize);
      for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.NEAREST], [gl.TEXTURE_MAG_FILTER, gl.NEAREST], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
      compare = gl.createSampler();
      for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE], [gl.TEXTURE_COMPARE_MODE, gl.COMPARE_REF_TO_TEXTURE], [gl.TEXTURE_COMPARE_FUNC, gl.LEQUAL]]) gl.samplerParameteri(compare, k, v);
      frame = gl.createFramebuffer();
      gl.bindFramebuffer(gl.FRAMEBUFFER, frame);
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, map, 0);
      gl.drawBuffers([gl.NONE]);
      // From the whole picture to 256 blocks, and from those to 64 that also know about their neighbours.
      small = [[256, shadeSize / 256, 0], [64, 4, 4]].map(([size, block, around]) => {
        const t = gl.createTexture(), f = gl.createFramebuffer();
        gl.bindTexture(gl.TEXTURE_2D, t);
        gl.texStorage2D(gl.TEXTURE_2D, 1, gl.R16F, size, size);
        for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.NEAREST], [gl.TEXTURE_MAG_FILTER, gl.NEAREST], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
        gl.bindFramebuffer(gl.FRAMEBUFFER, f);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t, 0);
        return { t, f, size, block, around };
      });

      // A small picture of noise that repeats: slopes in red and green, height in blue.
      const N = 128, roll = dice(77), high = new Float32Array(N * N), data = new Uint8Array(N * N * 4);
      for (const [cells, size] of [[8, .30], [16, .28], [32, .24], [64, .18]]) {
        const v = Array.from({ length: cells * cells }, () => roll() - .5);
        for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) {
          const fx = x / N * cells, fy = y / N * cells, i = Math.floor(fx), j = Math.floor(fy), a = ramp(fx - i, 0, 1), b = ramp(fy - j, 0, 1), q = (m, n) => v[(n % cells) * cells + m % cells];
          high[y * N + x] += size * 2 * mix(mix(q(i, j), q(i + 1, j), a), mix(q(i, j + 1), q(i + 1, j + 1), a), b);
        }
      }
      for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) {
        const o = y * N + x, h = high[o], dx = high[y * N + (x + 1) % N] - h, dy = high[((y + 1) % N) * N + x] - h;
        data.set([128 + dx * 420, 128 + dy * 420, 128 + h * 150, 255].map(q => clamp(q, 0, 255)), o * 4);
      }
      grain = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, grain);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, N, N, 0, gl.RGBA, gl.UNSIGNED_BYTE, data);
      for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.REPEAT], [gl.TEXTURE_WRAP_T, gl.REPEAT]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
    }
    const read = p => {
      if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(p.parts.map(s => gl.getShaderInfoLog(s)).join('\n') || gl.getProgramInfoLog(p));
      p.at = {};
      for (let i = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS) - 1; i >= 0; i--) { const name = gl.getActiveUniform(p, i).name; p.at[name.replace('[0]', '')] = gl.getUniformLocation(p, name); }
    };
    // Each of these may have to wait for the graphics driver, so a page that is moving should do them one at a time.
    const steps = [...Object.values(programs).map(p => () => read(p)), prepare], finish = () => steps.forEach(step => step());

    const ONE = [1, 1, 1], NONE = new Float32Array(9);
    function each(p, things, time, isMirrored) {
      for (const t of things) {
        if (t.hidden || (isMirrored && t.ground === undefined)) continue;
        const part = made.parts[t.shape];
        gl.uniform4fv(p.at.uBone, t.bones);
        gl.uniform3fv(p.at.uTrunk, t.trunk || NONE);
        gl.uniform2f(p.at.uWind, t.wind || 0, time);
        if (p.at.uTint) { gl.uniform3fv(p.at.uTint, t.tint || ONE); gl.uniform4fv(p.at.uInner, t.inner || part.inner || NONE.subarray(0, 4)); }
        if (p.at.uFlip) gl.uniform2f(p.at.uFlip, t.ground || 0, isMirrored ? 1 : 0);
        gl.drawElements(gl.TRIANGLES, part.count, gl.UNSIGNED_INT, part.from);
      }
    }

    /** The sun takes a picture: everything in it is lit, and everything else is in the shade. */
    function shadows(things, sun, centre, size, depth, time) {
      const r = unit(cross([0, 1, 0], sun)), u = cross(sun, r), m = cam.shade, k = 1 / size, d = -1 / depth;
      [r.map(v => v * k), u.map(v => v * k), sun.map(v => v * d)].forEach((v, i) => { m[i] = v[0]; m[4 + i] = v[1]; m[8 + i] = v[2]; m[12 + i] = .5 - dot(v, centre); });
      m[3] = m[7] = m[11] = 0; m[15] = 1;
      cam.size = size; cam.depth = depth;
      const clip = new Float32Array(m);
      for (let i = 0; i < 4; i++) for (let j = 0; j < 3; j++) clip[i * 4 + j] = m[i * 4 + j] * 2 - (i === 3 ? 1 : 0);
      const p = programs.cast;
      gl.bindVertexArray(vao);
      gl.bindFramebuffer(gl.FRAMEBUFFER, frame);
      gl.viewport(0, 0, shadeSize, shadeSize);
      gl.useProgram(p);
      gl.uniformMatrix4fv(p.at.uCam, false, clip);
      gl.enable(gl.DEPTH_TEST);
      gl.enable(gl.POLYGON_OFFSET_FILL);
      gl.polygonOffset(1.5, 4);
      gl.clear(gl.DEPTH_BUFFER_BIT);
      each(p, things.filter(t => !t.isFar), time);
      gl.disable(gl.POLYGON_OFFSET_FILL);
      gl.disable(gl.DEPTH_TEST);
      const q = programs.nearest;
      gl.useProgram(q);
      gl.activeTexture(gl.TEXTURE0);
      gl.uniform1i(q.at.uFrom, 0);
      small.reduce((from, s) => {
        gl.bindFramebuffer(gl.FRAMEBUFFER, s.f);
        gl.viewport(0, 0, s.size, s.size);
        gl.bindTexture(gl.TEXTURE_2D, from);
        gl.uniform2i(q.at.uBlock, s.block, s.around);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        return s.t;
      }, map);
      gl.bindVertexArray(null);
    }
    /** Tells a shader where the shadows are. Uses three texture units. */
    function tellShadows(at, unitOf, isOn = true) {
      gl.activeTexture(gl.TEXTURE0 + unitOf); gl.bindTexture(gl.TEXTURE_2D, map); gl.bindSampler(unitOf, compare);
      gl.activeTexture(gl.TEXTURE0 + unitOf + 1); gl.bindTexture(gl.TEXTURE_2D, map);
      gl.activeTexture(gl.TEXTURE0 + unitOf + 2); gl.bindTexture(gl.TEXTURE_2D, small[1].t);
      gl.uniform1i(at.uShade, unitOf); gl.uniform1i(at.uShadeFar, unitOf + 1); gl.uniform1i(at.uShadeNear, unitOf + 2);
      gl.uniformMatrix4fv(at.uShadeCam, false, cam.shade);
      gl.uniform4f(at.uShadeIs, cam.size, cam.depth, .020, isOn ? 1 : 0);
    }
    const freeShadows = unitOf => gl.bindSampler(unitOf, null);

    /** Draws things into the framebuffer that is bound. `look` has the camera, `air` the light. */
    function draw(things, look, air, time, isMirrored = false, tell = null) {
      const p = programs.paint, at = p.at;
      gl.bindVertexArray(vao);
      gl.useProgram(p);
      gl.uniformMatrix4fv(at.uCam, false, look.cam);
      gl.uniform3fv(at.uEye, look.eye);
      for (const [name, v] of [['uSun', air.sun], ['uSunCol', air.sunCol], ['uLow', air.low], ['uMid', air.mid], ['uTop', air.top], ['uAmb', air.amb], ['uSand', air.sand]]) gl.uniform3fv(at[name], v);
      gl.uniform1f(at.uTide, look.tide ?? -99); gl.uniform1f(at.uTime, time); gl.uniform1f(at.uGlow, air.glow || 0);
      gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, grain); gl.uniform1i(at.uGrain, 0);
      tellShadows(at, 1);
      tell?.(at);
      gl.enable(gl.DEPTH_TEST);
      each(p, things.filter(t => !t.onlyShade), time, isMirrored);
      gl.disable(gl.DEPTH_TEST);
      freeShadows(1);
      gl.bindVertexArray(null);
    }
    /** Only the shadows on flat ground. */
    function floor(look, spots, ink) {
      const p = programs.floor, at = p.at, part = made.parts.floor, list = new Float32Array(48), bones = new Float32Array(12);
      spots.slice(0, 12).forEach((s, i) => list.set(s, i * 4));
      place(bones, 0, [0, 0, 0]);
      gl.bindVertexArray(vao);
      gl.useProgram(p);
      gl.uniformMatrix4fv(at.uCam, false, look.cam);
      gl.uniform4fv(at.uBone, bones); gl.uniform4fv(at.uSpot, list); gl.uniform4fv(at.uInk, ink);
      tellShadows(at, 1);
      gl.drawElements(gl.TRIANGLES, part.count, gl.UNSIGNED_INT, part.from);
      freeShadows(1);
      gl.bindVertexArray(null);
    }
    return { programs, work, steps, finish, shadows, tellShadows, freeShadows, draw, floor, points: () => made.points };
  }

  /** Turns a part so that its own x goes along `way`, and its y as far as possible along `up`. */
  function aim(out, i, at, way, up, size) {
    const x = unit(way), z = unit(cross(x, up)), y = cross(z, x), k = v => [v[0] * size, v[1] * size, v[2] * size];
    row(out, i, k(x), k(y), k(z), at);
  }

  /**
   * A crab that walks by itself. Its feet stay where they are until they have to take a step.
   * `world` has ground(x, z), and may have a pointer to run away from, walls, water and a place to stay.
   */
  function Crab(o = {}) {
    const REST = [[.86, .46], [1.00, .16], [.97, -.17], [.80, -.47]], roll = dice(o.seed || 1), size = o.size || .8;
    const c = {
      x: o.x || 0, z: o.z || 0, vx: 0, vz: 0, yaw: o.yaw || 0, mood: 'rest', wait: 1 + roll() * 2, to: [o.x || 0, o.z || 0], rush: 0, time: roll() * 9, up: 0, jump: 0,
      lift: [0, 0], want: [0, 0], open: [.12, .12], snap: 0, snack: 0, stuck: 0, turns: false, door: null, hide: 0, look: [0, 0], size, steps: 0, act: null, isPlaced: false,
      thing: { shape: 'crab', bones: new Float32Array(BONES * 12), tint: o.tint, ground: 0 }, onStep: null, onSnap: null,
    };
    const feet = Array.from({ length: 8 }, () => ({ at: [0, 0, 0], from: [0, 0, 0], t: 1 }));
    const restOf = k => { const side = k < 4 ? -1 : 1, [rx, rz] = REST[k % 4], cy = cos(c.yaw), sy = sin(c.yaw), x = side * rx * size, z = rz * size; return [c.x + x * cy + z * sy, c.z - x * sy + z * cy]; };

    /** Moves the legs, the claws and the eyes to where they belong now. */
    function pose(world) {
      const b = c.thing.bones, t = c.time, busy = feet.reduce((n, f) => n + (f.t < 1 ? 1 : 0), 0);
      const g = world.ground(c.x, c.z), e = .3 * size, tipX = (world.ground(c.x + e, c.z) - world.ground(c.x - e, c.z)) / (2 * e), tipZ = (world.ground(c.x, c.z + e) - world.ground(c.x, c.z - e)) / (2 * e);
      const up = unit([-tipX * .8, 1, -tipZ * .8]), high = (.235 + .012 * sin(t * 2.1) + .010 * busy * sin(t * 31) - .10 * c.hide) * size + c.jump;
      const front = unit(sub([sin(c.yaw), 0, cos(c.yaw)], up.map(v => v * dot([sin(c.yaw), 0, cos(c.yaw)], up)))), side = cross(up, front), at = [c.x, g + high, c.z];
      // The body leans a little into its walk.
      const lean = clamp((c.vx * side[0] + c.vz * side[2]) * .035, -.14, .14), X = unit(add(side, up, -lean)), Y = cross(front, X);
      const go = ([x, y, z]) => [X[0] * x + Y[0] * y + front[0] * z, X[1] * x + Y[1] * y + front[1] * z, X[2] * x + Y[2] * y + front[2] * z];
      const on = p => add(at, go(p), size);
      row(b, 0, X.map(v => v * size), Y.map(v => v * size), front.map(v => v * size), at);
      for (const s of [0, 1]) {
        const m = s ? 1 : -1, [ex, ey, ez] = CRAB.eye, h = c.hide, tilt = [m * (.16 + 1.25 * h) + c.look[0] * .32, 1 - .75 * h, .10 + c.look[1] * .28 + .05 * sin(t * 1.3 + s)];
        const Yy = unit(go(tilt)), Zz = unit(sub(front, Yy.map(v => v * dot(front, Yy)))), Xx = cross(Yy, Zz);
        row(b, 1 + s, Xx.map(v => v * size), Yy.map(v => v * size), Zz.map(v => v * size), on([m * ex, ey, ez]));
        // Claws: folded in front, up in the air, or on the way to the mouth.
        const l = c.lift[s], q = c.snack ? max(0, sin(c.snack * 3.1 + s * PI)) * .9 : 0, breathe = .03 * sin(t * 1.9 + s * 2);
        const arm = unit([m * mix(.82, .62, l), mix(-.02, .72, l) + breathe, mix(.56, .28, l)]), shoulder = [m * .335, -.035, .20], wrist = add(shoulder, arm, CRAB.arm);
        const hand = unit([m * mix(mix(-.62, -.10, l), -.95, q), mix(mix(-.10, .95, l), .10, q) - breathe, mix(.80, .30, l) - .2 * q]);
        const back = unit([m * mix(.25, .85, l), mix(.86, .1, l), mix(.50, .62, l)]);
        aim(b, ARM(s), on(shoulder), go(arm), Y, size);
        aim(b, ARM(s) + 1, on(wrist), go(hand), go(back), size);
        const H = unit(hand), Zh = unit(cross(H, back)), Yh = cross(Zh, H), k = s ? 1.14 : .94, open = c.open[s];
        aim(b, ARM(s) + 2, on(add(add(wrist, H, CRAB.palm * k * .93), Yh, .052 * k)), go(add(H.map(v => v * cos(open)), Yh, sin(open))), go(add(Yh.map(v => v * cos(open)), H, -sin(open))), size);
      }
      for (let k = 0; k < 8; k++) {
        const s = k < 4 ? 0 : 1, m = s ? 1 : -1, i = k % 4, hip = on([m * CRAB.hipX * (i === 3 ? .88 : 1), CRAB.hipY, CRAB.hips[i]]), foot = c.jump > .02 ? add(feet[k].at, [0, 1, 0], c.jump * .8) : feet[k].at;
        const A = CRAB.upper * size, B = CRAB.lower * size, way = sub(foot, hip), far = clamp(hypot(...way), .12 * size, (A + B) * .995), d = unit(way), l = (A * A - B * B + far * far) / (2 * far), tall = Math.sqrt(max(0, A * A - l * l));
        const bend = unit(add(add(Y, go([m, 0, 0]), .25), d, -dot(add(Y, go([m, 0, 0]), .25), d))), knee = add(add(hip, d, l), bend, tall);
        aim(b, LEG(s, i), hip, sub(knee, hip), bend, size);
        aim(b, LEG(s, i) + 1, knee, sub(foot, knee), bend, size);
      }
      c.thing.ground = max(g, world.tide ?? -99);
    }

    const goTo = ([x, z], rush = 0) => { c.to = [x, z]; c.rush = rush; c.mood = rush ? 'run' : 'walk'; c.stuck = 0; };

    /**
     * From something round to the crab: the way off it, and the gap. The crab counts as a rounded box, because its legs reach out to the sides.
     * `part` is how much of the crab has to stay off: all of it when it rests, less on a walk, when it may step over a shell.
     */
    const from = ([x, z, r], part, px = c.x, pz = c.z) => {
      const a = r + 1.02 * part * size, b = r + .60 * part * size, ex = (px - x) / a, ez = (pz - z) / b, nx = ex * abs(ex) / a, nz = ez * abs(ez) / b, l = hypot(nx, nz) || 1;
      return [nx / l, nz / l, (Math.cbrt(abs(ex) ** 3 + abs(ez) ** 3) - 1) * b];
    };
    const room = (world, part, x, z) => (world.walls || []).reduce((least, w) => min(least, from(w, part, x, z)[2]), 9);
    /** A free place in a part of the beach, with a way there that isn't blocked: the best of a few tries. */
    function pick(world, [x0, x1, z0, z1], jumps = false) {
      let best = [c.x, c.z], most = -99;
      for (let i = 0; i < 18 && most < 0; i++) {
        const x = mix(x0, x1, roll()), z = mix(z0, z1, roll()), way = min(...[.3, .5, .7, .85].map(k => room(world, .4, mix(c.x, x, k), mix(c.z, z, k)))), free = jumps ? room(world, 1, x, z) : min(room(world, 1, x, z), way + .1);
        if (free > most) { most = free; best = [x, z]; }
      }
      return best;
    }

    /** What it wants to do next. */
    function think(world, dt) {
      const p = world.pointer, w = world.home, isWet = world.alarm || world.tide > world.ground(c.x, c.z) - .02;
      if (isWet && world.exit) { if (!c.isAway) c.door = world.exit; goTo(c.door, 1.15); c.hide = .25; c.isAway = true; return; }
      if (!w) return;
      // The water is gone, or the way is blocked: think again.
      if (c.isAway || (c.mood !== 'rest' && c.stuck > .45)) { c.isAway = false; c.mood = 'rest'; c.wait = min(c.wait, .15 + roll() * .5); }
      if (p && !world.isBrave && hypot(p.x - c.x, p.z - c.z) < 1.35 * size + .35 && c.mood !== 'run') {
        // Sideways and away from the pointer, but not out of its part of the beach.
        let way = c.x >= p.x ? 1 : -1;
        if (way > 0 && w[1] - c.x < 1.2) way = -1; else if (way < 0 && c.x - w[0] < 1.2) way = 1;
        goTo(pick(world, [clamp(c.x + way * 2, w[0], w[1]), clamp(c.x + way * 3.8, w[0], w[1]), clamp(c.z - .5, w[2], w[3]), clamp(c.z + .5, w[2], w[3])]), 1);
        c.hide = 1; c.wait = 1.4;
        return;
      }
      if (c.mood !== 'rest') return;
      c.wait -= dt;
      // Something came close, like the other crab or the coconut. It makes room.
      const isTight = room(world, .7) < 0;
      if (isTight && !c.act) c.wait = min(c.wait, .3);
      if (c.wait > 0) return;
      const what = roll();
      const isOut = c.x < w[0] - .2 || c.x > w[1] + .2 || c.z > w[3] + .3 || c.z < w[2] - .3;
      if (what < .46 || isOut || isTight) goTo(pick(world, isTight && !isOut ? [max(w[0], c.x - 1.6), min(w[1], c.x + 1.6), w[2], w[3]] : w), isOut ? .55 : 0);
      else if (what < .64) c.act = { name: 'wave', t: 0, long: 2.4 };
      else if (what < .84) c.act = { name: 'snack', t: 0, long: 3.6 };
      else c.act = { name: 'snap', t: 0, long: 1.1 };
      c.wait = 1.2 + roll() * 3;
    }

    /** A free place at home, without a way to it. */
    c.find = world => pick(world, world.home, true);
    /** The place it takes, for the other crab. */
    c.wall = () => [c.x, c.z, size * .70];
    c.poke = () => { c.act = { name: 'angry', t: 0, long: 1.5 }; c.up = 2.1; c.hide = 0; c.mood = 'rest'; c.wait = 1.6; };

    c.step = (dt, world) => {
      if (!c.isPlaced) { feet.forEach((f, k) => { const [x, z] = restOf(k); f.at = [x, world.ground(x, z), z]; f.t = 1; }); c.isPlaced = true; }
      c.time += dt;
      think(world, dt);
      const dx = c.to[0] - c.x, dz = c.to[1] - c.z, far = hypot(dx, dz);
      let speed = c.mood === 'run' ? 3.3 * c.rush : c.mood === 'walk' ? .85 : 0;
      if (c.mood !== 'rest' && far < .06) { c.mood = 'rest'; c.wait = max(c.wait, .5 + roll() * 1.5); speed = 0; }
      speed = min(speed, far * (c.mood === 'run' ? 7 : 3) + .05);
      let wx = far > .01 ? dx / far * speed : 0, wz = far > .01 ? dz / far * speed : 0;
      // Around the things on the way: what would go into them becomes a step to the side.
      if (speed) for (const w of world.walls || []) {
        const [nx, nz, gap] = from(w, .4), into = -(wx * nx + wz * nz) * clamp(1 - gap / .28);
        if (into > 0) { const side = wz * nx - wx * nz < 0 ? -1 : 1; wx += (nx - nz * side) * into; wz += (nz + nx * side) * into; }
      }
      const k = 1 - Math.exp(-dt * (c.mood === 'run' ? 11 : 6)), x0 = c.x, z0 = c.z;
      c.vx += (wx - c.vx) * k; c.vz += (wz - c.vz) * k;
      c.x += c.vx * dt; c.z += c.vz * dt;
      // Nothing may stand on top of something else. It slips off.
      for (const w of world.walls || []) { const [nx, nz, gap] = from(w, .36), over = min(-gap, dt * 1.6); if (over > 0) { c.x += nx * over; c.z += nz * over; } }
      c.stuck = speed > .2 && hypot(c.x - x0, c.z - z0) < speed * dt * .3 ? c.stuck + dt : max(0, c.stuck - dt * 2);
      // Crabs walk sideways, so the side goes first and the face stays towards us.
      const v = hypot(c.vx, c.vz);
      if (v > .12) { const s = c.vx < 0 ? -1 : 1, yaw = clamp(Math.atan2(-c.vz * s, abs(c.vx) + .02), -1.1, 1.1); c.yaw += (yaw - c.yaw) * (1 - Math.exp(-dt * 7)); }
      else {
        // At rest only the eyes look around. The body turns when it faces somewhere else.
        const off = c.look[0] * .25 - c.yaw;
        c.turns = abs(off) > (c.turns ? .04 : .24);
        if (c.turns) c.yaw += off * (1 - Math.exp(-dt * 1.7));
      }

      // Steps: half of the feet hold on while the other half moves.
      const time = clamp(.17 - v * .032, .055, .17), isUp = [0, 1].map(g => feet.some((f, i) => f.t < 1 && (i + (i > 3 ? 1 : 0)) % 2 === g));
      feet.forEach((f, i) => {
        const group = (i + (i > 3 ? 1 : 0)) % 2, [rx, rz] = restOf(i), tx = rx + c.vx * time * .9, tz = rz + c.vz * time * .9;
        if (f.t >= 1) {
          const off = hypot(f.at[0] - rx, f.at[2] - rz);
          if (off > 1.6 * size) { f.at = [rx, world.ground(rx, rz), rz]; return; }
          if (off > (.10 + .05 * min(1, v)) * size && !isUp[1 - group]) { f.from = [...f.at]; f.t = 0; isUp[group] = true; }
        }
        if (f.t < 1) {
          f.t = min(1, f.t + dt / time);
          const e = f.t * f.t * (3 - 2 * f.t);
          f.at = [mix(f.from[0], tx, e), 0, mix(f.from[2], tz, e)];
          f.at[1] = world.ground(f.at[0], f.at[2]) + sin(PI * f.t) * .13 * size;
          if (f.t === 1) { c.steps++; c.onStep?.(f.at[0], f.at[2], v); }
        }
      });

      // Claws, eyes and the small jump when somebody pokes it.
      const a = c.act;
      c.want = [0, 0]; let open = [.10, .10]; c.snack = 0;
      if (a) {
        a.t += dt;
        const p = a.t / a.long;
        if (a.name === 'wave') { c.want[1] = .5 + .5 * sin(a.t * 7.5 - 1.2); open[1] = .35; }
        if (a.name === 'snack') c.snack = a.t;
        if (a.name === 'snap' || a.name === 'angry') {
          const n = a.name === 'angry' ? 9 : 5.4, beat = a.t * n / PI % 1;
          c.want = a.name === 'angry' ? [1, 1] : [.45, .55]; open = [.65 * (1 - ramp(beat, .55, .72)) + .02, .65 * (1 - ramp(beat, .5, .66)) + .02];
          const now = Math.floor(a.t * n / PI + .36); if (now !== c.snap && p < .95) { c.snap = now; if (a.t > .15) c.onSnap?.(); }
        }
        if (p >= 1) c.act = null;
      }
      if (c.mood === 'run') { c.want = [.35, .35]; open = [.3, .3]; }
      for (const i of [0, 1]) { c.lift[i] += (c.want[i] - c.lift[i]) * (1 - Math.exp(-dt * 11)); c.open[i] += (open[i] - c.open[i]) * (1 - Math.exp(-dt * 26)); }
      c.up -= 9.5 * dt; c.jump = max(0, c.jump + c.up * dt * size); if (!c.jump) c.up = 0;
      if (c.mood !== 'run') c.hide += ((world.hide || 0) - c.hide) * (1 - Math.exp(-dt * 3));
      const p = world.pointer, lx = p ? clamp((p.x - c.x) * .4, -1, 1) : .5 * sin(c.time * .7), lz = p ? clamp((p.z - c.z) * .4, -1, 1) : .3 * sin(c.time * .43 + 1);
      c.look[0] += (lx - c.look[0]) * (1 - Math.exp(-dt * 5)); c.look[1] += (lz - c.look[1]) * (1 - Math.exp(-dt * 5));
      pose(world);
    };
    /** Puts it somewhere else at once. */
    c.put = ([x, z], world) => { c.x = x; c.z = z; c.vx = c.vz = 0; c.to = [x, z]; c.mood = 'rest'; c.isPlaced = false; c.step(1e-4, world); };
    return c;
  }

  /** A palm between a place on the ground and its crown. `bend` is where the trunk curves to. */
  function Palm({ base, bend, crown, size = 1, turn = 0, wind = 1, seed = 1, far = false }) {
    const thing = { shape: far ? 'farPalm' : 'palm', bones: new Float32Array(BONES * 12), trunk: new Float32Array(9), wind: wind * size, ground: base[1], isFar: far };
    const p = { thing, base, bend, crown, size, aside: 0, nuts: Array.from({ length: 6 }, (_, k) => ({ grown: 1, at: [0, 0, 0], away: 0 })), shake: 0 };
    p.step = (dt, t) => {
      p.shake *= Math.exp(-dt * 2.2);
      const a = wind * size, gust = .6 + .4 * sin(t * .37 + seed), sway = [a * (.05 * sin(t * .71 + seed) * gust + .035 * sin(t * 1.23 + seed * 2)) + p.shake * .16 * sin(t * 19), 0, a * .03 * sin(t * .57 + seed * 3)];
      const move = [p.aside, 0, 0], top = add(add(p.crown, sway), move), lean = unit(sub(top, add(p.bend, move)));
      thing.trunk.set(add(p.base, move)); thing.trunk.set(add(add(p.bend, sway, .3), move), 3); thing.trunk.set(top, 6);
      thing.wind = a * (1 + p.shake * 2.2);
      const b = thing.bones, tip = clamp(lean[2] * .35, -.5, .5), roll = clamp(-lean[0] * .35, -.5, .5) + sway[0] * .4;
      place(b, 0, top, size, turn, tip, roll);
      p.nuts.forEach((n, k) => {
        n.grown = min(1, n.grown + dt * .22);
        const w = k / 6 * TAU + turn + .4, r = (k % 2 ? .24 : .19) * size, big = .175 * size * ramp(n.grown, 0, 1);
        n.at = add(top, [cos(w) * r, (-.20 - .05 * (k % 3)) * size, sin(w) * r]);
        place(b, 1 + k, n.at, max(big, 1e-4), w, .35 * cos(w), .35 * sin(w) + sway[0]);
      });
    };
    return p;
  }

  /** A gull. `at` is its place, `way` where it flies to; it glides, and flaps now and then. */
  function Gull(o = {}) {
    const thing = { shape: 'gull', bones: new Float32Array(BONES * 12), tint: o.tint }, g = { thing, at: [0, 0, 0], beat: o.seed || 0, flap: 0, size: o.size || 1 };
    g.step = (dt, at, way, bank) => {
      const t = g.beat += dt, wants = sin(t * .43) + .6 * sin(t * .91 + 1) > .35 || way[1] > .12 ? 1 : 0;
      g.flap += (wants - g.flap) * (1 - Math.exp(-dt * 2.4));
      g.at = at;
      const b = thing.bones, z = unit(way), x0 = unit(cross([0, 1, 0], z)), up0 = cross(z, x0), x = add(x0.map(v => v * cos(bank)), up0, sin(bank)), y = cross(z, x), s = g.size, k = v => v.map(q => q * s);
      const beat = sin(t * 9.5), lift = .16 + .52 * beat * g.flap, fold = -.30 - .36 * g.flap * (.3 + sin(t * 9.5 - 1.1));
      const body = add(at, y, -.05 * beat * g.flap * s);
      row(b, 0, k(x), k(y), k(z), body);
      for (const side of [0, 1]) {
        const m = side ? 1 : -1, a = lift, c = lift + fold, ix = add(x.map(v => v * cos(a)), y, m * sin(a)), iy = add(y.map(v => v * cos(a)), x, -m * sin(a));
        const ox = add(x.map(v => v * cos(c)), y, m * sin(c)), oy = add(y.map(v => v * cos(c)), x, -m * sin(c));
        row(b, 1 + side * 2, k(ix), k(iy), k(z), add(body, y, .045 * s));
        row(b, 2 + side * 2, k(ox), k(oy), k(z), add(add(body, y, .045 * s), ix, m * .55 * s));
      }
    };
    return g;
  }

  // ---------------------------------------------------------------- who lives here

  /**
   * Everything on the beach of the 3D scene. sea.js says where the water and the camera are, and draws `things`.
   * `ground(x, z)` is the height of the sand. `on` gets told what happens, for the sounds and the rings on the water.
   */
  function Life(ground, on = {}) {
    const still = (shape, tint) => ({ shape, tint, bones: new Float32Array(BONES * 12) });
    const tell = (name, ...rest) => on[name]?.(...rest);

    // Palms: one next to the letters, one that you only see the shadow of, and three on an island far away.
    let palm = null, shadowPalm = null, far = [], sig = '';
    const isle = still('island');
    isle.isFar = true;

    /**
     * Shells, for wide windows and for phones: shape, x, z, size, yaw, tip, roll, how high it lies, and its colour.
     * Some are only there while the letters stand on the sand, and some only in the view from above.
     */
    const WIDE = [
      ['star', 1.05, 4.15, .50, .5, 0, 0, -.02, , 'low'], ['conch', 2.95, 6.20, .38, -.35, .12, 0, .15], ['scallop', .62, 6.45, .27, .7, .22, 0, -.01], ['snail', 1.75, 6.95, .20, -1.7, -1.1, .2, .12, [1, .92, .82]],
      ['turret', -.10, 5.55, .26, -.55, 0, .06, .07, , 'low'], ['turret', -.60, 6.42, .26, -.55, 0, .06, .07, , 'map'], ['star', 4.05, 5.35, .34, 1.4, 0, 0, -.02, [.86, .62, 1.55], 'map'], ['scallop', -2.35, 6.42, .30, -.6, .15, 0, -.01, [1, 1.08, .74], 'map'], ['snail', -4.8, 6.42, .24, -1.4, -1.0, 0, .13, , 'map'],
      ['half', -3.55, 6.22, .37, .4, .30, .22, .20, , 'map'], ['star', -6.2, 6.45, .42, .2, 0, 0, -.02, [1, .72, .60], 'map'], ['turret', -7.4, 6.1, .27, 2.6, 0, .05, .07, [1.1, .92, .72], 'map'],
    ];
    const TALL = [
      ['star', -2.1, 3.6, .40, .5, 0, 0, -.02, , 'low'], ['conch', 2.35, 7.05, .31, -.4, .12, 0, .12], ['scallop', 2.55, 8.3, .22, .7, .22, 0, -.01], ['snail', 1.5, 8.9, .17, -1.7, -1.1, .2, .1],
      ['star', 2.7, 10.3, .30, 1.4, 0, 0, -.02, [.86, .62, 1.55], 'map'], ['half', 1.55, 10.5, .28, .4, .30, .22, .15, , 'map'], ['turret', -2.7, 10.6, .2, -.5, 0, .06, .06, , 'map'], ['scallop', -1.6, 11.0, .22, -.6, .15, 0, -.01, [1, 1.08, .74], 'map'],
    ];
    const shells = Array.from({ length: 12 }, () => ({ thing: still('star'), hop: 0, up: 0, spin: 0, at: [0, 0, 0], size: 0 }));

    const crabs = [Crab({ size: .74, seed: 5 }), Crab({ size: .50, seed: 12, tint: [1.0, 1.28, .72] })];
    crabs.forEach((c, i) => { c.onStep = (x, z, v) => tell('step', x, z, v, i); c.onSnap = () => tell('snap', c.x, c.z, i); c.thing.hidden = true; });

    const gulls = [Gull({ size: .62, seed: 1 }), Gull({ size: .62, seed: 4 }), Gull({ size: .7, seed: 9 })], shadowGull = Gull({ size: .9, seed: 2 });
    const ROUTES = [{ x: 1, y: .60, z: -11, a: 13, b: 5, w: .115, p: 1.2 }, { x: -3, y: .74, z: -20, a: 17, b: 7, w: -.083, p: 3.9 }, { x: 4, y: .47, z: -34, a: 26, b: 9, w: .061, p: 5.2 }];
    shadowGull.thing.onlyShade = true;

    /** Coconuts that fell from the palm, and one that has been floating around for a while. */
    const nuts = Array.from({ length: 4 }, (_, i) => ({ thing: still('nut'), at: [0, 0, 0], v: [0, 0, 0], r: .25, turn: [i, .9, .3], life: i ? 0 : 1e9, wasWet: false, dive: 0 }));
    let next = 1;

    const life = { things: [], spots: [], crabs, gulls, palm: () => palm, wind: 1 };

    /** The palms stand where the picture has room for them, so they move when the window changes. */
    function plant(v) {
      const now = [v.tall, v.night, v.aspect.toFixed(2), v.dist.toFixed(1)].join();
      if (now === sig) return;
      sig = now;
      // How high the top of the picture is, and how wide it is, at the distance of the palm.
      const z = 1.5, away = v.dist - z, half = away * v.tan, wide = half * v.aspect, middle = v.eye - v.pitch * away, top = middle + half * (1 + v.shift), m = v.night ? -1 : 1;
      const size = v.tall ? .80 : clamp(half / 4.3, .62, 1.02) * .78, y = top - (v.tall ? half * (v.night ? .72 : .215) : 1.72 * size);
      palm = v.tall
        ? Palm({ base: [m * (wide + 1.5), ground(m * 5, z) - .1, z], bend: [m * (wide + 1.5), y - 2.6, z], crown: [m * (wide - (v.night ? .15 : .62)), y, z], size, turn: v.night ? 1.6 : .3, wind: 1, seed: 2 })
        : Palm({ base: [m * wide * .985, ground(m * wide, z) - .1, z], bend: [m * wide * 1.03, mix(-.8, y, .60), z - .1], crown: [m * (wide * .862), y, z], size, turn: v.night ? 1.9 : .3, wind: 1, seed: 2 });
      shadowPalm = Palm({ base: [-15, -.8, 1], bend: [-15.4, 2, 1.2], crown: v.tall ? [-7.6, 3.6, 5.4] : [-12.9, 3.6, 1.7], size: v.tall ? .95 : 1.25, turn: 1, wind: 1.3, seed: 6 });
      shadowPalm.thing.onlyShade = true;
      // The island is under the sun, where the water glitters.
      const D = 190, w = D * v.tan * v.aspect, ix = m * -w * (v.tall ? .52 : .885), iz = v.dist - D, k = v.tall ? 9 : 15;
      isle.at = [ix, v.tide0 - .25, iz];
      place(isle.bones, 0, isle.at, k, .2);
      far = [[-.16, .05, .62, -.34], [.10, -.03, .80, .22], [.27, .02, .50, .30]].map(([x, dz, tall, lean], i) => Palm({ far: true, base: [ix + x * k, v.tide0 + .07 * k, iz + dz * k], bend: [ix + (x + lean * .1) * k, v.tide0 + .30 * k, iz + dz * k], crown: [ix + (x + lean * .55) * k, v.tide0 + tall * .72 * k, iz + dz * k], size: k * .105, turn: i * 2, wind: .8, seed: i }));
    }

    /** How far the things next to the words move to the right, on a tall screen with a long headline. */
    const beside = v => max(0, (v.free?.map[0] ?? 0) - 2);

    function layShells(dt, v) {
      const list = v.tall ? TALL : WIDE;
      shells.forEach((s, i) => {
        const d = list[i], t = s.thing;
        t.hidden = !d || !!v.night;
        if (t.hidden) return;
        // In a low window there's less sand, so everything moves up a little.
        const [shape, x0, z0, size, yaw, tip, roll, high, tint, turn] = d, x = x0 + (v.tall && shape === 'conch' ? beside(v) : 0), when = turn || (!v.tall && v.bottom < 5.7 ? 'low' : ''), z = when === 'low' ? (v.tall ? min(z0, (v.free?.low[3] ?? 9) - .5) : z0 * min(1, v.lowest / 8.6)) : z0 + min(v.tall ? 0 : .5, v.bottom - (v.tall ? 10.7 : 6.75)) * ramp(z0, v.tall ? 9 : 4, v.tall ? 10 : 5), g = ground(x, z);
        // The sand hides them until it's their turn.
        let gone = max(1 - ramp(v.s, .12, .22), when === 'low' ? ramp(v.s, .315, .38) : when === 'map' ? (!v.tall && v.bottom < 5.7 && x > -4.9 ? 1 : 1 - ramp(v.s, .39, .49)) : 0);
        // On a phone the wave takes the conch along, because the next words need its place.
        if (v.tall && shape === 'conch') gone = max(gone, ramp(v.s, .71, .76));
        s.up -= 11 * dt; s.hop = max(0, s.hop + s.up * dt); if (!s.hop) s.up = max(0, -s.up * .35) > .5 ? -s.up * .35 : 0;
        s.spin *= Math.exp(-dt * 2.5);
        t.shape = shape; t.tint = tint; t.ground = max(g, v.tide);
        if (gone >= 1) { t.hidden = true; return; }
        s.at = [x, g + high - gone * size * 1.1 + s.hop, z]; s.size = size;
        place(t.bones, 0, s.at, size, yaw + s.spin, tip + s.spin * .15, roll);
        life.spots.push([x, z, size * (shape === 'star' ? .62 : .85), .50 * (1 - gone) * (1 - clamp(s.hop * 2))]);
      });
    }

    function rollNuts(dt, v) {
      nuts.forEach((n, i) => {
        n.thing.hidden = n.life <= 0;
        if (n.life <= 0) return;
        n.life -= dt;
        let [x, y, z] = n.at;
        const r = n.r, x0 = x, z0 = z;
        if (!i) {
          // The water carries this one up the beach and leaves it there.
          const o = v.night ? 0 : v.out;
          x = v.tall ? mix(1.9, 2.72 + beside(v), o) : mix(4.65, mix(3.9, 3.15, v.over), o); z = v.tall ? mix(clamp(v.dist * .265, 2.9, 4.9), 6.1, o) : mix(min(4.7, v.lowest - 1.2), mix(4.7, 5.2, v.over) * min(1, v.lowest / 8.6), o);
          x += .16 * sin(v.t * .31) * clamp((v.tide - ground(x, z)) * 4); z += .10 * sin(v.t * .23 + 1) * clamp((v.tide - ground(x, z)) * 4);
          if (v.night) { x = v.tall ? 1.7 : 5.6; z = 2.2; }
        } else { x += n.v[0] * dt; z += n.v[2] * dt; }
        const g = ground(x, z), deep = v.tide - g, floats = v.tide + r * .16 + .035 * sin(v.t * 1.9 + i), isIn = deep > r * .7;
        n.v[1] -= 9.8 * dt;
        if (isIn && y < floats + r * .5) {
          if (!n.wasWet && n.v[1] < -1.2) { tell('splash', x, z, clamp(-n.v[1] / 7)); n.v[1] *= .35; }
          n.wasWet = true;
          n.v[1] += (floats - y) * 60 * dt + 9.8 * dt; n.v[1] *= Math.exp(-dt * 5);
          n.v[0] = mix(n.v[0], .12, dt); n.v[2] = mix(n.v[2], .10, dt);
        }
        y += n.v[1] * dt;
        if (y < g + r * .98) {
          y = g + r * .98;
          if (n.v[1] < -1.4) { tell('thud', x, z, clamp(-n.v[1] / 7)); n.v[1] *= -.28; n.v[0] += .35; } else n.v[1] = 0;
          n.v[0] *= Math.exp(-dt * 1.6); n.v[2] *= Math.exp(-dt * 1.6);
        }
        if (v.isCalm) y = max(g + r * .98, isIn ? floats : -9);
        const buried = !i && !v.tall && v.bottom < 5.7 ? ramp(v.over, .1, .5) : 0;   // no room for it next to the map
        if (buried >= 1) { n.thing.hidden = true; return; }
        if (i && n.life < 1.2) y -= (1.2 - n.life) * .6;     // the sand or the sea swallows it
        const dx = x - x0, dz = z - z0;
        n.turn[2] -= dx / r * (isIn ? .5 : 1); n.turn[1] += dz / r * (isIn ? .5 : 1);
        n.at = [x, y, z];
        place(n.thing.bones, 0, [x, y - buried * r * 2.2, z], r, n.turn[0], n.turn[1] + (isIn ? .10 * sin(v.t * 1.3 + i) : 0), n.turn[2] + (isIn ? .14 * sin(v.t * 1.1 + i * 2) : 0));
        n.thing.ground = max(g, v.tide);
        if (!isIn) life.spots.push([x, z, r * .95, .62 * clamp(1 - (y - g - r) * 2.5)]);
      });
    }

    function walk(dt, v) {
      const isMap = v.over > .3, end = min(6.73, v.bottom - .52), isNew = isMap !== life.isMap;
      life.isMap = isMap;
      // Two crabs share the beach. On a tall screen they stay where the words leave sand free, if there's enough of it.
      const area = v.tall ? v.free?.[isMap ? v.s > .95 ? 'back' : 'map' : 'low'] || [-3.2, 3.2, 3, 5.3] : null;
      const homeOf = i => {
        // Next to a headline there's only room for the small one.
        if (area && !i && isMap && v.s < .95) return null;
        if (!area) return isMap ? [-5.6, 3.3, max(4.55, end - 1), end] : i ? [-.6, .5, 2.6, 3.4] : [1.7, 2.9, min(4.6, v.lowest - 2.5), min(5.9, v.lowest - 1.3)];
        const k = crabs[i].size, x0 = area[0] + 1.05 * k, x1 = area[1] - 1.05 * k, z1 = min(isMap ? 99 : 5, area[3] - .65 * k), z0 = max(isMap ? area[2] + .75 * k : .9, z1 - 1.8);
        return x1 - x0 > .2 && z1 - z0 > -.15 ? [x0, x1, min(z0, z1), z1] : null;
      };
      // They leave before the water comes. On a tall screen they stay away until the last words, which need all the sand before that.
      const isFlood = v.tall ? v.s > .60 && v.s < .955 : v.s > .655 && v.s < .842 || v.s > .848 && v.s < .955;
      crabs.forEach((c, i) => {
        const t = c.thing;
        t.hidden = v.night || v.s < .10 || (v.isCalm && v.tide > ground(c.x, c.z));
        if (t.hidden) { c.x = v.tall ? 3.4 : 5.1; c.z = 5 + i * .5; c.isPlaced = false; c.mood = 'rest'; c.wait = .1 + i * 1.6; c.stand = ''; if (!v.isCalm) return; }
        const home = homeOf(i), exit = v.tall ? [area[1] + 1.2, isMap ? c.z : 5.2] : isMap ? [c.x + (c.x < -1 ? -1 : 1), v.bottom + 2.4] : [5.6, 5.2];
        // They stay off the shells, the coconut and each other. In a wide window, the words are to the left of the map.
        const walls = [...shells.filter(s => !s.thing.hidden).map(s => [s.at[0], s.at[2], s.size * .95]), [nuts[0].at[0], nuts[0].at[2], .26], crabs[1 - i].wall()];
        if (isMap && !v.tall) walls.push([-6.2, 3.6, 1.9]);
        if (isNew) { c.mood = 'rest'; c.wait = 0; }
        const world = { ground, tide: v.tide, home, exit: v.isCalm ? null : exit, alarm: !home || isMap && (isFlood || !v.tall && v.bottom < 5.7), walls, pointer: v.pointer };
        // It comes back at the height where it will stay, so it doesn't walk across the words. Nobody sees it move out there.
        if (v.tall && c.isAway && !world.alarm && c.x > area[1] + .5) { c.x = area[1] + 1.2; c.z = clamp(c.z, home[2], home[3]); c.isPlaced = false; }
        if (v.isCalm) {
          // Without motion they stand in a free place, and stay there until the picture changes.
          const now = [isMap, isFlood, v.s > .95, v.aspect.toFixed(2), v.bottom.toFixed(1)].join();
          if (c.stand !== now) { c.stand = now; c.spot = world.alarm ? [99, 5] : c.find(world); }
          c.put(c.spot, world);
        } else c.step(dt, world);
        life.spots.unshift([c.x, c.z, c.size * .46, .55 * (1 - clamp(c.jump * 2))]);
      });
    }

    function fly(dt, v) {
      const away = v.dist, half = z => (away - z) * v.tan;
      gulls.forEach((g, i) => {
        const r = ROUTES[i], t = v.t * r.w + r.p, h = half(r.z), k = v.tall ? .42 : 1;
        g.thing.hidden = !!v.night || v.over > .8;
        if (g.thing.hidden) return;
        const y = v.eye - v.pitch * (away - r.z) + h * (r.y * (v.tall ? .62 : 1) + v.shift + (v.tall ? .18 : 0));
        const at = [r.x * k + r.a * k * cos(t), y + .5 * sin(t * 2.3 + i) - (1 - clamp(v.dive ?? 1)) * 2, r.z + r.b * sin(t)], way = [-r.a * k * sin(t) * r.w, .5 * 2.3 * r.w * cos(t * 2.3 + i), r.b * cos(t) * r.w];
        g.step(dt, at, unit(way), -.34 * Math.sign(r.w));
      });
      // In the view from above, only the shadow of a gull crosses the beach.
      const q = (v.t * .075 + .3) % 1, on = shadowGull.thing;
      on.hidden = !!v.night || v.over < .8;
      if (!on.hidden) shadowGull.step(dt, [mix(-24, 9, q), 6.5, mix(3.5, -6.5, q) + 1.2 * sin(q * 7)], unit([33, 0, -10 + 8.4 * cos(q * 7)]), .15 * sin(q * 7));
    }

    life.step = (dt, v) => {
      life.spots = [];
      plant(v);
      palm.aside = v.tall && !v.night ? 3 * v.over : 0;
      palm.thing.tint = v.night ? [.46, .60, .72] : undefined;     // moonlight takes the colour out of the leaves
      palm.step(dt, v.t); shadowPalm.step(dt, v.t); far.forEach(p => p.step(dt, v.t));
      layShells(dt, v); rollNuts(dt, v); walk(dt, v); fly(dt, v);
      shadowPalm.thing.hidden = v.over < .3 || !!v.night;
      isle.hidden = v.over > .8 || v.tall; far.forEach(p => { p.thing.hidden = isle.hidden; });
      palm.thing.hidden = false;
      life.things = [palm.thing, shadowPalm.thing, isle, ...far.map(p => p.thing), ...crabs.map(c => c.thing), ...nuts.map(n => n.thing), ...shells.map(s => s.thing), ...gulls.map(g => g.thing), shadowGull.thing].filter(t => !t.hidden);
    };

    /** Lets a coconut fall. */
    life.drop = () => {
      const ripe = palm.nuts.map((n, k) => [n, k]).filter(([n]) => n.grown > .9);
      palm.shake = 1;
      if (!ripe.length) return false;
      const [from] = ripe[Math.floor(Math.random() * ripe.length)], n = nuts[next];
      next = next % 3 + 1;
      n.at = [...from.at]; n.r = .175 * palm.size * 1.05; n.v = [-(.5 + Math.random() * .7) * Math.sign(from.at[0]), .6, .3 + Math.random() * .8]; n.life = 14; n.wasWet = false; n.turn = [Math.random() * 6, Math.random() * 6, 0];
      from.grown = 0;
      return true;
    };
    /** What is at a place in the picture. `project` tells where something in the scene is on the canvas. */
    life.at = (x, y, project) => {
      const near = (p, r) => { const a = project(p), b = a && project(add(p, [0, r, 0])); return a && b && hypot(a[0] - x, a[1] - y) < max(20, abs(a[1] - b[1]) || hypot(a[0] - b[0], a[1] - b[1])); };
      for (const c of crabs) if (!c.thing.hidden && near([c.x, ground(c.x, c.z) + .15, c.z], c.size * .62)) return { kind: 'crab', crab: c };
      for (const s of shells) if (!s.thing.hidden && near(s.at, s.size * .95)) return { kind: 'shell', shell: s };
      for (const n of nuts) if (!n.thing.hidden && near(n.at, n.r * 1.25)) return { kind: 'nut', nut: n };
      if (palm && !palm.thing.hidden && (near(add(palm.crown, [0, -.1, 0]), palm.size * 1.25) || near(mixed(palm.crown, palm.bend, .5), palm.size * .4))) return { kind: 'palm' };
      return null;
    };
    const mixed = (a, b, t) => blend(a, b, t);
    return life;
  }

  window.Life = Life;
  window.Beach = Beach;
  window.Palm = Palm;
  window.Gull = Gull;
  window.Crab = Crab;
  window.BeachKit = { SHADOW, CRAB, ARM, LEG, BONES, place, row, lens, dice, unit, cross, dot, add, sub, mix, clamp, ramp, light: rgb };
})();
