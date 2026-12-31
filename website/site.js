/* LowTide's website: what moves and what you can press. Without this file the page still shows all of its text. */
'use strict';

// Put the address of the project here once it's public, for example 'https://github.com/name/lowtide'.
// Every link to the code then appears by itself.
const REPOSITORY = '';

{
  const $ = (q, from = document) => from.querySelector(q), $$ = (q, from = document) => [...from.querySelectorAll(q)];
  const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
  const mix = (a, b, t) => a + (b - a) * t;
  const ease = t => 1 - (1 - t) ** 3;
  const calm = matchMedia('(prefers-reduced-motion: reduce)');
  const el = (html) => { const t = document.createElement('template'); t.innerHTML = html.trim(); return t.content.firstChild; };
  const icon = name => `<svg><use href="#i-${name}"/></svg>`;
  const root = document.documentElement;

  /** Calls `tick(seconds since the last picture)` while an element is on the screen, and rests when it isn't. */
  const live = (element, tick, margin = '0px') => {
    let id = 0, last = 0, isNear = false;
    const loop = now => {
      const dt = Math.min(.05, (now - last) / 1000);
      last = now;
      id = requestAnimationFrame(loop);
      tick(dt, now / 1000);
    };
    const update = () => {
      const go = isNear && !document.hidden;
      if (go && !id) { last = performance.now(); id = requestAnimationFrame(loop); }
      if (!go && id) { cancelAnimationFrame(id); id = 0; }
    };
    new IntersectionObserver(list => { isNear = list.at(-1).isIntersecting; update(); }, { rootMargin: margin }).observe(element);
    document.addEventListener('visibilitychange', update);
  };
  /** Runs once, when enough of an element is on the screen. */
  const when = (element, run, share = .45) => {
    const watch = new IntersectionObserver(list => { if (list.some(e => e.isIntersecting)) { watch.disconnect(); run(); } }, { threshold: share });
    watch.observe(element);
  };

  // ---------------------------------------------------------------- the sounds of the beach, if you want them

  const sound = window.Sound?.() ?? null, ears = $$('[data-sound]');
  const hear = (name, how) => sound?.play(name, how);
  /** Where something on the page is, between the left ear (-1) and the right ear (1). */
  const earOf = x => clamp(x / innerWidth * 2 - 1, -1, 1) * .7;
  const panOf = e => { const b = e.getBoundingClientRect(); return earOf(b.left + b.width / 2); };
  let greet = null;
  if (sound) {
    // The further down the page, the deeper you are under water. At the end it's night on the beach.
    const MOODS = Object.entries({
      '.sea': [1, .72, 1, 0, 0], '.app': [.85, .85, 1, 0, 0], '.features': [.55, .5, .3, .12, 0], '.safety': [.35, .1, 0, .5, 0], '.all': [.12, 0, 0, .95, 0], '.get': [.1, 0, 0, 1, 0], '.night': [.55, 0, .5, 0, 1],
    }).map(([q, v]) => [$(`main > ${q}`), v]);
    let isAsked = false;
    const feel = () => {
      isAsked = false;
      const all = [0, 0, 0, 0, 0];
      let sum = 0;
      for (const [part, v] of MOODS) { const b = part.getBoundingClientRect(), share = Math.max(0, Math.min(innerHeight, b.bottom) - Math.max(0, b.top)); sum += share; v.forEach((n, i) => { all[i] += n * share; }); }
      const [shore, birds, leaves, deep, night] = all.map(v => v / (sum || 1));
      sound.mood({ shore, birds, leaves, deep, night });
    };
    addEventListener('scroll', () => { if (!isAsked) { isAsked = true; setTimeout(feel, 90); } }, { passive: true });
    for (const e of ears) {
      e.hidden = false;
      e.addEventListener('click', async () => {
        const on = !sound.isOn;
        ears.forEach(b => b.setAttribute('aria-pressed', on));
        feel();
        try { await sound.turn(on); if (on && sound.isOn) greet?.(); }
        catch (error) { console.warn('This browser can’t play the sounds.', error); ears.forEach(b => { b.hidden = true; }); }
      });
    }
  }

  // ---------------------------------------------------------------- links to the code

  for (const e of $$('[data-repository]')) {
    if (!REPOSITORY) continue;
    e.hidden = false;
    if (e.matches('a')) e.href = REPOSITORY;
  }

  // ---------------------------------------------------------------- words and tiles that come up when you reach them

  for (const title of $$('h1, h2')) {
    title.innerHTML = title.textContent.trim().split(/\s+/).map((word, n) => `<span class="w"><span style="--n:${n}">${word.replace(/&/g, '&amp;')}</span></span>`).join(' ');
  }
  const groups = [$$('.lead'), $$('.tiles > *'), $$('.rules > li'), $$('.week, .nothing .boost, .terminal, .early, .code, .open .facts'), $$('.never li'), $$('.list section'), $$('details'), $$('.step .words > p, .step .inside, .step .loose')];
  for (const group of groups) for (const [i, e] of group.entries()) { e.classList.add('rise'); e.style.setProperty('--n', group.length > 2 ? i % 3 : 0); }
  if (!calm.matches && 'IntersectionObserver' in window) {
    const show = (e, watch) => { for (const x of e.matches('.words') ? $$('.wait', e) : [e]) x.classList.remove('wait'); watch.unobserve(e); };
    const watch = new IntersectionObserver(list => { for (const e of list) if (e.isIntersecting) show(e.target, watch); }, { rootMargin: '0px 0px -9% 0px', threshold: .01 });
    // The words of a step come up together, because the last ones may stay at the very bottom of a small screen.
    const watchSteps = new IntersectionObserver(list => { for (const e of list) if (e.isIntersecting) show(e.target, watchSteps); }, { threshold: .3 });
    for (const e of $$('h1, h2, .rise')) {
      if (e.tagName !== 'H1' && e.getBoundingClientRect().top < innerHeight) continue;
      e.classList.add('wait');
      const words = e.closest('.step .words');
      if (words) watchSteps.observe(words); else watch.observe(e);
    }
  }

  // ---------------------------------------------------------------- the sea

  const beach = $('.sea'), night = $('.night'), canvas = $('.stage canvas');
  const marksBox = $('.marks'), inside = $('.inside'), freeText = $('.free b'), loose = $$('.loose li');
  const HUE_NAMES = SHAPES.wide.map(p => p.hue);
  const gb = v => `${v.toFixed(1)} GB`;

  /** The card that says what's in a map piece. */
  let shownPiece = -1;
  function showInside(i) {
    if (i === shownPiece) return;
    shownPiece = i;
    const piece = SHAPES.wide[i], most = piece.inner[0]?.gb || 1;
    inside.className = `inside ${piece.hue}`;
    inside.innerHTML = `<p class="head"><span>${piece.name}</span><span>${gb(piece.gb)}</span></p>` + (piece.inner.length
      ? `<ul>${piece.inner.slice(0, 5).map(k => `<li><span>${k.name}</span><b>${gb(k.gb)}</b><i style="--w:${Math.round(k.gb / most * 100)}"></i></li>`).join('')}</ul>`
      : '<p>macOS itself, and files it manages. LowTide never touches this.</p>');
  }
  showInside(1);

  const taken = [21.1, 12.4, 6.2];
  const names = SHAPES.wide.map((p, i) => {
    const label = el(`<div class="${p.hue}${/amber|stone/.test(p.hue) ? ' dark' : ''}"><span>${p.name}</span><b>${gb(p.gb)}</b></div>`);
    marksBox.append(label);
    return { label, size: $('b', label), before: p.gb, after: p.gb - ({ 1: taken[0], 5: taken[1], 6: taken[2] }[i] || 0), shown: p.gb };
  });
  // Each loose pebble, and the piece it lies on.
  const LOOSE = [[9.8, 1, 'ocean'], [8.4, 5, 'ocean'], [6.4, 1, 'kelp'], [6.2, 6, 'amber dark'], [4.9, 1, 'amber dark'], [3.1, 5, 'coral'], [.9, 5, 'stone dark']];
  const pebbles = LOOSE.map(([v, , hue]) => { const e = el(`<div class="small ${hue}"><b>${v > 4 ? gb(v) : v}</b></div>`); marksBox.append(e); return e; });

  /** Turns the scroll position into a moment of the story. */
  let anchors = [];
  function measure() {
    const vh = innerHeight, top = beach.offsetTop;
    const step = name => {
      const e = $(`.step.${name}`), words = $('.words', e), pin = parseFloat(getComputedStyle(words).top) || 0;
      const from = top + e.offsetTop - pin;
      return [from, Math.max(from + 1, from + e.offsetHeight - words.offsetHeight)];
    };
    const [a0, a1] = step('low'), [b0, b1] = step('map'), [c0, c1] = step('clean'), [d0, d1] = step('back');
    anchors = [[0, 0], [vh * .10, .03], [mix(a0, a1, .25), .27], [a1, .31], [b0, .50], [b1, .61], [c0, .635], [mix(c0, c1, .12), .685], [mix(c0, c1, .8), .832], [c1, .845], [d0, .868], [mix(d0, d1, .8), .97], [top + beach.offsetHeight - vh, 1]];
  }
  function moment(y) {
    for (let i = 1; i < anchors.length; i++) if (y < anchors[i][0]) return mix(anchors[i - 1][1], anchors[i][1], clamp((y - anchors[i - 1][0]) / Math.max(1, anchors[i][0] - anchors[i - 1][0])));
    return 1;
  }

  function label(sea) {
    const list = sea.marks(), v = sea.view();
    // The name of a piece makes room while pebbles lie on it.
    const busy = new Array(7).fill(0);
    LOOSE.forEach(([, piece], i) => { busy[piece] = Math.max(busy[piece], list[7 + i].show * (1 - clamp(v.gone[i] * 4))); });
    names.forEach((n, i) => {
      const m = list[i], show = m.show * (1 - busy[i]);
      n.label.style.opacity = show.toFixed(3);
      if (!show) return;
      n.label.style.transform = `translate(${m.at[0].toFixed(1)}px, ${m.at[1].toFixed(1)}px) translate(-50%, -50%) scale(${(.55 + .45 * m.size).toFixed(3)})`;
      const cleaned = clamp((1 - m.size) / (1 - Math.sqrt(n.after / n.before) || 1)), size = mix(n.before, n.after, cleaned);
      if (Math.abs(size - n.shown) > .04) { n.shown = size; n.size.textContent = gb(size); }
    });
    pebbles.forEach((e, i) => {
      const m = list[7 + i];
      e.style.opacity = m.show.toFixed(3);
      if (m.show) e.style.transform = `translate(${m.at[0].toFixed(1)}px, ${m.at[1].toFixed(1)}px) translate(-50%, -50%) scale(${clamp(.55 + LOOSE[i][0] * .05, .5, 1).toFixed(2)})`;
    });
    loose.forEach((li, i) => li.classList.toggle('gone', v.gone[i] > .35));
    const text = gb(v.free);
    if (freeText.textContent !== text) freeText.textContent = text;
  }

  /** The moon as it is tonight: 0 is new, a half is full. After Meeus, "Astronomical Algorithms", chapter 48. */
  const moonAge = (() => {
    const night = new Date();
    if (night.getHours() > 5 && night.getHours() < 21) night.setHours(21);
    const t = (night / 864e5 - 10957.5) / 36525, sin = deg => Math.sin(deg * Math.PI / 180);
    const d = 297.8502 + 445267.1114 * t, sun = 357.5291 + 35999.0503 * t, moon = 134.9634 + 477198.8675 * t;
    const angle = d + 6.289 * sin(moon) - 2.1 * sin(sun) + 1.274 * sin(2 * d - moon) + .658 * sin(2 * d) + .214 * sin(2 * moon) + .11 * sin(d);
    return (angle / 360 % 1 + 1) % 1;
  })();
  const moonLit = (1 - Math.cos(moonAge * 2 * Math.PI)) / 2;

  // Words fade out when they leave, so they never lie on top of the glass.
  const blocks = $$('.step .words').map(words => ({ words, step: words.parentElement, pin: 0, height: 0, shown: 1 }));
  function measureBlocks() { for (const b of blocks) { b.pin = parseFloat(getComputedStyle(b.words).top) || 0; b.height = b.words.offsetHeight; } }
  function fadeWords() {
    for (const b of blocks) {
      const shown = clamp(1 + (b.step.getBoundingClientRect().bottom - b.pin - b.height) / (innerHeight * .15));
      if (shown !== b.shown) { b.shown = shown; b.words.style.opacity = shown; }
    }
  }
  /** On a tall screen, the sand is free where the words are not. This says where, as parts of the picture: left, right, top and bottom. */
  function freeSand() {
    const stage = $('.stage', beach), w = stage.clientWidth, h = stage.clientHeight;
    const lines = (step, name) => {
      const words = $(`.${step} .words`), range = document.createRange(), up = parseFloat(getComputedStyle(words).top) - words.getBoundingClientRect().top;
      range.selectNodeContents($(name, words));
      const r = $(name, words).getBoundingClientRect();
      return { right: range.getBoundingClientRect().right / w, top: (r.top + up) / h, bottom: (r.bottom + up) / h };
    };
    const low = lines('low', 'h2'), map = lines('map', 'h2'), back = lines('back', '.note');
    return { low: [0, 1, .5, low.top], map: [map.right, 1, map.top, map.bottom], back: [0, 1, back.bottom, 1] };
  }
  measureBlocks(); fadeWords();
  document.fonts?.ready.then(() => { measureBlocks(); fadeWords(); });
  addEventListener('scroll', fadeWords, { passive: true });
  addEventListener('resize', () => { measureBlocks(); fadeWords(); });

  /** The 3D scene shows tonight's real moon. The picture can't. */
  function tellMoon() {
    const name = moonLit < .02 ? 'a new moon, so it’s hard to see' : moonLit > .98 ? 'a full moon' : `${moonAge < .5 ? 'growing' : 'shrinking'}, ${Math.round(moonLit * 100)}% lit`;
    $('.moon').textContent = root.classList.contains('flat') ? `Tonight’s moon: ${name}. It pulls the tides, too.` : `The moon up there is tonight’s real one: ${name}. It pulls the tides, too.`;
  }

  /** Without 3D, a few pictures tell the same story. */
  function showPictures() {
    clearTimeout(late);
    if (root.classList.contains('flat')) return;
    root.classList.remove('sea-on');
    root.classList.add('flat');
    canvas.remove();
    const still = $('.still', beach), isWide = matchMedia('(min-aspect-ratio: 9/10)');
    const change = () => {
      const at = moment(scrollY), name = at < .42 || !isWide.matches ? 'sea' : at < .63 ? 'map' : at < .76 ? 'loose' : 'clean';
      if (!still.src.endsWith(`${name}.webp`)) still.src = `images/${name}.webp`;
      loose.forEach(li => li.classList.toggle('gone', at >= .76));
      freeText.textContent = gb(at < .76 ? 81.8 : 121.5);
    };
    measure(); change(); tellMoon();
    document.fonts?.ready.then(() => { measure(); change(); });
    addEventListener('scroll', change, { passive: true });
    addEventListener('resize', () => { measure(); change(); });
  }

  let sea = null;
  try { sea = Sea(canvas, SHAPES); } catch { /* This browser can't draw it. */ }
  // Some graphics drivers need many seconds to prepare the scene. Then the still picture is there first.
  const late = setTimeout(() => root.classList.add('late'), 2500);
  if (!sea) showPictures(); else sea.ready().then(() => {
    clearTimeout(late);
    const s = sea.state, isPhone = matchMedia('(pointer: coarse)').matches;
    let scale = Math.min(devicePixelRatio || 1, isPhone ? 1.6 : 1.5), best = scale, tries = 0, slow = 0, count = 0, isLost = false;
    let target = 0, pointer = [0, 0], isWarm = 12, lastRing = [0, 0, 0], hovered = -1;
    const speed = new Array(7).fill(0), liftSpeed = new Array(7).fill(0);
    s.isCalm = calm.matches;
    s.moon = [.045, Math.sin(moonAge * 2 * Math.PI), -Math.cos(moonAge * 2 * Math.PI), .45 + .55 * moonLit];
    sea.setScale(scale);
    measure();
    s.at = target = moment(scrollY);
    // A computer that needs very long for one picture gets the still ones. A slow one gets fewer pixels.
    const cost = sea.cost();
    if (cost > 120) return showPictures();
    if (cost > 26) { scale = Math.max(.6, scale * Math.sqrt(20 / cost)); sea.setScale(scale); }
    if (!calm.matches && s.at < .02 && !root.classList.contains('late')) s.sink = s.sink.map(() => 2.5);
    let born = -.25;

    // What there is to hear in the scene. `was` is how it looked in the last picture.
    let was = null;
    const xOf = p => sea.project(p)?.[0] ?? innerWidth / 2, letterPan = i => earOf(xOf([sea.letterX(i), .5, 0]));
    if (sound) {
      let quiet = [0, 0];
      sea.on.step = (x, z, v, i) => { const now = performance.now(); if (now < quiet[i]) return; quiet[i] = now + 34; hear('step', { loud: .55 + .2 * v, pan: earOf(xOf([x, -1, z])) }); };
      sea.on.snap = (x, z) => hear('snap', { pan: earOf(xOf([x, -1, z])) });
      sea.on.thud = (x, z, k) => hear('thud', { loud: .35 + .65 * k, pan: earOf(xOf([x, -1, z])) });
      sea.on.splash = (x, z, k) => hear('splash', { size: .4 + .6 * k, pan: earOf(xOf([x, -1, z])) });
      sea.on.poke = thing => {
        if (thing.kind === 'shell') hear('shell', { pan: earOf(xOf(thing.shell.at)) });
        if (thing.kind === 'nut') hear('knock', { pan: earOf(xOf(thing.nut.at)) });
        if (thing.kind === 'palm') hear('shake', { pan: s.night ? -.5 : .5 });
      };
      // The gull that you hear is one that you see, if there is one.
      sound.gullAt = () => {
        const seen = isSeen.beach && !s.night ? sea.life.gulls.filter(g => !g.thing.hidden).map(g => { const b = g.thing.bones; return [xOf([b[3], b[7], b[11]]), -b[11]]; }).filter(([x]) => x > 0 && x < innerWidth) : [];
        const one = seen[Math.floor(Math.random() * seen.length)];
        return one && { pan: earOf(one[0]), loud: clamp(1.25 - one[1] * .018, .5, 1.1) };
      };
      // Says hello with seven notes when the sound comes on.
      greet = () => { if (isSeen.beach && s.at < .3) for (let i = 0; i < 7; i++) setTimeout(() => { if (!calm.matches) { speed[i] += 2.6; sea.ring(sea.letterX(i), .3, 1); } hear('glass', { note: i, loud: .8, pan: letterPan(i) }); }, 260 + i * 130); };
    }
    /** Turns what moved since the last picture into sound. */
    function tell(dt) {
      const v = sea.view(), now = { tide: v.tide, melt: v.melt, pop: v.pop, back: v.back, gone: [...v.gone], beat: Math.sin(s.time * .62) };
      if (was && dt > 0) {
        const up = (name, at) => was[name] < at && now[name] >= at, passed = (name, at) => (was[name] < at) !== (now[name] < at);
        if (up('beat', 0)) sound.wave(s.night ? .8 : 1, 0);
        if (!s.night) {
          sound.flow(Math.abs(now.tide - was.tide) / dt / .85, clamp(v.flood));
          for (let i = 0; i < 7; i++) {
            if (passed('melt', .37 + i * .045)) hear('glass', { note: i, loud: .42, pan: earOf(sea.marks()[i].at[0]) });
            if ((was.gone[i] < .1) !== (now.gone[i] < .1)) { const pan = earOf(sea.marks()[7 + i].at[0]), size = clamp(LOOSE[i][0] / 10); hear('pebble', { size, loud: .8, pan }); hear('plop', { size, loud: .5, pan, after: .06 }); }
            if (passed('pop', .3 + i * .06)) hear('pebble', { size: clamp(LOOSE[i][0] / 10), loud: .45, pan: earOf(sea.marks()[7 + i].at[0]) });
          }
          if (passed('back', .85)) { hear('plop', { size: .7, pan: -.1 }); hear('glass', { note: 5, loud: .5, after: .1 }); }
        }
      }
      was = now;
    }

    function step(dt) {
      s.time += dt;
      target = moment(scrollY);
      s.at += (target - s.at) * (1 - Math.exp(-dt * 6.5));
      if (Math.abs(target - s.at) < .00002) s.at = target;
      s.look[0] += (pointer[0] - s.look[0]) * (1 - Math.exp(-dt * 3));
      s.look[1] += (pointer[1] - s.look[1]) * (1 - Math.exp(-dt * 3));
      // Letters surface one after another, and dive when you poke them.
      born += dt;
      for (let i = 0; i < 7; i++) {
        if (born > i * .11) {
          const before = s.sink[i];
          speed[i] += (-46 * s.sink[i] - 5.2 * speed[i]) * dt;
          s.sink[i] += speed[i] * dt;
          if (before > 1.1 && s.sink[i] <= 1.1) sea.ring(sea.letterX(i), 0, 1.6);
        }
        const up = i === hovered ? 1 : 0;
        liftSpeed[i] += (160 * (up - s.lift[i]) - 17 * liftSpeed[i]) * dt;
        s.lift[i] += liftSpeed[i] * dt;
      }
    }

    /** With less motion, the story is a few still pictures that change softly. */
    let stillAt = -1;
    function still() {
      const y = moment(scrollY), at = s.night ? 0 : [0, .25, .56, .70, .845, .985].reduce((a, b) => Math.abs(b - y) < Math.abs(a - y) ? b : a);
      if (at === stillAt && !s.night) return;
      stillAt = at;
      canvas.classList.remove('on');
      setTimeout(() => { s.at = at; s.time = 20; sea.render(); label(sea); canvas.classList.add('on'); }, 160);
    }

    let last = 0, id = 0;
    const isSeen = { beach: false, night: false };
    function loop(now) {
      id = requestAnimationFrame(loop);
      const gap = now - last;
      isWarm -= gap / 1000;
      // Moves at full speed while someone is looking around, and at half speed after a while, to save energy.
      if (gap < (isWarm > 0 && Math.abs(target - s.at) + Math.abs(speed[3]) > .0004 ? 7 : isWarm > 0 ? 14 : 30)) return;
      last = now;
      step(Math.min(.05, gap / 1000));
      sea.render();
      if (!s.night) label(sea);
      if (sound?.isOn) tell(Math.min(.2, gap / 1000)); else was = null;
      if (gap < 100 && isWarm > 0) {
        slow += gap; count++;
        if (count === 45) {
          // Draws fewer pixels if this computer can't keep up, and more again when it can.
          if (slow / count > 24 && scale > .6) { if (tries++) best = scale * .92; scale = Math.max(.6, scale * .84); sea.setScale(scale); }
          else if (slow / count < 18.5 && scale < best) { scale = Math.min(best, scale * 1.15); sea.setScale(scale); }
          slow = count = 0;
        }
      }
    }
    function update() {
      const go = (isSeen.beach || isSeen.night) && !document.hidden && !isLost;
      if (calm.matches) { if (go) still(); return; }
      if (go && !id) { last = performance.now(); id = requestAnimationFrame(loop); }
      if (!go && id) { cancelAnimationFrame(id); id = 0; }
    }
    /** There is one canvas for both scenes, because they are never on the screen together. */
    function move(toNight) {
      if (!!s.night === toNight) return;
      s.night = toNight ? 1 : 0;
      const stage = $('.stage', toNight ? night : beach);
      stage.insertBefore(canvas, $('.still', stage).nextSibling);
      stillAt = -1;
    }
    const watch = new IntersectionObserver(list => {
      for (const e of list) isSeen[e.target === night ? 'night' : 'beach'] = e.isIntersecting;
      if (isSeen.beach !== isSeen.night) move(isSeen.night);
      update();
    }, { rootMargin: '120px' });
    watch.observe(beach); watch.observe(night);
    document.addEventListener('visibilitychange', update);
    calm.addEventListener('change', () => { s.isCalm = calm.matches; if (id) { cancelAnimationFrame(id); id = 0; } update(); });
    addEventListener('scroll', () => { isWarm = 12; if (calm.matches) update(); }, { passive: true });
    const layOut = () => { measureBlocks(); measure(); s.free = freeSand(); };
    addEventListener('resize', () => { layOut(); isWarm = 12; if (calm.matches) { stillAt = -1; update(); } });
    document.fonts?.ready.then(layOut);

    // The pointer makes rings on the water, lifts map pieces and pushes letters under.
    for (const part of [beach, night]) {
      part.addEventListener('pointermove', e => {
        const box = canvas.getBoundingClientRect(), x = e.clientX - box.left, y = e.clientY - box.top;
        isWarm = 12;
        if (calm.matches) return;
        if (e.pointerType === 'mouse') { pointer = [x / box.width * 2 - 1, y / box.height * 2 - 1]; s.pointer = sea.reach(x, y); }
        const thing = e.pointerType === 'mouse' && !e.target.closest('a, button') ? sea.thingAt(x, y) : null;
        part.style.cursor = thing ? 'pointer' : '';
        const at = s.night ? -1 : sea.pieceAt(x, y), before = hovered;
        hovered = s.at > .5 && s.at < .64 ? at : -1;
        if (hovered >= 0) showInside(hovered);
        if (hovered >= 0 && hovered !== before) hear('glass', { note: hovered, loud: .34, pan: earOf(e.clientX) });
        if (e.timeStamp - lastRing[2] > 70 && Math.hypot(x - lastRing[0], y - lastRing[1]) > 16) {
          if (sea.ripple(x, y, .55) && Math.random() < .4) hear('drop', { loud: .55, pan: earOf(e.clientX) });
          lastRing = [x, y, e.timeStamp];
        }
      });
      part.addEventListener('pointerleave', () => { hovered = -1; s.pointer = null; part.style.cursor = ''; });
      part.addEventListener('pointerdown', e => {
        if (e.target.closest('a, button')) return;
        const box = canvas.getBoundingClientRect(), x = e.clientX - box.left, y = e.clientY - box.top;
        const letter = sea.letterAt(x, y), piece = s.night ? -1 : sea.pieceAt(x, y), thing = calm.matches ? null : sea.thingAt(x, y);
        if (thing) { sea.poke(thing); return; }
        if (letter >= 0) { speed[letter] += 9; sea.ring(sea.letterX(letter), .3, 1.8); hear('glass', { note: letter, pan: earOf(e.clientX) }); if (s.at < .2) hear('plop', { size: .9, loud: .7, pan: earOf(e.clientX), after: .05 }); }
        else if (sea.ripple(x, y, 1.6)) hear('plop', { size: .35, pan: earOf(e.clientX) });
        if (piece >= 0) { showInside(piece); hovered = piece; hear('glass', { note: piece, loud: .8, pan: earOf(e.clientX) }); }
      });
    }

    // The graphics driver can restart at any time, for example when a laptop wakes up.
    canvas.addEventListener('webglcontextlost', () => { isLost = true; update(); marksBox.remove(); showPictures(); });

    requestAnimationFrame(() => {
      sea.render();
      canvas.classList.add('on');
      root.classList.add('sea-on');
      // Now the words get their final size. With less motion, that takes a moment.
      layOut(); setTimeout(layOut, 80);
      setTimeout(() => root.classList.remove('late'), 900);
      update();
    });
  }).catch(error => { console.warn('The 3D sea could not start, so pictures are shown instead.', error); showPictures(); });

  // ---------------------------------------------------------------- the app window

  {
    const box = $('.window'), room = $('.window-room'), tabs = $$('[role=tab]', box), screen = $('.screen', box), say = $('.caption'), mode = $('.mode', box);
    const picture = (name, dark) => `images/${name}-${dark ? 'dark' : 'light'}.webp`;
    let now = 'overview', isDark = false, turnId = 0;

    /** The tide rises over the old picture and leaves the new one behind. */
    async function show(name, dark) {
      const id = ++turnId, title = tabs.find(t => t.dataset.screen === name);
      now = name; isDark = dark;
      tabs.forEach(t => { const on = t === title; t.setAttribute('aria-selected', on); t.tabIndex = on ? 0 : -1; });
      if (say.textContent !== title.dataset.say) say.textContent = title.dataset.say;
      $('.name', box).textContent = title.textContent;
      screen.setAttribute('aria-labelledby', title.id);
      hear('wash', { long: .85, loud: .8 });
      const next = new Image(1640, 1341);
      next.alt = `The ${title.textContent} screen of LowTide${dark ? ' in dark mode' : ''}, with sample data.`;
      next.src = picture(name, dark);
      try { await next.decode(); } catch { return; }
      if (id !== turnId) return;
      const old = $$('img', screen);
      screen.append(next);
      box.dataset.mode = dark ? 'dark' : 'light';
      const done = () => old.forEach(i => i.remove());
      if (calm.matches) return done();
      const start = performance.now();
      const frame = t => {
        const p = clamp((t - start) / 850), level = 108 - 118 * ease(p), swell = 3.4 * Math.sin(Math.PI * p);
        if (p >= 1 || id !== turnId) { next.style.clipPath = ''; return done(); }
        let shape = '0% 101%';
        for (let i = 0; i <= 24; i++) shape += `, ${(i / 24 * 100).toFixed(1)}% ${(level + swell * (Math.sin(i * .62 + t * .008) + .5 * Math.sin(i * 1.13 - t * .006))).toFixed(2)}%`;
        next.style.clipPath = `polygon(${shape}, 100% 101%)`;
        requestAnimationFrame(frame);
      };
      next.style.clipPath = 'polygon(0% 101%, 100% 101%, 100% 101%)';
      requestAnimationFrame(frame);
    }
    tabs.forEach((tab, i) => {
      tab.addEventListener('click', () => show(tab.dataset.screen, isDark));
      tab.addEventListener('keydown', e => {
        const to = { ArrowDown: i + 1, ArrowRight: i + 1, ArrowUp: i - 1, ArrowLeft: i - 1, Home: 0, End: tabs.length - 1 }[e.key];
        if (to === undefined) return;
        e.preventDefault();
        const next = tabs[(to + tabs.length) % tabs.length];
        next.focus();
        next.click();
      });
      // Loads a picture early, so that it's there when the tab is pressed.
      tab.addEventListener('pointerenter', () => { new Image().src = picture(tab.dataset.screen, isDark); }, { once: true });
    });
    mode.addEventListener('click', () => {
      mode.setAttribute('aria-pressed', !isDark);
      $('.say', mode).textContent = isDark ? 'Dark mode' : 'Light mode';
      show(now, !isDark);
    });

    // The window stands up as you scroll to it, and leans a little towards the pointer.
    let lean = [0, 0], shown = [0, 0], up = 0;
    if (!calm.matches) {
      box.addEventListener('pointermove', e => { if (e.pointerType === 'mouse') { const b = room.getBoundingClientRect(); lean = [(e.clientX - b.left) / b.width - .5, (e.clientY - b.top) / b.height - .5]; } });
      box.addEventListener('pointerleave', () => { lean = [0, 0]; });
      live(room, dt => {
        const p = ease(clamp((innerHeight - room.getBoundingClientRect().top) / (innerHeight * .95))), k = 1 - Math.exp(-dt * 7);
        up += (p - up) * k; shown = shown.map((v, i) => v + (lean[i] - v) * k);
        box.style.setProperty('--rx', `${((1 - up) * 30 - shown[1] * 3).toFixed(2)}deg`);
        box.style.setProperty('--ry', `${(shown[0] * 4).toFixed(2)}deg`);
        box.style.setProperty('--s', (.84 + .16 * up).toFixed(3));
      }, '200px');
    }
  }

  // ---------------------------------------------------------------- a crab that lives on this page

  // It walks along the sand under the app window. Further down it guards the button that does nothing.
  if (window.Beach) {
    const { unit, sub, cross, lens, place, BONES } = BeachKit, sand = $('.app'), perch = $('.perch'), boost = $('.boost');
    const box = el('<canvas class="crab" aria-hidden="true"></canvas>'), LEAN = 1.02;
    const DAY = { sun: unit([-.56, .72, -.40]), sunCol: [1.16, .96, .72], low: [1, .82, .60], mid: [.65, .86, .94], top: [.07, .45, .79], amb: [.60, .74, .90], sand: [.96, .79, .56] };
    const DEEP = { sun: unit([-.42, .80, .46]), sunCol: [1.02, 1, .96], low: [.20, .52, .72], mid: [.12, .42, .64], top: [.36, .74, .92], amb: [.46, .62, .78], sand: [.62, .16, .10] };
    const FOUND = [['star', -.40, .20, .62, .5, 0, 0, -.02, [.86, .62, 1.55]], ['half', -.29, -.62, .46, .4, .30, .22, .25], ['scallop', .20, .30, .36, .7, .22, 0, -.01], ['turret', .315, -.55, .34, -.55, 0, .06, .09], ['scallop', .43, .22, .30, -.6, .15, 0, -.01, [1, 1.08, .74]]];
    let gl = null, beach = null, host = null, scene = null, wait = 0, pointer = null;

    /** What there is to see at this place: how big the crab is, where it may walk, and what lies around. */
    function build() {
      const w = box.clientWidth, h = box.clientHeight, dpr = Math.min(2, devicePixelRatio || 1), isSand = host === sand, unitPx = isSand ? clamp(w / 13, 74, 100) : 96;
      box.width = Math.round(w * dpr); box.height = Math.round(h * dpr);
      const W = w / unitPx, lean = isSand ? LEAN : .30, far = 40, look = isSand ? [0, 0, 0] : [0, (h / 2 - 40) / unitPx, 0], eye = [look[0], look[1] + Math.sin(lean) * far, look[2] + Math.cos(lean) * far];
      const f = unit(sub(look, eye)), r = unit(cross(f, [0, 1, 0])), u = cross(r, f), tan = h / unitPx / 2 / far;
      const lie = isSand ? FOUND.filter((d, i) => W > 9 || i === 0 || i === 4).map(([shape, x, z, size, yaw, tip, roll, high, tint]) => { const bones = new Float32Array(BONES * 12); place(bones, 0, [x * W, high * 1.2, z], size, yaw, tip, roll); return { thing: { shape, bones, tint }, wall: [x * W, z, size * .95], spot: [x * W, z, size * .8, .5] }; }) : [];
      const crabs = isSand ? [Crab({ size: .74, seed: 5 }), ...(W > 9 ? [Crab({ size: .50, seed: 12, tint: [1, 1.28, .72] })] : [])] : [Crab({ size: .74, seed: 8 })];
      const end = isSand ? W * .5 - 1.1 : Math.min(1.3, W / 2 - 1), home = isSand ? [W > 9 ? .9 - W * .29 : -end, end, -.75, .35] : [-end, end, 0, 0];     // to the right of the coconut
      const world = { ground: () => 0, tide: -99, home, walls: lie.map(l => l.wall), pointer: null, isBrave: !isSand, hide: 0 };
      crabs.forEach((c, i) => {
        c.put([isSand ? (i ? W * .06 : -W * .1) : -.2, isSand ? (i ? -.5 : .1) : 0], world);
        c.onStep = (x, z, v) => { if (!i) hear('step', { loud: .6 + .2 * v, pan: earOf((x / W + .5) * w) }); };
        c.onSnap = () => hear('snap', { pan: earOf(box.getBoundingClientRect().left + (c.x / W + .5) * w) });
      });
      scene = { w, h, W, unitPx, lean, crabs, world, lie, air: isSand ? DAY : DEEP, ink: isSand ? [.28, .16, .06, .75] : [.30, .02, .02, .6], look: { cam: lens(eye, r, u, f, tan, w / h, [0, 0], 1, 100), eye, tide: -99 }, at: look };
    }
    function draw(time) {
      const s = scene, things = [...s.lie.map(l => l.thing), ...s.crabs.map(c => c.thing)];
      beach.shadows(things, s.air.sun, [0, 0, 0], Math.max(6, s.W + 3), 40, time);
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      gl.viewport(0, 0, box.width, box.height);
      gl.clearColor(0, 0, 0, 0);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
      beach.floor(s.look, [...s.crabs.map(c => [c.x, c.z, c.size * .5, .5 * (1 - clamp(c.jump * 2))]), ...s.lie.map(l => l.spot)], s.ink);
      gl.disable(gl.BLEND);
      beach.draw(things, s.look, s.air, time);
    }
    const spotOf = e => { const b = box.getBoundingClientRect(); return { x: (e.clientX - b.left - b.width / 2) / scene.unitPx, z: (e.clientY - b.top - b.height / 2) / scene.unitPx / Math.sin(scene.lean) }; };
    const crabAt = e => { if (!scene || host !== sand || !box.isConnected) return null; const p = spotOf(e); return scene.crabs.find(c => Math.hypot(p.x - c.x, p.z - c.z + .15) < c.size * .95); };

    /** Moves the crab to another place on the page. It's never at both, because there's a whole screen in between. */
    async function go(to) {
      if (host === to) return;
      host = to; scene = null;
      box.classList.remove('on');
      to.insertBefore(box, to === sand ? $('.shade', sand) : null);
      if (!beach) {
        gl = box.getContext('webgl2', { alpha: true, antialias: true, powerPreference: 'low-power' });
        beach = Beach(gl, { isAlone: true });
        const is = gl.getExtension('KHR_parallel_shader_compile');
        while (beach.work() || (is && !Object.values(beach.programs).every(p => gl.getProgramParameter(p, is.COMPLETION_STATUS_KHR)))) await new Promise(next => setTimeout(next, 20));
        for (const step of beach.steps) { step(); await new Promise(next => setTimeout(next, 25)); }
        beach.isReady = true;
      }
      if (!beach.isReady || host !== to) return;
      build(); draw(0);
      box.classList.add('on');
    }
    const start = to => { if (!root.classList.contains('flat')) go(to).catch(() => { box.remove(); host = scene = null; }); };
    for (const place of [sand, perch]) {
      new IntersectionObserver(list => { if (list.at(-1).isIntersecting) start(place); }, { rootMargin: place === sand ? '-40% 0px 500px' : '300px' }).observe(place);
      if (!calm.matches) live(place, (dt, now) => {
        // Half of the pictures are enough on a very fast screen.
        if (host !== place || !scene || (wait += dt) < .012) return;
        const b = box.getBoundingClientRect();
        if (b.bottom < 0 || b.top > innerHeight) { wait = 0; return; }
        scene.world.pointer = pointer;
        scene.crabs.forEach((c, i) => { scene.world.walls = [...scene.lie.map(l => l.wall), ...scene.crabs.filter(o => o !== c).map(o => o.wall())]; c.step(wait, scene.world); });
        wait = 0;
        draw(now);
      });
    }
    new ResizeObserver(() => { if (scene && (Math.abs(box.clientWidth - scene.w) > 1 || Math.abs(box.clientHeight - scene.h) > 1)) { build(); draw(0); } }).observe(box);
    box.addEventListener('webglcontextlost', () => { box.remove(); host = scene = null; root.classList.add('no-crab'); });
    sand.addEventListener('pointermove', e => { if (!scene || host !== sand || e.pointerType !== 'mouse') return; pointer = spotOf(e); sand.style.cursor = crabAt(e) ? 'pointer' : ''; });
    sand.addEventListener('pointerleave', () => { pointer = null; sand.style.cursor = ''; });
    sand.addEventListener('pointerdown', e => { const c = !e.target.closest('a, button') && crabAt(e); if (c) c.poke(); });
    // When somebody presses the button, the crab goes down with it and flies up again.
    const press = isDown => { box.classList.toggle('down', isDown); if (!isDown && scene && host === perch) { scene.crabs[0].poke(); scene.crabs[0].up = 3.1; if (calm.matches) draw(0); } };
    boost.addEventListener('pointerdown', () => { press(true); addEventListener('pointerup', () => press(false), { once: true }); addEventListener('pointercancel', () => press(false), { once: true }); });
    boost.addEventListener('click', e => { if (!e.detail) press(false); });
    perch.addEventListener('pointermove', e => { if (scene && host === perch) pointer = spotOf(e); });
  }

  // ---------------------------------------------------------------- glass that leans towards the pointer

  if (!calm.matches && matchMedia('(hover: hover)').matches) for (const tile of $$('.glass')) {
    let to = [0, 0], at = [0, 0], id = 0;
    const settle = () => {
      at = at.map((v, i) => v + (to[i] - v) * .14);
      tile.style.setProperty('--ry', `${(at[0] * 6).toFixed(2)}deg`);
      tile.style.setProperty('--rx', `${(-at[1] * 5).toFixed(2)}deg`);
      id = Math.abs(to[0] - at[0]) + Math.abs(to[1] - at[1]) > .002 ? requestAnimationFrame(settle) : 0;
    };
    const go = () => { id = id || requestAnimationFrame(settle); };
    tile.addEventListener('pointermove', e => {
      const b = tile.getBoundingClientRect(), x = (e.clientX - b.left) / b.width, y = (e.clientY - b.top) / b.height;
      to = [x - .5, y - .5];
      tile.style.setProperty('--px', `${x * 100}%`); tile.style.setProperty('--py', `${y * 100}%`); tile.style.setProperty('--shine', 1);
      go();
    });
    tile.addEventListener('pointerleave', () => { to = [0, 0]; tile.style.setProperty('--shine', 0); go(); });
  }

  // ---------------------------------------------------------------- when will the disk be full?

  {
    const tile = $('.forecast'), box = $('.chart', tile), day = $('.answer b', tile), button = $('.chip', tile), words = $('.answer', tile);
    const FULL = 494.4, USED = 412.6, PACE = 35.6 / 30, CLEAN = 39.7, BACK = 64, AHEAD = 118;
    const used = d => USED - 31.4 / 30 * Math.min(d, 30) + (d > 8 ? 9.4 * clamp((d - 8) * 2) : 0) - Math.max(0, d - 30) * .36 + (Math.sin(d * .9) * .9 + Math.sin(d * .31) * 1.3) * Math.min(1, d / 6);
    const date = days => new Date(Date.now() + days * 864e5).toLocaleDateString('en-US', { month: 'long', day: 'numeric' });
    let cleaned = 0, goal = 0, drawn = calm.matches ? 1 : 0, start = drawn, point = null;
    const svg = el('<svg aria-hidden="true"><defs><linearGradient id="fill" x1="0" y1="0" x2="0" y2="1"><stop stop-color="#fff" stop-opacity=".5"/><stop offset="1" stop-color="#fff" stop-opacity=".04"/></linearGradient><clipPath id="show"><rect y="-60" height="600"/></clipPath></defs><g></g></svg>');
    box.append(svg);
    function draw() {
      const w = box.clientWidth, h = box.clientHeight, LOW = 330, HIGH = 508;
      const x = d => 30 + (w - 60) * (d + BACK) / (BACK + AHEAD), y = v => h - 24 - (h - 40) * (v - LOW) / (HIGH - LOW);
      const now = USED - CLEAN * cleaned, left = (FULL - now) / PACE, past = [];
      for (let d = BACK; d >= 0; d -= 1) past.push([x(-d), y(used(d))]);
      const line = 'M' + past.map(p => p.map(v => v.toFixed(1)).join(' ')).join('L');
      const end = [x(left), y(FULL)], today = [x(0), y(now)], isLeft = end[0] > w * .62;
      const guide = point === null ? '' : (() => {
        const d = clamp((point - 30) / (w - 60)) * (BACK + AHEAD) - BACK, v = d <= 0 ? used(-d) : Math.min(FULL, now + d * PACE), px = x(d);
        return `<path d="M${px} ${y(FULL)}V${h - 24}" stroke="#fff" stroke-opacity=".6"/><circle cx="${px}" cy="${y(v)}" r="5" fill="#fff" stroke="none"/><text x="${clamp(px, 70, w - 70)}" y="${h - 4}" text-anchor="middle">${date(d)}, ${Math.round(v)} GB</text>`;
      })();
      $('#show rect', svg).setAttribute('width', drawn * w);
      $('g', svg).innerHTML = `
        <path d="M0 ${y(FULL)}H${w}" stroke="#fff" stroke-opacity=".75" stroke-dasharray="7 6"/><text x="30" y="${y(FULL) - 9}">Disk full, 494.4 GB</text>
        <g clip-path="url(#show)"><path d="${line}V${h}H${x(-BACK)}Z" fill="url(#fill)" stroke="none"/><path d="${line}" stroke="#fff" stroke-width="3"/>
        ${cleaned > .01 ? `<path d="M${x(0)} ${y(USED)}V${today[1]}" stroke="#ffe08a" stroke-width="3" stroke-dasharray="2 6"/>` : ''}
        <path d="M${today}L${end}" stroke="#ffe08a" stroke-width="3.5" stroke-dasharray=".1 9"/><circle cx="${end[0]}" cy="${end[1]}" r="8" fill="#ffe08a" stroke="#0a4580" stroke-width="3"/></g>
        <circle cx="${today[0]}" cy="${today[1]}" r="7" fill="#fff" stroke="#1775be" stroke-width="3"/>
        <text class="name" x="${today[0] + 14}" y="${today[1] + 24}">Today, ${now.toFixed(1)} GB</text>${guide}`;
      const text = date(left);
      if (Math.abs(cleaned - goal) < .02 && day.textContent !== text) day.textContent = text;
    }
    day.textContent = date((FULL - USED) / PACE);
    button.addEventListener('click', () => { hear('wash', { long: 1.1, pan: panOf(tile) }); if (!goal) hear('bubbles', { after: .3, pan: panOf(tile) }); goal = 1 - goal; button.textContent = goal ? 'Put it back' : 'Clean up 39.7 GB'; });
    box.addEventListener('pointermove', e => { point = e.clientX - box.getBoundingClientRect().left; });
    box.addEventListener('pointerleave', () => { point = null; });
    when(tile, () => { start = 1; });
    live(tile, dt => {
      drawn += (start - drawn) * (1 - Math.exp(-dt * 1.9));
      cleaned = calm.matches ? goal : cleaned + (goal - cleaned) * (1 - Math.exp(-dt * 4));
      draw();
    });
  }

  // ---------------------------------------------------------------- the app that keeps growing

  {
    const tile = $('.memory'), box = $('.chart', tile), size = $('.answer', tile), button = $('.chip', tile);
    const svg = el('<svg aria-hidden="true"><defs><linearGradient id="heat" x1="0" y1="0" x2="0" y2="1"><stop stop-color="#fff" stop-opacity=".55"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient><clipPath id="past"><rect y="-60" height="600"/></clipPath></defs><g></g></svg>');
    box.append(svg);
    const N = 90, others = [2.6, 1.4, .8], wiggle = (t, s) => Math.sin(t * .23 + s) * .06 + Math.sin(t * .071 + s * 2) * .1;
    let t = 0, heavy = 4.2, isOpen = true, wait = 0, carry = 0;
    const lines = [Array.from({ length: N }, (_, i) => 1.9 + 2.3 * clamp((i - 26) / 62) ** 1.1 + wiggle(i - N, 1) * (i < 86 ? 1 : .3)), ...others.map((v, k) => Array.from({ length: N }, (_, i) => v + wiggle(i - N, k * 3 + 2)))];
    const say = html => { if (size.innerHTML !== html) size.innerHTML = html; };
    function draw(part) {
      const full = box.clientWidth, w = full - 76, h = box.clientHeight, x = i => w * (i - part) / (N - 2), y = v => h - 12 - (h - 44) * v / 5;
      const last = lines[0], head = mix(last[N - 2], last[N - 1], part);
      const path = l => 'M' + l.map((v, i) => `${x(i).toFixed(1)} ${y(v).toFixed(1)}`).join('L');
      $('g', svg).innerHTML = [1, 2, 3, 4].map(v => `<path d="M0 ${y(v)}H${w}" stroke="#fff" stroke-opacity=".22" stroke-width="1"/><text x="${full - 24}" y="${y(v) + 5}" text-anchor="end">${v} GB</text>`).join('')
        + '<g clip-path="url(#past)">' + lines.slice(1).map(l => `<path d="${path(l)}" stroke="#fff" stroke-opacity=".5"/>`).join('')
        + `</g><g clip-path="url(#past)"><path d="${path(last)}V${h}H0Z" fill="url(#heat)" stroke="none"/><path d="${path(last)}" stroke="#fff" stroke-width="3.5"/></g><circle cx="${w}" cy="${y(head)}" r="7" fill="#fff" stroke="#d4452f" stroke-width="3"/>`;
      $('#past rect', svg).setAttribute('width', w);
    }
    button.addEventListener('click', () => {
      if (!isOpen) return;
      say(`Closed. <b>${heavy.toFixed(1)} GB</b> back`);
      hear('plop', { size: .8, pan: panOf(tile) }); hear('bubbles', { many: 14, after: .12, pan: panOf(tile) });
      isOpen = false; wait = 4.2; heavy = 0; button.disabled = true;
      if (calm.matches) { lines[0].splice(-3, 3, 2, .1, 0); draw(0); }
    });
    draw(0);
    new ResizeObserver(() => draw(0)).observe(box);
    if (!calm.matches) live(tile, dt => {
      carry += dt * 7;
      while (carry >= 1) {
        carry--; t++;
        if (isOpen) heavy = Math.min(4.6, heavy + (heavy < 4 ? .035 : .006));
        lines[0].push(isOpen ? heavy + wiggle(t, 1) * .8 : Math.max(0, lines[0].at(-1) * .25 - .02));
        others.forEach((v, k) => lines[k + 1].push(v + wiggle(t, k * 3 + 2)));
        lines.forEach(l => l.shift());
        if (isOpen) say(`Web browser, <b>${heavy.toFixed(1)} GB</b>`);
      }
      if (!isOpen && (wait -= dt) < 0) { isOpen = true; heavy = 1.1; button.disabled = false; }
      draw(carry);
    });
  }

  // ---------------------------------------------------------------- uninstall

  {
    const tile = $('.uninstall'), stack = $('.stack', tile), button = $('.chip', tile), words = $('.answer', tile);
    // Thin sheets on top of each other look like one thick piece of glass.
    $$('.slab', stack).forEach((slab, i) => { for (let k = 0; k < [3, 17, 3][i]; k++) slab.append(el(`<i style="--k:${k}"></i>`)); });
    when(tile, () => stack.classList.add('open'));
    let isGone = false;
    button.addEventListener('click', () => {
      isGone = !isGone;
      stack.classList.toggle('gone', isGone);
      [0, 1, 2].forEach(i => hear('glass', { note: isGone ? 4 - 2 * i : 2 * i, loud: .5, after: i * .1, pan: panOf(tile) }));
      hear('wash', { long: .8, loud: .6, pan: panOf(tile) });
      button.textContent = isGone ? 'Put it back' : 'Uninstall';
      words.innerHTML = isGone ? 'In the Trash for 7 days' : 'A game, <b>22.6 GB</b>';
    });
  }

  // ---------------------------------------------------------------- pebbles to throw around

  {
    const pit = $('.pit');
    const THINGS = [['Xcode', '18 GB', 'ocean', 62], ['Ollama', '14.6 GB', 'stone', 55], ['Docker', '12.2 GB', 'lagoon', 53], ['Simulators', '15.4 GB', 'rose', 57], ['Gradle', '6.4 GB', 'kelp', 46], ['node_modules', '7.9 GB', 'coral', 50], ['npm', '1.9 GB', 'amber', 35],
      ['Homebrew', '1.6 GB', 'amber', 40], ['pip', '800 MB', 'ocean', 30], ['CocoaPods', '600 MB', 'coral', 39], ['Hugging Face', '8.2 GB', 'violet', 48], ['Cargo', '1.1 GB', 'kelp', 34], ['Go', '500 MB', 'lagoon', 28], ['Yarn', '700 MB', 'rose', 31]];
    const balls = THINGS.map(([name, size, hue, r], i) => {
      const e = el(`<div class="${hue}">${name}<small>${size}</small></div>`);
      pit.append(e);
      return { e, base: r, r, x: 0, y: 0, vx: 0, vy: 0, a: (i % 5 - 2) * .12, va: 0, held: false };
    });
    let w = 0, h = 0, isPlaced = false, restless = 3, knocks = [];
    /** Pebbles that hit each other hard enough can be heard, but only the loudest ones and not all at once. */
    let silent = 0;
    const clink = now => {
      if (sound?.isOn && now > silent && knocks.length) { knocks.sort((a, b) => b.hard - a.hard).slice(0, 2).forEach((k, i) => hear('pebble', { size: clamp((k.r - 24) / 42), loud: clamp(k.hard / 700, .08, .9), pan: earOf(pit.getBoundingClientRect().left + k.x), after: i * .03 })); silent = now + .045; }
      knocks = [];
    };
    function size() {
      w = pit.clientWidth; h = pit.clientHeight;
      const k = clamp(Math.sqrt(w * h / 235000), .70, 1.28);
      balls.forEach((b, i) => {
        b.r = b.base * k;
        b.e.style.width = b.e.style.height = `${b.r * 2}px`;
        b.e.style.fontSize = `${clamp(b.r * (THINGS[i][0].length > 9 ? .27 : .33), 9.5, 21)}px`;
        if (!isPlaced) { b.x = b.r + (w - 2 * b.r) * ((i * .381966 + .08) % 1); b.y = -b.r - i * 58; }
        b.x = clamp(b.x, b.r, w - b.r);
      });
      if (!isPlaced && calm.matches) for (let i = 0; i < 700; i++) move(1 / 60);
      isPlaced = true; restless = calm.matches ? 0 : 3;
      put();
    }
    const put = () => balls.forEach(b => { b.e.style.transform = `translate(${(b.x - b.r).toFixed(1)}px, ${(b.y - b.r).toFixed(1)}px) rotate(${b.a.toFixed(3)}rad)`; });
    function move(dt) {
      for (let k = 0; k < 2; k++) {
        const d = dt / 2;
        for (const b of balls) {
          if (!b.held) { b.vy += 1500 * d; b.vx *= 1 - .5 * d; b.x += b.vx * d; b.y += b.vy * d; b.a += b.va * d; b.va *= 1 - 1.6 * d; }
          if (b.x < b.r) { b.x = b.r; b.vx = Math.abs(b.vx) * .45; } else if (b.x > w - b.r) { b.x = w - b.r; b.vx = -Math.abs(b.vx) * .45; }
          if (b.y > h - b.r) { if (b.vy > 90) knocks.push({ hard: b.vy * .5, r: b.r, x: b.x }); b.y = h - b.r; b.vy = -Math.abs(b.vy) * .32; b.vx *= .985; b.va += (b.vx / b.r - b.va) * .12; }
        }
        for (let pass = 0; pass < 3; pass++) for (let i = 0; i < balls.length; i++) for (let j = i + 1; j < balls.length; j++) {
          const a = balls[i], b = balls[j], dx = b.x - a.x, dy = b.y - a.y, far = Math.hypot(dx, dy) || .01, over = a.r + b.r - far;
          if (over <= 0) continue;
          const nx = dx / far, ny = dy / far, ma = a.held ? 0 : 1 / a.r ** 2, mb = b.held ? 0 : 1 / b.r ** 2, m = ma + mb || 1;
          a.x -= nx * over * ma / m; a.y -= ny * over * ma / m; b.x += nx * over * mb / m; b.y += ny * over * mb / m;
          const hit = (b.vx - a.vx) * nx + (b.vy - a.vy) * ny;
          if (hit < 0) {
            if (hit < -45) knocks.push({ hard: -hit, r: Math.min(a.r, b.r), x: a.x });
            const push = -1.28 * hit / m;
            a.vx -= push * nx * ma; a.vy -= push * ny * ma; b.vx += push * nx * mb; b.vy += push * ny * mb;
            const slip = (b.vx - a.vx) * -ny + (b.vy - a.vy) * nx;
            if (Math.abs(slip) > 60) { a.va -= slip * .004; b.va -= slip * .004; }
          }
        }
      }
      for (const b of balls) { b.a = Math.atan2(Math.sin(b.a), Math.cos(b.a)); b.a += (0 - b.a) * Math.min(1, dt * 2.8); b.y = Math.max(b.y, -900); }
    }
    for (const b of balls) {
      let track = [];
      b.e.addEventListener('pointerdown', e => {
        b.e.setPointerCapture(e.pointerId);
        const box = pit.getBoundingClientRect(), dx = b.x - (e.clientX - box.left), dy = b.y - (e.clientY - box.top);
        b.held = true; b.vx = b.vy = 0; track = [[e.clientX, e.clientY, e.timeStamp]]; restless = 4;
        b.e.style.zIndex = 5;
        const drag = m => {
          b.x = clamp(m.clientX - box.left + dx, b.r, w - b.r); b.y = Math.min(m.clientY - box.top + dy, h - b.r);
          track.push([m.clientX, m.clientY, m.timeStamp]); if (track.length > 6) track.shift();
          restless = 4;
          if (calm.matches) put();
        };
        const drop = () => {
          const [x0, y0, t0] = track[0], [x1, y1, t1] = track.at(-1), t = Math.max(16, t1 - t0) / 1000;
          b.held = false; b.vx = clamp((x1 - x0) / t, -2200, 2200); b.vy = clamp((y1 - y0) / t, -2200, 2200); b.va = b.vx / 300;
          b.e.style.zIndex = '';
          b.e.removeEventListener('pointermove', drag); b.e.removeEventListener('pointerup', drop); b.e.removeEventListener('pointercancel', drop);
        };
        b.e.addEventListener('pointermove', drag); b.e.addEventListener('pointerup', drop); b.e.addEventListener('pointercancel', drop);
      });
    }
    new ResizeObserver(size).observe(pit);
    let isStarted = calm.matches;
    when(pit, () => { isStarted = true; restless = 5; }, .3);
    live(pit, (dt, now) => {
      if (!isStarted || restless <= 0) return;
      move(dt); put(); clink(now);
      const isMoving = balls.some(b => b.held || Math.abs(b.vx) + Math.abs(b.vy) > 26 || Math.abs(b.a) > .16);
      restless = isMoving ? Math.max(restless, 1) : restless - dt;
    });
  }

  // ---------------------------------------------------------------- similar photos

  {
    const tile = $('.photos'), pile = $('.pile', tile), button = $('.chip', tile), words = $('.answer', tile), BEST = 3;
    const shots = Array.from({ length: 6 }, (_, i) => { const e = new Image(178, 134); e.loading = 'lazy'; e.alt = ''; e.src = `images/shot-${i + 1}.webp`; pile.append(e); return e; });
    const lay = (i, x, y, r) => { shots[i].style.setProperty('--x', `${x}px`); shots[i].style.setProperty('--y', `${y}px`); shots[i].style.setProperty('--r', `${r}deg`); };
    const heap = () => shots.forEach((e, i) => { e.classList.remove('away', 'best'); lay(i, (i - 2.5) * 3, (i % 3 - 1) * 4, (i - 2.5) * 3.2); });
    const fan = () => shots.forEach((e, i) => lay(i, (i - 2.5) * Math.min(48, (pile.clientWidth - 170) / 5), Math.abs(i - 2.5) ** 2 * 5 - 16, (i - 2.5) * 6.5));
    let isKept = false;
    heap();
    when(tile, fan);
    button.addEventListener('click', () => {
      isKept = !isKept;
      hear('wash', { long: .7, loud: .8, pan: panOf(tile) }); if (isKept) hear('glass', { note: 4, loud: .6, after: .35, pan: panOf(tile) });
      if (isKept) {
        shots.forEach((e, i) => { if (i === BEST) { e.classList.add('best'); lay(i, 0, -4, 0); } else { e.classList.add('away'); lay(i, (i - 2.5) * 90, 230, (i - 2.5) * 24); } });
        words.innerHTML = '1 kept, <b>5 gone</b>'; button.textContent = 'Put them back';
      } else { heap(); setTimeout(fan, calm.matches ? 0 : 420); words.textContent = '6 similar photos'; button.textContent = 'Keep the sharpest'; }
    });
  }

  // ---------------------------------------------------------------- startup items, receipt and menu bar

  {
    const tile = $('.startup'), total = $('.answer b', tile), switches = $$('[role=switch]', tile), GBS = [1.4, .9, .4];
    let shown = 2.7;
    const roll = to => {
      const from = shown, start = performance.now();
      const frame = now => { const p = calm.matches ? 1 : clamp((now - start) / 500); shown = mix(from, to, ease(p)); total.textContent = gb(Math.abs(shown)); if (p < 1) requestAnimationFrame(frame); };
      requestAnimationFrame(frame);
    };
    switches.forEach(s => s.addEventListener('click', () => {
      s.setAttribute('aria-checked', s.getAttribute('aria-checked') !== 'true');
      hear('tick', { loud: 1.6, speed: s.getAttribute('aria-checked') === 'true' ? 1.12 : .88, pan: panOf(s) });
      roll(switches.reduce((sum, e, i) => sum + (e.getAttribute('aria-checked') === 'true' ? GBS[i] : 0), 0));
    }));
  }
  {
    const paper = $('.paper > div');
    const print = () => {
      if (calm.matches) return;
      const height = paper.offsetHeight, lines = 11;
      for (let i = 0; i < lines; i++) hear('line', { after: i * 2.3 / lines, pan: panOf(paper) });
      paper.animate(Array.from({ length: lines + 1 }, (_, i) => ({ transform: `translateY(${-(1 - i / lines) * height}px)`, easing: 'cubic-bezier(.3,0,.1,1)' })), { duration: 2300, fill: 'backwards' });
    };
    if (!calm.matches) { paper.style.transform = 'translateY(-105%)'; when($('.receipt'), () => { paper.style.transform = ''; print(); }, .55); }
    $('.receipt').addEventListener('click', print);
  }
  {
    const button = $('.strip button'), panel = $('#panel'), clock = $('.clock');
    const tell = () => { clock.textContent = new Date().toLocaleString('en-US', { weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' }).replace(/,/g, ''); };
    const toggle = open => { button.setAttribute('aria-expanded', open); panel.classList.toggle('shut', !open); hear('tick', { pan: panOf(button) }); if (open) hear('bubbles', { many: 4, loud: .8, after: .06, pan: panOf(button) }); };
    tell(); setInterval(tell, 15000);
    button.addEventListener('click', () => toggle(button.getAttribute('aria-expanded') !== 'true'));
    if (!calm.matches) { toggle(false); when($('.desk'), () => setTimeout(() => toggle(true), 350), .5); }
  }

  // ---------------------------------------------------------------- seven days to change your mind

  {
    const week = $('.week'), tank = $('.tank', week), pebble = $('.pebble', week), slider = $('input', week), words = $('.answer', week), button = $('.chip', week), moons = $('.moons', week);
    // From new moon to half moon takes about seven days, like the tide going from its strongest to its weakest.
    moons.innerHTML = Array.from({ length: 8 }, (_, i) => { const k = 1 - 2 * i / 14, r = 10; return `<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="${r}" fill="#0d4a73"/><path fill="#fff" d="M12 ${12 - r}A${r} ${r} 0 0 1 12 ${12 + r}A${(r * k).toFixed(2)} ${r} 0 0 ${k >= 0 ? 0 : 1} 12 ${12 - r}Z"/></svg>`; }).join('');
    const water = el('<canvas></canvas>'), g = water.getContext('2d');
    tank.prepend(water);
    let day = 2, isBack = false, level = .62, y = 0, vy = 0, fade = 1, bubbles = [];
    function tell() {
      day = +slider.value;
      slider.style.setProperty('--at', day / 7 * 100);
      $$('svg', moons).forEach((m, i) => m.classList.toggle('on', i === day));
      slider.setAttribute('aria-valuetext', day ? `${day} ${day === 1 ? 'day' : 'days'} after the cleanup` : 'The day of the cleanup');
      button.disabled = day === 7 && !isBack;
      button.textContent = isBack ? 'Clean up again' : 'Put back';
      words.innerHTML = isBack ? 'Back where it was, as if nothing happened.' : day === 7 ? 'Day 7. It leaves the Trash, and <b>6.2 GB</b> is free.' : `${day ? `Day ${day}` : 'Just cleaned'}. Still in the Trash, so you can put it back.`;
    }
    slider.addEventListener('input', () => { isBack = false; tell(); hear('glass', { note: Math.min(6, day), loud: .4, pan: panOf(tank) }); if (day === 7) hear('bubbles', { many: 22, loud: 1.2, after: .1, pan: panOf(tank) }); });
    button.addEventListener('click', () => { isBack = !isBack; if (!isBack) { slider.value = 0; } else vy = 340; tell(); hear('splash', { size: .8, pan: panOf(tank) }); });
    const draw = (dt, t) => {
      const w = tank.clientWidth, h = tank.clientHeight, dpr = Math.min(2, devicePixelRatio || 1), isGone = day === 7 && !isBack;
      if (water.width !== Math.round(w * dpr)) { water.width = w * dpr; water.height = h * dpr; }
      level += ((isGone ? .34 : .62) - level) * (1 - Math.exp(-dt * 2.6));
      const top = h * (1 - level), wave = (x, k, s) => Math.sin(x * .017 * k + t * s) * 4 + Math.sin(x * .029 * k - t * s * .7) * 2.5;
      g.setTransform(dpr, 0, 0, dpr, 0, 0); g.clearRect(0, 0, w, h);
      for (const [dy, color, k, s] of [[-9, 'rgba(120,196,226,.75)', .8, .9], [0, null, 1, 1.3]]) {
        const fill = color || (() => { const c = g.createLinearGradient(0, top, 0, h); c.addColorStop(0, '#2f95c8'); c.addColorStop(1, '#0a3f64'); return c; })();
        g.fillStyle = fill; g.beginPath(); g.moveTo(0, h);
        for (let x = 0; x <= w + 8; x += 8) g.lineTo(x, top + dy + wave(x, k, s));
        g.lineTo(w, h); g.fill();
      }
      const ph = pebble.offsetHeight, rest = isBack ? h - ph - 8 : top - ph * .60 + wave(w / 2, 1, 1.3);
      if (calm.matches) y = rest; else { vy += (rest - y) * 60 * dt; vy *= Math.exp(-dt * (isBack ? 7 : 4)); y += vy * dt; y = Math.min(y, h - ph - 6); }
      fade += ((isGone ? 0 : 1) - fade) * (1 - Math.exp(-dt * 5));
      if (isGone && fade > .08 && !calm.matches) bubbles.push({ x: w / 2 + (Math.random() - .5) * 130, y: y + ph * .6, r: 2 + Math.random() * 7, v: 24 + Math.random() * 60 });
      g.fillStyle = 'rgba(255,240,200,.8)';
      bubbles = bubbles.filter(b => { b.y -= b.v * dt; b.r -= dt * 1.6; if (b.r < .3) return false; g.beginPath(); g.arc(b.x + Math.sin(b.y * .06) * 4, b.y, b.r, 0, 7); g.fill(); return true; });
      pebble.style.opacity = fade.toFixed(3);
      pebble.style.transform = `translate(${(w / 2 - pebble.offsetWidth / 2).toFixed(1)}px, ${y.toFixed(1)}px) rotate(${(Math.sin(t * .9) * (isBack ? 0 : 3)).toFixed(2)}deg) scale(${(.6 + .4 * fade).toFixed(3)})`;
    };
    tell();
    if (calm.matches) { const once = () => { level = day === 7 && !isBack ? .34 : .62; fade = day === 7 && !isBack ? 0 : 1; draw(1, 1); }; slider.addEventListener('input', once); button.addEventListener('click', once); new ResizeObserver(once).observe(tank); } else live(tank, draw);
  }

  // ---------------------------------------------------------------- the button that does nothing

  {
    const button = $('.boost'), words = $('.nothing .answer');
    const LINES = ['Nothing happened, and that’s the point. macOS already fills and empties memory by itself, and emptying it by force only makes your apps slower. LowTide shows you the app that uses too much instead.',
      'Still 0 GB freed. It does feel nice to press, though.', 'It’s a very good button. It just doesn’t belong in a cleaner.'];
    let pressed = 0;
    button.addEventListener('pointerdown', () => { hear('button', { pan: panOf(button) }); addEventListener('pointerup', () => hear('button', { up: true, pan: panOf(button) }), { once: true }); });
    button.addEventListener('click', e => { if (!e.detail) { hear('button'); hear('button', { up: true, after: .11 }); } });
    button.addEventListener('click', () => {
      words.textContent = LINES[Math.min(pressed++, 2)];
      if (!calm.matches) words.animate([{ opacity: 0, translate: '0 14px' }, { opacity: 1, translate: '0 0' }], { duration: 500, easing: 'cubic-bezier(.22,1,.36,1)' });
    });
  }

  // ---------------------------------------------------------------- every feature

  {
    const list = $('.list'), sections = $$('section', list), filter = $('.filter');
    const make = (name, count) => { const b = el(`<button type="button" aria-pressed="false"></button>`); b.textContent = count ? `${name} ${count}` : name; filter.append(b); return b; };
    const all = make('Everything'), buttons = sections.map(s => make(s.dataset.group, $$('dt', s).length));
    all.setAttribute('aria-pressed', true);
    const pick = index => {
      hear('drop', { loud: 2.2 });
      list.classList.toggle('some', index >= 0);
      sections.forEach((s, i) => s.classList.toggle('on', i === index));
      [all, ...buttons].forEach((b, i) => b.setAttribute('aria-pressed', i === index + 1));
    };
    all.addEventListener('click', () => pick(-1));
    buttons.forEach((b, i) => b.addEventListener('click', () => pick(b.getAttribute('aria-pressed') === 'true' ? -1 : i)));
  }

  for (const e of $$('details')) $('summary', e).addEventListener('click', () => hear('bubbles', { many: e.open ? 2 : 5, loud: .8, pan: panOf(e) }));

  // ---------------------------------------------------------------- copying the commands, and tonight's moon

  {
    const button = $('.copy'), text = $('span', button), code = $('.terminal code');
    button.addEventListener('click', async () => {
      try { await navigator.clipboard.writeText(code.textContent); text.textContent = 'Copied'; }
      catch { getSelection().selectAllChildren(code); text.textContent = 'Selected'; }
      hear('tick', { loud: 1.4, pan: panOf(button) });
      setTimeout(() => { text.textContent = 'Copy'; }, 2200);
    });
    tellMoon();
  }
}
