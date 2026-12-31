/*
 * LowTide's sounds: surf, gulls, small birds, palm leaves, crickets, frogs, a whale, bubbles, glass and more.
 *
 * Every sound is calculated here while you listen. There are no recordings to download, and nobody to ask for permission.
 *
 *   const sound = Sound()                       null if this browser can't do it
 *   await sound.turn(true)                      fades in. Only do this when somebody asked for sound
 *   sound.mood({ shore: 1, birds: 1, deep: 0, night: 0, leaves: 1 })    what there is to hear at this part of the page
 *   sound.play('glass', { note: 2, pan: -.3 })  something that was touched. All of them are in PLAY
 */
'use strict';

(() => {
  const TAU = 2 * Math.PI, { sin, exp, log, pow, floor, ceil, min, max, abs, PI, random } = Math;
  const clamp = (v, a = 0, b = 1) => min(b, max(a, v));
  const mix = (a, b, t) => a + (b - a) * t;
  const ramp = (v, a, b) => { const t = clamp((v - a) / (b - a)); return t * t * (3 - 2 * t); };
  const bell = v => exp(-v * v);
  const between = (a, b) => a + (b - a) * random();
  const pick = list => list[floor(random() * list.length)];
  /** Up at the start and down at the end, without a click. */
  const swell = (p, up, down) => p < up ? .5 - .5 * Math.cos(PI * p / up) : p > 1 - down ? .5 - .5 * Math.cos(PI * (1 - p) / down) : 1;

  function Engine(ctx, look = {}) {
    const rate = ctx.sampleRate;
    const make = (seconds, channels, fill) => { const b = ctx.createBuffer(channels, max(1, ceil(seconds * rate)), rate); for (let c = 0; c < channels; c++) fill(b.getChannelData(c), c); return b; };
    /** For sounds that repeat: the right ear hears the same as the left, but from another place in time. That sounds wide, and it's half the work. */
    const wide = (seconds, fill, detail = rate) => { const b = ctx.createBuffer(2, ceil(seconds * detail), detail), l = b.getChannelData(0), r = b.getChannelData(1), k = floor(l.length * .43); fill(l); r.set(l.subarray(k)); r.set(l.subarray(0, k), l.length - k); return b; };
    /** Adds a tone that dies away. `n` is where it starts, `w` its pitch and `tau` how long it lives, all in samples. */
    const drip = (d, first, w, tau, a) => { const n = d.length, r = exp(-1 / tau), k = 2 * r * Math.cos(w), q = r * r, long = tau * 5.5; let y1 = a * r * sin(w), y2 = 0; for (let j = 1; j < long; j++) { d[(first + j) % n] += y1; const y = k * y1 - q * y2; y2 = y1; y1 = y; } };

    // ---------------------------------------------------------------- raw material

    /** Noise that repeats without a gap: 0 is white (hissing), 1 is pink (rushing) and 2 is brown (rumbling). */
    const noise = (seconds, colour) => wide(seconds, d => {
      const n = d.length, fade = floor(rate * .3), all = new Float32Array(n + fade), b = new Float64Array(7);
      for (let i = 0; i < n + fade; i++) {
        const w = random() * 2 - 1;
        if (!colour) all[i] = w * .4;
        else if (colour === 1) {
          b[0] = .99886 * b[0] + w * .0555179; b[1] = .99332 * b[1] + w * .0750759; b[2] = .969 * b[2] + w * .153852; b[3] = .8665 * b[3] + w * .3104856; b[4] = .55 * b[4] + w * .5329522; b[5] = -.7616 * b[5] - w * .016898;
          all[i] = (b[0] + b[1] + b[2] + b[3] + b[4] + b[5] + b[6] + w * .5362) * .12; b[6] = w * .115926;
        } else { b[0] = (b[0] + .02 * w) / 1.02; all[i] = b[0] * 3.4; }
      }
      for (let i = 0; i < n; i++) d[i] = i < fade ? all[i] * sin(i / fade * PI / 2) + all[n + i] * Math.cos(i / fade * PI / 2) : all[i];
    });

    /** Thousands of tiny bubbles that burst. Small and high ones are foam on the sand, big and low ones are water that tumbles. */
    const fizz = (seconds, many, low, high, short, long, uneven) => wide(seconds, d => {
      for (let at = 0; (at -= log(1 - random()) / many * rate) < d.length;) { const u = random(); drip(d, floor(at), low * pow(high / low, u) * TAU / rate, rate * mix(long, short, u) * between(.6, 1.4), pow(random(), uneven) * mix(1, .5, u)); }
    });

    /** Palm leaves that brush against each other: many soft strokes. Made with half of the detail, because there are so many. */
    const rustle = (seconds, white) => wide(seconds, d => {
      const n = d.length, slow = rate / 2, w = white.getChannelData(0), last = w.length - 1;
      for (let at = 0; (at -= log(1 - random()) / 494 * slow) < n;) {
        const long = floor(slow * .025 * pow(5.1, random())), a = pow(random(), 2.65) * 3, soft = between(.33, .77), step = 1 / long;
        let y = 0, z = 0, o = floor(at) % n, k = floor(random() * (last - long));
        for (let p = 0; p < 1; p += step) { y += (w[k++] - y) * soft; z += (y - z) * .53; d[o] += (y - z) * a * (p < .076 ? p / .076 : (1 - p) * (1 - p) * 1.17); if (++o === n) o = 0; }
      }
    }, rate / 2);

    /** Notes of a bird. Each has a start, a length, and the pitch along the way. */
    const sing = (notes, second = .10) => make(max(...notes.map(n => n.at + n.long)) + .04, 1, d => {
      for (const n of notes) {
        const first = floor(n.at * rate), count = floor(n.long * rate), last = n.pitch.length - 1;
        let phase = random() * TAU, shake = 0;
        for (let i = 0; i < count; i++) {
          const p = i / count, x = p * last, k = min(last - 1, floor(x)), s = x - k;
          shake += (random() - .5 - shake) * .012;
          let f = n.pitch[k] * pow(n.pitch[k + 1] / n.pitch[k], s * s * (3 - 2 * s)) * (1 + shake * .05);
          if (n.trill) f *= 1 + n.trill[1] * sin(TAU * n.trill[0] * i / rate);
          phase += TAU * f / rate;
          d[first + i] += swell(p, n.up ?? .16, n.down ?? .34) * (n.loud ?? 1) * .5 * (sin(phase) + second * sin(2 * phase) + .02 * sin(3 * phase) + (random() - .5) * .03);
        }
      }
    });

    /** What the birds here know. Every bird has its own pitch, so `k` moves the whole song up or down. */
    const SONGS = [
      k => { const n = 3 + floor(random() * 3); return [...Array.from({ length: n }, (_, i) => ({ at: i * .135, long: .075, pitch: [4300 * k, 5700 * k, 4650 * k], loud: .55 + .12 * i })), { at: n * .135 + .02, long: .17, pitch: [5350 * k, 4700 * k, 3500 * k], loud: 1 }]; },
      k => [{ at: 0, long: .27, pitch: [3150 * k, 3350 * k, 3280 * k], loud: .8 }, { at: .36, long: .36, pitch: [2650 * k, 2740 * k, 2520 * k], loud: 1, down: .5 }],
      k => { const n = 11 + floor(random() * 7); return Array.from({ length: n }, (_, i) => ({ at: i * .060, long: .040, pitch: [6300 * k * (1 - i * .008), 4300 * k * (1 - i * .008)], loud: .35 + .65 * sin(PI * (i + 1) / (n + 1)) })); },
      k => { let at = 0; return Array.from({ length: 8 + floor(random() * 5) }, () => { const long = between(.055, .125), f = between(2900, 5100) * k, n = { at, long, pitch: [f, f * between(.72, 1.35), f * between(.8, 1.2)], loud: between(.5, 1) }; at += long + between(.012, .05); return n; }); },
      k => [0, 1, 2].map(i => ({ at: i * .215, long: .15, pitch: [2950 * k, 3500 * k, 4750 * k], loud: .7 + .1 * i })).concat({ at: .66, long: .24, pitch: [4850 * k, 4900 * k, 3150 * k], loud: 1, down: .45 }),
      k => { let at = 0; return Array.from({ length: 2 + floor(random() * 3) }, () => { const n = { at, long: .034, pitch: [7000 * k, 4200 * k], loud: 1 }; at += between(.28, .5); return n; }); },
      k => [{ at: 0, long: .10, pitch: [3600 * k, 4300 * k] }, { at: .15, long: .62, pitch: [3900 * k, 4100 * k, 3700 * k], trill: [27, .085], loud: .85, up: .1, down: .25 }, { at: .84, long: .12, pitch: [4500 * k, 3400 * k] }],
    ];

    /** A gull: quickly up, slowly down, a little hoarse, and its second and third overtones are the loudest. */
    const cry = calls => make(max(...calls.map(c => c.at + c.long)) + .04, 1, d => {
      const table = Float32Array.from({ length: 4097 }, (_, i) => sin(i / 4096 * TAU)), many = 6, gain = new Float32Array(many);
      for (const c of calls) {
        const first = floor(c.at * rate), count = floor(c.long * rate), start = Array.from({ length: many }, () => random()), up = .17, end = c.end ?? .565;
        let phase = 0, shake = 0, a = 0, b = 0;
        for (let i = 0; i < count; i++) {
          const p = i / count;
          shake += (random() * 2 - 1 - shake) * .04;
          const f = c.top * (p < up ? mix(.58, 1, ramp(p, 0, up)) : mix(1, end, pow((p - up) / (1 - up), 2.3))) * (1 + .036 * shake * (.24 + .76 * exp(-5 * p)));
          // The throat makes some overtones louder than others.
          if (i % 64 === 0) for (let k = 0; k < many; k++) { const h = f * (k + 1); gain[k] = .46 * bell((h - 2010) / 340) + .84 * bell((h - 3330) / 905) + .31 * bell((h - 6000) / 1300) + .04; }
          phase += f / rate;
          let v = 0;
          for (let k = 0; k < many; k++) v += gain[k] * table[((phase * (k + 1) + start[k]) % 1 * 4096) | 0];
          const w = random() * 2 - 1; a += (w - a) * .55; b += (w - b) * .10;
          const hoarse = 1 - .28 * (.5 + .5 * sin(TAU * 160 * i / rate)) * (.35 + .65 * exp(-4 * p));
          d[first + i] += swell(p, .072, .275) * hoarse * c.loud * (.42 * v + .11 * (a - b) * (1 + abs(v)));
        }
      }
    });
    const CRIES = [
      () => { const top = between(930, 1000); return [{ at: 0, long: .47, top, loud: .9 }, { at: .58, long: .50, top: top * 1.03, loud: 1 }]; },
      () => { const top = between(950, 1030); let at = 0; return Array.from({ length: 6 + floor(random() * 3) }, (_, i) => { const long = max(.19, i < 2 ? .46 - i * .06 : .33 - i * .014), c = { at, long, top: top * (1 + .03 * sin(2 * i)), loud: .7 + .3 * sin(PI * (i + 1) / 8) }; at += long + .09; return c; }); },
      () => [{ at: 0, long: .66, top: between(900, 960), loud: 1, end: .54 }],
    ];

    /** Something hard that rings when it's hit: pitches, how long each one sounds, and how loud it is. */
    const ring = (seconds, tones, knock = 0, hits = [0]) => make(seconds, 1, d => {
      const click = rate * .0012;
      for (const at of hits) {
        const from = floor(at * rate);
        for (const [f, long, loud] of tones) { const w = TAU * f / rate, tau = long * rate, o = random() * .6; for (let i = 0; i < tau * 9 && from + i < d.length; i++) d[from + i] += loud * exp(-i / tau) * sin(w * i + o * exp(-i / 400)) * min(1, i / 24); }
        for (let i = 0; i < click * 6; i++) d[from + i] += knock * exp(-i / click) * (random() * 2 - 1);
      }
      const n = d.length, end = min(n, 600);
      for (let i = 0; i < end; i++) d[n - 1 - i] *= i / end;
    });

    /** Air bubbles in water: a pitch that rises while it dies away. */
    const bubbles = list => make(max(...list.map(b => b.at + b.long * 6)) + .02, 1, d => {
      for (const b of list) {
        const first = floor(b.at * rate), count = min(d.length - first, floor(b.long * 6 * rate));
        let phase = 0;
        for (let i = 0; i < count; i++) { const t = i / rate; phase += TAU * b.pitch * (1 + (b.rise ?? 1.1) * t / b.long / 4) / rate; d[first + i] += b.loud * exp(-t / b.long) * sin(phase) * min(1, i / 40) * swell(i / count, 0, .2); }
      }
    });

    /** The song of a whale, far away: a long note that slides, with a rough edge. It has no high tones, so a quarter of the usual detail is enough. */
    const moan = m => {
      const slow = 12000, b = ctx.createBuffer(1, ceil(m.long * slow), slow), d = b.getChannelData(0), last = m.pitch.length - 1;
      let phase = 0;
      for (let i = 0; i < d.length; i++) {
        const p = i / d.length, t = i / slow, x = p * last, k = min(last - 1, floor(x)), s = x - k;
        phase += TAU * m.pitch[k] * pow(m.pitch[k + 1] / m.pitch[k], s * s * (3 - 2 * s)) * (1 + m.shake * sin(TAU * 6 * t)) / slow;
        const tone = sin(phase) + m.tones[0] * sin(2 * phase + .6) + m.tones[1] * sin(3 * phase) + m.tones[2] * sin(5 * phase);
        d[i] = swell(p, m.up, m.down) * (.36 * tone * (1 - m.rough * (.5 + .5 * sin(TAU * m.beat * t))) + 1.4 * m.breath * (random() * 2 - 1));
      }
      return b;
    };
    const MOANS = [
      { long: 3.17, pitch: [143, 117, 195, 121, 148], tones: [.72, .24, .09], rough: .30, beat: 22, breath: .012, up: .30, down: .47, shake: .021 },
      { long: 3.40, pitch: [212, 176, 268, 190, 205], tones: [.62, .26, .08], rough: .26, beat: 19, breath: .010, up: .30, down: .45, shake: .018 },
      { long: 3.30, pitch: [250, 330, 452, 420, 318, 262], tones: [.34, .36, .12], rough: .22, beat: 24, breath: .015, up: .26, down: .46, shake: .014 },
    ];

    /** Crickets: short pulses of one high note. */
    const cricket = (seconds, pitch, chirps, pulses, gap) => make(seconds, 1, d => {
      const w = TAU * pitch / rate, long = .0145 * rate;
      for (let c = 0; c < chirps; c++) for (let k = 0; k < pulses; k++) {
        const first = floor((c / chirps * seconds + k * gap + random() * .002) * rate), a = .5 * (.55 + .45 * (k + 1) / pulses);
        for (let j = 0; j < long && first + j < d.length; j++) d[first + j] += a * sin(PI * j / long) ** 2 * sin(w * (1 + .004 * j / long) * j);
      }
    });

    /** Makes a sound the first time it's needed, and keeps a few versions of it. */
    const shelf = {}, get = (name, maker, versions = 1) => { const list = shelf[name] ??= []; if (list.length < versions) { const b = maker(list.length); list.push(b); return b; } return pick(list); };

    // ---------------------------------------------------------------- the room

    const gain = (value, to) => { const g = ctx.createGain(); g.gain.value = value; if (to) g.connect(to); return g; };
    const filter = (type, f, q, to) => { const n = ctx.createBiquadFilter(); n.type = type; n.frequency.value = f; n.Q.value = q; if (to) n.connect(to); return n; };
    const glide = (param, value, time = .1, at = ctx.currentTime) => param.setTargetAtTime(value, at, time);

    const limit = ctx.createDynamicsCompressor();
    limit.threshold.value = -9; limit.knee.value = 6; limit.ratio.value = 14; limit.attack.value = .003; limit.release.value = .2;
    limit.connect(gain(.62, ctx.destination));     // The browser makes everything louder after it has limited the loudest parts. This takes that back.
    const master = gain(0, limit);
    // Everything above the water goes through one filter. The deeper you are, the duller it gets.
    const surface = filter('lowpass', 19000, .3, master), air = gain(1, surface), under = gain(1, master), near = gain(1, master);
    /** An echo made of noise that dies away. */
    const echo = (seconds, dull, to) => {
      const c = ctx.createConvolver();
      c.buffer = make(seconds, 2, d => { let y = 0; for (let i = 0; i < d.length; i++) { const p = i / d.length; y += (random() * 2 - 1 - y) * mix(1, dull, Math.sqrt(p)); d[i] = i < rate * .012 ? 0 : y * pow(1 - p, 2.2) * exp(-p * 4.2); } });
      c.connect(to);
      return gain(1, c);
    };
    let openAir = null, hall = null;

    /** Plays a piece of sound once. */
    function shot(buffer, { at = ctx.currentTime, loud = 1, pan = 0, speed = 1, to = near, dull = 0, wet = 0, room } = {}) {
      const s = ctx.createBufferSource(), p = ctx.createStereoPanner(), g = gain(loud);
      s.buffer = buffer; s.playbackRate.value = speed; p.pan.value = clamp(pan, -1, 1);
      let last = s;
      if (dull) { const f = filter('lowpass', dull, .4); last.connect(f); last = f; }
      last.connect(g); g.connect(p); p.connect(to);
      if (wet && room) { const w = gain(wet); p.connect(w); w.connect(room); }
      s.start(max(at, ctx.currentTime));
      s.onended = () => { p.disconnect(); g.disconnect(); };
      return s;
    }
    const loop = (buffer, to, offset = 0, speed = 1) => { const s = ctx.createBufferSource(); s.buffer = buffer; s.loop = true; s.playbackRate.value = speed; s.connect(to); s.start(ctx.currentTime, offset); return s; };

    // ---------------------------------------------------------------- what never stops

    const now = { shore: 0, birds: 0, deep: 0, night: 0, leaves: 0 };
    let parts = null;
    /** Makes what the beach is built from. `rest` lets the page move on between two pieces of work. */
    async function begin(rest = () => {}) {
      const p = {};
      for (const [name, maker] of Object.entries({
        pink: () => noise(7.1, 1), white: () => noise(5.3, 0), brown: () => noise(4.7, 2),
        water: () => fizz(4.3, 880, 340, 3200, .0015, .0024, 2.9), foam: () => fizz(4.9, 1800, 1500, 11000, .0003, .0021, 2.2), leaves: () => rustle(5.3, p.white),
        openAir: () => echo(.8, .10, air), hall: () => echo(3, .28, master),
      })) { p[name] = maker(); await rest(); }
      openAir = p.openAir; hall = p.hall;
      const { pink, white, brown, water } = p;
      // The open sea, far out: a rush that comes and goes, and never in the same way.
      const far = gain(0, air), breath = gain(1, far), farTone = filter('lowpass', 1130, .1, breath), farLow = filter('highpass', 210, .4, farTone);
      loop(pink, farLow, 1); loop(water, gain(.235, farLow), 2, .8); loop(white, gain(.07, breath), 1);
      for (const [speed, much] of [[.083, .26], [.137, .20], [.31, .10]]) { const o = ctx.createOscillator(); o.frequency.value = speed; o.connect(gain(much, breath.gain)); o.start(); }
      // The water that the page moves: louder and brighter the faster it goes.
      const rush = gain(0, air), rushTone = filter('lowpass', 500, .3, rush), rushLow = filter('highpass', 130, .4, rushTone);
      loop(pink, gain(.7, rushLow), 4); loop(white, gain(.13, rushTone), 3); loop(water, gain(2.2, rushTone), 1);
      // Palm leaves in the wind.
      const palm = gain(0, air), palmPan = ctx.createStereoPanner(), palmTone = filter('bandpass', 1620, .3, palmPan), gust = gain(.6, palm);
      palmPan.pan.value = .45; palmPan.connect(gust);
      for (const [speed, much] of [[.117, .22], [.31, .26], [.83, .12]]) { const o = ctx.createOscillator(); o.frequency.value = speed; o.connect(gain(much, gust.gain)); o.start(); }
      loop(p.leaves, palmTone);
      // Under water: far away, everything hums, and small currents go by.
      const deep = gain(0, under), hum = filter('lowpass', 170, .5, gain(.35, deep)), current = filter('bandpass', 420, 1.1, gain(.55, deep));
      loop(brown, hum, 2); loop(pink, current, 5, .5);
      const drift = ctx.createOscillator(); drift.frequency.value = .071; drift.connect(gain(170, current.frequency)); drift.start();
      parts = { ...p, far, rush, rushTone, palm, palmPan, deep, night: gain(0, air), crickets: false };
      feel(now, .8);
    }
    function crickets() {
      if (parts.crickets) return;
      parts.crickets = true;
      for (const [long, pitch, chirps, pulses, gap, loud, pan] of [[4.1, 4480, 9, 4, .027, .075, -.55], [3.7, 4710, 7, 5, .025, .050, .6], [5.3, 4260, 10, 3, .030, .036, .1], [2.9, 5150, 58, 2, .022, .010, -.1]]) {
        const p = ctx.createStereoPanner();
        p.pan.value = pan; p.connect(parts.night); p.connect(gain(.3, openAir));
        loop(cricket(long, pitch, chirps, pulses, gap), gain(loud, p), random() * 2);
      }
    }

    /** One wave: it rises, breaks, runs up the beach as foam, and hisses away while the water runs back. */
    function wave(strength = 1, pan = 0, at = ctx.currentTime, isPlanned = false) {
      if (!parts) return;
      const k = strength * between(.88, 1.27), long = between(.92, 1.12), to = ctx.createStereoPanner(), low = filter('highpass', 105, .4, to), all = gain(now.shore, low);
      to.pan.setValueAtTime(clamp(pan - .3, -1, 1), at); to.pan.linearRampToValueAtTime(clamp(pan + .3, -1, 1), at + 5 * long);
      to.connect(air);
      /** Each layer has its own way of getting brighter and louder. After the last point it dies away. */
      const layer = (buffer, type, q, tones, levels, tail) => {
        const g = gain(0, all), f = filter(type, tones[0][1], q, g), s = ctx.createBufferSource(), end = at + levels.at(-1)[0] * long;
        s.buffer = buffer; s.loop = true; s.connect(f);
        f.frequency.setValueAtTime(tones[0][1], at);
        for (const [t, v] of tones.slice(1)) f.frequency.exponentialRampToValueAtTime(v, at + t * long);
        g.gain.setValueAtTime(0, at);
        for (const [t, v] of levels) g.gain.linearRampToValueAtTime(v * k, at + t * long);
        g.gain.setTargetAtTime(0, end, tail * long);
        s.start(at, random() * (buffer.duration - .1)); s.stop(end + tail * long * 7);
        return s;
      };
      const again = between(.55, 1.3), less = between(.45, .85);
      layer(parts.pink, 'lowpass', .2, [[0, 260], [1.2, 2600], [2.6, 1300], [6, 420]], [[.6, .020], [1.2, .065], [1.6, .045], [1.2 + again, .050 * less + .013]], 1.7);
      layer(parts.white, 'bandpass', .25, [[0, 640], [1.25, 1270], [3, 1900], [6, 2300]], [[.5, .006], [1.25, .120], [1.5, .072], [1.35 + again, .120 * less], [2.9, .042]], 1.3);
      layer(parts.water, 'lowpass', .2, [[0, 900], [1.5, 2030], [6, 1000]], [[.6, .018], [1.6, .18], [2.8, .16]], 1.15);
      layer(parts.foam, 'highpass', .2, [[0, 2600], [2.4, 2800], [7, 5000]], [[1, 0], [2.3, .062], [3.3, .058]], 1.6).onended = () => to.disconnect();
      next.wave = at + (isPlanned ? between(8.4, 11.5) : 12);
    }

    function bird(at = ctx.currentTime, loud = 1) {
      const i = floor(random() * SONGS.length), who = FLOCK[floor(random() * FLOCK.length)], song = get('song' + i, () => sing(SONGS[i](1)), 3);
      const times = random() < .4 ? 2 : 1;
      for (let n = 0; n < times; n++) shot(song, { at: at + n * (song.duration + between(.35, .8)), loud: who.loud * loud * between(.75, 1), pan: who.pan, speed: who.k * between(.985, 1.015), dull: who.dull, to: air, wet: who.wet, room: openAir });
      return song.duration * times;
    }
    /** The birds of this beach: where they sit, how far away, and how high they sing. */
    const FLOCK = [{ pan: .62, k: 1, loud: .36, dull: 0, wet: .12 }, { pan: .30, k: 1.14, loud: .27, dull: 9000, wet: .2 }, { pan: -.72, k: .92, loud: .21, dull: 6000, wet: .4 }, { pan: -.25, k: 1.05, loud: .16, dull: 5200, wet: .55 }];

    function gull(at = ctx.currentTime, pan = between(-.8, .8), loud = 1) {
      const i = pick([0, 1, 1, 2]);
      shot(get('gull' + i, () => cry(CRIES[i]()), 3), { at, loud: .13 * loud, pan, speed: between(.94, 1.07), dull: 6500, to: air, wet: .3, room: openAir });
    }
    /** A tiny frog that says its own name: ko-kee. */
    function frog(at = ctx.currentTime) {
      const k = pick([.94, 1, 1.07]);
      shot(get('frog', () => sing([{ at: 0, long: .105, pitch: [1180, 1230, 1190], loud: .7 }, { at: .155, long: .21, pitch: [1950, 2250, 2520], loud: 1, up: .12, down: .25 }], .05), 2), { at, loud: .12, pan: k < 1 ? -.7 : k > 1 ? .75 : .2, speed: k, dull: 5000, to: parts.night, wet: .4, room: openAir });
    }
    const whale = (at = ctx.currentTime) => shot(get('whale', i => moan(MOANS[i % 3]), 3), { at, loud: .11, pan: between(-.6, .6), speed: between(.96, 1.04), dull: 2300, to: under, wet: .7, room: hall });
    const rise = (at = ctx.currentTime, many = 9, loud = .05) => { let t = 0; shot(bubbles(Array.from({ length: many }, () => { t += between(.03, .16); return { at: t, long: between(.012, .035), pitch: between(420, 1500), loud: between(.3, 1) }; })), { at, loud, pan: between(-.7, .7), to: under, wet: .4, room: hall }); };

    // ---------------------------------------------------------------- what happens when you touch something

    const NOTES = [523.25, 587.33, 659.26, 783.99, 880, 1046.5, 1174.66];     // seven letters, five notes that always fit
    const PLAY = {
      /** A glass letter or a piece of the map: a soft, clear note. */
      glass: ({ note = 0, loud = 1, ...o }) => { const f = NOTES[note % 7]; shot(get('glass' + note % 7, () => ring(1.9, [[f, .52, .30], [f * 1.003, .60, .22], [f * 2.76, .16, .11], [f * 5.4, .06, .06], [f * 2, .30, .05]], .06)), { loud: .30 * loud, wet: .35, room: openAir, ...o }); },
      plop: ({ size = .5, loud = 1, ...o }) => {
        shot(bubbles([{ at: 0, long: mix(.020, .045, size), pitch: mix(980, 360, size) * between(.92, 1.08), loud: 1, rise: 1.7 }, { at: .05, long: .018, pitch: mix(1500, 700, size), loud: .4 }, { at: .11, long: .012, pitch: mix(1900, 1000, size), loud: .25 }]), { loud: .22 * loud, wet: .2, room: openAir, ...o });
        if (parts) { const s = shot(parts.white, { loud: 0, ...o, dull: 0 }), g = gain(0, near), f = filter('bandpass', 2400, .5, g), t = o.at ?? ctx.currentTime; s.disconnect(); s.connect(f); f.frequency.setTargetAtTime(900, t + .02, .12); g.gain.setTargetAtTime(.10 * loud * (.4 + size), t, .012); g.gain.setTargetAtTime(0, t + .06, .06 + .09 * size); s.stop(t + .9); }
      },
      splash: ({ size = 1, ...o }) => { PLAY.plop({ size, loud: 1.3, ...o }); const at = (o.at ?? ctx.currentTime) + .08; for (let i = 0; i < 5; i++) PLAY.drop({ ...o, at: at + between(.05, .55), loud: between(.3, .8) }); },
      drop: ({ loud = 1, ...o }) => shot(get('drop', () => bubbles([{ at: 0, long: between(.006, .012), pitch: between(1300, 2600), loud: 1, rise: 1.4 }]), 6), { loud: .09 * loud, ...o }),
      /** Two smooth stones. */
      pebble: ({ size = .5, loud = 1, ...o }) => { const i = clamp(floor(size * 4), 0, 3), f = [2350, 1780, 1320, 960][i]; shot(get('pebble' + i, () => { const k = between(.96, 1.05); return ring(.22, [[f * k, .020, .34], [f * k * 1.83, .013, .22], [f * k * 2.71, .009, .13], [f * k * .52, .026, .16]], .22); }, 3), { loud: .36 * loud, speed: between(.95, 1.06), wet: .08, room: openAir, ...o }); },
      step: ({ loud = 1, ...o }) => shot(get('step', () => ring(.03, [[between(2100, 3400), .0022, .4], [between(900, 1300), .003, .16]], .5), 6), { loud: .09 * loud, ...o }),
      snap: ({ loud = 1, ...o }) => shot(get('snap', () => { const k = between(.92, 1.08); return ring(.09, [[2150 * k, .0032, .5], [3550 * k, .0022, .4], [980 * k, .0045, .25]], 1.1, [0, .034]); }, 4), { loud: .30 * loud, wet: .06, room: openAir, ...o }),
      thud: ({ loud = 1, ...o }) => shot(get('thud', () => { const b = ring(.32, [[118, .030, .45], [74, .036, .30], [410, .012, .22], [690, .008, .10]], .05), d = b.getChannelData(0); let y = 0, z = 0; for (let i = 0; i < rate * .22; i++) { const w = random() * 2 - 1; y += (w - y) * .055; z += (w - z) * .30; d[i] += (1.9 * y * exp(-i / rate / .040) + .16 * z * exp(-i / rate / .022)) * min(1, i / 60); } return b; }, 2), { loud: .42 * loud, speed: between(.94, 1.08), wet: .05, room: openAir, ...o }),
      knock: ({ loud = 1, ...o }) => shot(get('knock', () => ring(.12, [[640, .009, .5], [1035, .0065, .40], [1790, .004, .26], [2660, .003, .16], [270, .010, .18]], .7), 2), { loud: .42 * loud, speed: between(.92, 1.1), wet: .06, room: openAir, ...o }),
      /** The sea in a shell that you hold to your ear. */
      shell: ({ loud = 1, ...o }) => {
        if (!parts) return;
        const at = o.at ?? ctx.currentTime, all = gain(0, near), long = 3.4;
        for (const [f, q, v] of [[470, 2.2, .8], [1020, 2.6, .6], [1840, 3, .4]]) { const b = filter('bandpass', f, q, gain(v, all)); b.frequency.setValueAtTime(f * .94, at); b.frequency.linearRampToValueAtTime(f * 1.06, at + long * .45); b.frequency.linearRampToValueAtTime(f * .92, at + long); const s = ctx.createBufferSource(); s.buffer = parts.pink; s.loop = true; s.connect(b); s.start(at, random() * 5); s.stop(at + long + .3); if (f === 430) s.onended = () => all.disconnect(); }
        all.gain.setValueAtTime(0, at); all.gain.linearRampToValueAtTime(.62 * loud, at + long * .42); all.gain.linearRampToValueAtTime(0, at + long);
      },
      /** A small rush of water, for pictures that change and things that fly away. */
      wash: ({ long = .9, loud = 1, pan = 0, at = ctx.currentTime }) => {
        if (!parts) return;
        const p = ctx.createStereoPanner(), g = gain(0, p), f = filter('bandpass', 500, .5, g), s = ctx.createBufferSource();
        const w = ctx.createBufferSource(); w.buffer = parts.water; w.loop = true; w.connect(gain(.8, f)); w.start(at, random() * 4); w.stop(at + long + .05);
        p.pan.value = pan; p.connect(near); s.buffer = parts.pink; s.loop = true; s.connect(gain(.6, f));
        f.frequency.setValueAtTime(420, at); f.frequency.exponentialRampToValueAtTime(2600, at + long * .55); f.frequency.exponentialRampToValueAtTime(700, at + long);
        g.gain.setValueAtTime(0, at); g.gain.linearRampToValueAtTime(.34 * loud, at + long * .42); g.gain.linearRampToValueAtTime(0, at + long);
        s.start(at, random() * 5); s.stop(at + long + .05); s.onended = () => p.disconnect();
      },
      /** A palm that somebody shakes. */
      shake: ({ long = 1.1, loud = 1, pan = 0, at = ctx.currentTime }) => {
        const p = ctx.createStereoPanner(), g = gain(0, p), f = filter('bandpass', 1900, .3, g), s = ctx.createBufferSource();
        p.pan.value = pan; p.connect(near); s.buffer = parts.leaves; s.loop = true; s.connect(f);
        g.gain.setValueAtTime(0, at); g.gain.linearRampToValueAtTime(.30 * loud, at + .16); g.gain.linearRampToValueAtTime(.13 * loud, at + .42); g.gain.linearRampToValueAtTime(.24 * loud, at + .62); g.gain.setTargetAtTime(0, at + .66, long * .32);
        s.start(at, random() * 4); s.stop(at + .7 + long * 2); s.onended = () => p.disconnect();
      },
      tick: ({ loud = 1, ...o }) => shot(get('tick', () => ring(.05, [[1650, .006, .5], [2900, .004, .25]], .25), 2), { loud: .20 * loud, speed: between(.95, 1.05), ...o }),
      button: ({ up = false, loud = 1, ...o }) => shot(get(up ? 'buttonUp' : 'button', () => up ? ring(.10, [[1900, .0028, .4], [3300, .002, .3], [420, .006, .2]], .5) : ring(.16, [[145, .016, .6], [1350, .004, .35], [2600, .003, .25], [520, .008, .25]], .6)), { loud: .36 * loud, ...o }),
      line: ({ loud = 1, ...o }) => shot(get('line', () => make(.10, 1, d => { let y = 0, z = 0; for (let i = 0; i < d.length; i++) { const t = i / rate, w = random() * 2 - 1; y += (w - y) * .8; z += (y - z) * .20; d[i] = ((y - z) * (.25 + .75 * pow(.5 + .5 * sin(TAU * 204 * t), 3)) + .05 * sin(TAU * 408 * t)) * swell(i / d.length, .05, .10); } }), 3), { loud: .13 * loud, speed: between(.96, 1.05), dull: 6500, ...o }),
      bubbles: ({ many = 9, loud = 1, ...o }) => { let t = 0; shot(bubbles(Array.from({ length: many }, () => { t += between(.015, .09); return { at: t, long: between(.006, .018), pitch: between(380, 1500), loud: between(.3, 1), rise: .5 }; })), { loud: .14 * loud, wet: .05, room: openAir, ...o }); },
    };

    // ---------------------------------------------------------------- when things happen

    const next = { wave: 0, bird: 0, gull: 0, frog: 0, whale: 0, rise: 0 };
    /** Plans the next sounds. Called a few times each second. */
    function tick() {
      if (!parts) return;
      const t = ctx.currentTime;
      if (now.shore > .02 && t > next.wave) wave(1, between(-.3, .3), t + .05, true);
      if (now.birds > .03 && t > next.bird) next.bird = t + bird(t + .05, now.birds) + between(.5, 3.4);
      if (now.birds > .03 && t > next.gull) { const g = look.gull?.(); gull(t + .05, g?.pan, now.birds * (g?.loud ?? 1)); next.gull = t + between(9, 21); }
      if (now.night > .03 && t > next.frog) { frog(t + .05); next.frog = t + between(.9, 3.2); }
      if (now.deep > .25 && t > next.rise) { rise(t + .05, 4 + floor(random() * 9), .05 * now.deep); next.rise = t + between(3.5, 9); }
      if (now.deep > .7 && t > next.whale) { whale(t + .1); next.whale = t + between(13, 26); }
    }
    /** How much there is of the beach, the birds, the deep sea and the night. */
    function feel(mood, time = .5) {
      Object.assign(now, mood);
      if (!parts) return;
      const calm = 1 - now.night;
      glide(parts.far.gain, .15 * now.shore, time);
      glide(parts.palm.gain, .055 * now.leaves, time);
      glide(parts.deep.gain, .30 * now.deep, time);
      glide(parts.night.gain, now.night, time);
      glide(surface.frequency, 19000 * pow(.018, clamp(now.deep * 1.1)), time);
      glide(parts.palmPan.pan, mix(.45, -.45, now.night), time);     // the palm stands on the other side at night
      if (now.night > .02) crickets();
      if (now.birds < .03 && calm) next.bird = max(next.bird, ctx.currentTime + 1);
    }
    /** The water that somebody moves by scrolling: how fast it goes, and how much of the beach it covers. */
    function flow(speed, cover) {
      if (!parts) return;
      const v = clamp(speed);
      glide(parts.rush.gain, now.shore * (.22 * pow(v, .8) + .02 * cover), v > .05 ? .09 : .35);
      glide(parts.rushTone.frequency, 340 + 5200 * pow(v, 1.1) + 500 * cover, .12);
    }
    return {
      begin, tick, feel, flow, wave, bird, gull, frog, whale, rise, master, glide, next,
      play: (name, { after = 0, ...o } = {}) => { if (parts) PLAY[name]?.({ at: ctx.currentTime + after, ...o }); },
    };
  }

  function Sound() {
    const Context = window.AudioContext || window.webkitAudioContext;
    if (!Context || !window.StereoPannerNode) return null;
    let ctx = null, engine = null, ready = null, timer = 0, isOn = false, sleep = 0, mood = { shore: 1, birds: 1, deep: 0, night: 0, leaves: 1 };
    const look = { gull: null };
    const rest = () => new Promise(go => setTimeout(go));
    const run = () => { clearTimeout(sleep); ctx.resume(); if (!timer) timer = setInterval(engine.tick, 200); engine.glide(engine.master.gain, 1, .45); };
    const pause = () => { engine.glide(engine.master.gain, 0, .12); clearInterval(timer); timer = 0; clearTimeout(sleep); sleep = setTimeout(() => ctx.suspend(), 900); };
    async function start() {
      // Plays along with music, and stays silent when the phone is set to silent.
      try { navigator.audioSession.type = 'ambient'; } catch { /* Only Safari has this. */ }
      try { ctx = new Context({ latencyHint: 'balanced', sampleRate: 48000 }); } catch { ctx = new Context(); }
      engine = Engine(ctx, look);
      ctx.resume();
      await engine.begin(rest);
      engine.feel(mood, .3);
      const t = ctx.currentTime;
      Object.assign(engine.next, { wave: t + .1, bird: t + 1.6, gull: t + 4, frog: t + 1.2, whale: t + 5, rise: t + 1.2 });
    }
    // Nobody wants to look for the tab that makes noise.
    document.addEventListener('visibilitychange', () => { if (isOn) { if (document.hidden) pause(); else run(); } });
    return {
      get isOn() { return isOn; },
      /** Only call this with `true` when somebody asked for sound. It's done when the first sound can be heard. */
      async turn(on) {
        isOn = on;
        ready ??= start();
        await ready;
        if (!isOn || document.hidden) return pause();
        engine.feel(mood, .3);
        run();
      },
      mood(m) { mood = { ...mood, ...m }; if (isOn) engine.feel(mood); },
      flow(speed, cover) { if (isOn) engine.flow(speed, cover); },
      wave(strength, pan) { if (isOn) engine.wave(strength, pan); },
      play(name, o) { if (isOn) engine.play(name, o); },
      /** A function that tells where a gull is: how far to the right (-1 to 1) and how loud. */
      set gullAt(f) { look.gull = f; },
      get context() { return ctx; }, get output() { return engine?.master; },
    };
  }

  window.Sound = Sound;
  window.SoundEngine = Engine;
})();
