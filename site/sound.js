// The game's sound. The effects are worked out here, sample by sample. The music is one file with four parts in it, written for this game.
const RATE = 44100, turn = Math.PI * 2, clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)), smooth = (a, b, x) => { const t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); };
// Where each part of the music starts in the file and how long it is, and where its loop starts and how long that is, in seconds.
const places = {march: [0.25, 43.5659, 6.1737, 37.0422], aim: [44.0659, 9.6105, 3.0868, 6.1737], won: [53.9264, 9.0676], lost: [63.244, 7.7171]};
const beat = (48 * 61 - 440) / 62 / 104;  // the march fits the flight down the trench

// ---- Effects ----
/** Works out a sound: `wave` gives a function from the time in seconds to a level. Its loudest moment ends up at 1. It stops now and then, so that the page can draw in between. */
function* make(seconds, wave, echoes = []) {
  const n = Math.round(seconds * RATE), out = new Float32Array(n), at = wave(); for (let i = 0; i < n; i++) { out[i] = at(i / RATE); if (i % 512 === 511) yield; }
  for (const [late, k] of echoes) { const d = Math.round(late * RATE); let low = 0; for (let i = n - 1; i >= d; i--) out[i] += k * (low += (out[i - d] - low) * 0.45); }
  let top = 0; for (const v of out) top = Math.max(top, Math.abs(v)); const end = Math.min(n, 2000); for (let i = 0; i < n; i++) out[i] *= Math.min(1, (n - i) / end) / top; return out;
}
const hiss = () => Math.random() * 2 - 1, fall = (t, long) => t < 0 ? 0 : Math.exp(-t / long);
/** An oscillator that keeps its place while its pitch moves. */
const spin = () => { let a = 0; return f => Math.sin(turn * (a += f / RATE)); };
/** Lets through what's below a pitch, or only what's around it. */
const below = () => { let v = 0; return (x, f) => v += (x - v) * (1 - Math.exp(-turn * f / RATE)); };
const around = (sharp = 0.5) => { let low = 0, mid = 0; return (x, f) => { const k = 2 * Math.sin(Math.PI * Math.min(f, 7000) / RATE); low += k * mid; mid += k * (x - low - sharp * mid); return mid; }; };
const bell = (t, f, long) => (Math.sin(turn * f * t) + 0.35 * Math.sin(turn * f * 2.756 * t) * fall(t, long * 0.3) + 0.2 * Math.sin(turn * f * 2 * t)) * fall(t, long) * clamp(t * 700);

const recipes = {
  // The ship's: a quick, falling zap, like a wire that's been struck, with the trench's walls answering. There are three, so that it never rattles.
  ...Object.fromEntries([1, 0.93, 1.08].map((k, i) => ['laser' + i, () => make(0.36, () => { const a = spin(), b = spin(); return t => { const f = 185 + k * (2700 * fall(t, 0.034) + 620 * fall(t, 0.12)); return Math.tanh(2 * a(f + 900 * fall(t, 0.05) * b(f * 1.503))) * fall(t, 0.07) * clamp(t * 1500) + 0.45 * hiss() * fall(t, 0.004); }; }, [[0.031, 0.30], [0.073, 0.18]])])),
  // The turrets': lower, slower and rougher.
  turret: () => make(0.5, () => { const a = spin(), b = spin(), soft = below(); return t => { const f = 88 + 760 * fall(t, 0.075); return soft(Math.tanh(4 * a(f)) * (0.75 + 0.25 * b(61)), 2600) * fall(t, 0.13) * clamp(t * 900) + 0.2 * hiss() * fall(t, 0.008); }; }, [[0.047, 0.3]]),
  // A turret bursts: a deep push and a cloud of smoke rolling away between the walls. No crackle in it, because that sounds like broken speakers.
  boom: () => make(1.5, () => { const a = spin(), soft = below(), soft2 = below(), soft3 = below(); return t => { const f = 150 + 2300 * fall(t, 0.06) + 650 * fall(t, 0.28); return (soft3(soft2(soft(hiss(), f), f * 1.3), 5000) * 3.2 * fall(t, 0.27) + a(62 + 110 * fall(t, 0.05)) * fall(t, 0.15) * 0.7) * smooth(0, 0.006, t); }; }, [[0.083, 0.26], [0.171, 0.15]]),
  // Something hits the shield.
  hit: () => make(0.75, () => { const a = spin(), soft = below(); return t => (Math.sin(turn * 311 * t) + 0.8 * Math.sin(turn * 523 * t) + 0.6 * Math.sin(turn * 859 * t) + 0.4 * Math.sin(turn * 1307 * t)) * 0.28 * fall(t, 0.13) + soft(hiss() * (Math.sin(turn * 57 * t) > 0 ? 1 : 0.15), 3200) * 0.9 * fall(t, 0.17) + a(48 + 110 * fall(t, 0.04)) * fall(t, 0.14); }),
  down: () => make(2.3, () => { const a = spin(), b = spin(), soft = below(), soft2 = below(); return t => { const f = 140 + 4600 * fall(t, 0.16); return soft2(soft(hiss(), f), f * 1.5) * 2.4 * fall(t, 0.5) + a(34 + 70 * fall(t, 0.09)) * fall(t, 0.42) + Math.tanh(2.5 * b(52 + 560 * fall(t, 0.55) * (1 + 0.05 * Math.sin(turn * 11 * t)))) * 0.26 * smooth(0.05, 0.2, t) * fall(t, 0.75); }; }),
  // The file on its way: a thump, a rush of air, and two notes that glide down together as it gets away.
  launch: () => make(1.9, () => {
    const a = spin(), b = spin(), c = spin(), band = around(0.55);
    return t => {
      const away = fall(t - 0.12, 0.62), sing = (240 + 900 * clamp(t / 0.07) * (t < 0.12 ? 1 : away)) * (1 + 0.012 * Math.sin(turn * 5.5 * t));
      return a(48 + 130 * fall(t, 0.055)) * fall(t, 0.17) * 1.25 + band(hiss(), 320 + 3000 * smooth(0, 0.16, t) * (t < 0.16 ? 1 : fall(t - 0.16, 0.5))) * 0.7 * clamp(t * 14) * fall(t, 0.5) + (b(sing) + 0.6 * c(sing * 1.498)) * 0.36 * clamp(t * 40) * fall(t, 0.52);
    };
  }, [[0.061, 0.22]]),
  // It clicks into the port, and there are the two notes of something that's been plugged in.
  arrive: () => make(2, () => { const a = spin(), band = around(0.25), soft = below(); return t => band(hiss(), 1900) * 0.9 * (fall(t, 0.006) + 0.9 * fall(t - 0.075, 0.009)) + a(33 + 95 * fall(t, 0.06)) * fall(t, 0.42) * 1.1 + soft(hiss(), 200 + 3800 * fall(t, 0.12)) * fall(t, 0.3) * 0.9 + (t > 0.10 ? bell(t - 0.10, 622.3, 0.5) * 0.42 : 0) + (t > 0.24 ? bell(t - 0.24, 932.3, 0.8) * 0.46 : 0); }),
  locked: () => make(0.26, () => t => bell(t, 1046.5, 0.05) + (t > 0.085 ? bell(t - 0.085, 1568, 0.07) : 0)),
  mend: () => make(0.8, () => t => [932.3, 1244.5, 1864.7].reduce((sum, f, i) => t > i * 0.07 ? sum + bell(t - i * 0.07, f, 0.22) * 0.5 : sum, 0)),
};
const loud = { laser: 0.34, turret: 0.52, boom: 0.95, hit: 0.72, down: 0.85, launch: 0.95, arrive: 0.80, locked: 0.24, mend: 0.24 }, level = 0.36;  // `level` is the music's

/** `url` is where the music is. Nothing makes a sound until `wake` is called from a click. */
export function createSound(url) {
  const waves = {}, buffers = {}; let ctx = null, out, air, music, tune, file = null, shift = 0, loading = null, playing = null, wanted = null, sleep = 0, lately = 0, worn = -1, on = true;
  try { on = localStorage.getItem('usb2frame-sound') !== 'off'; } catch {}
  /** Fetches and unpacks the music. It can be done before there's been a click. */
  function load() {
    return loading ??= fetch(url).then(a => { if (!a.ok) throw new Error(url); return a.arrayBuffer(); }).then(a => new OfflineAudioContext(2, 1, RATE).decodeAudioData(a)).then(b => {
      // Browsers don't agree on where an MP3 starts, so there's a click in it at 0.05 s.
      const x = b.getChannelData(0), n = Math.round(0.24 * RATE); let top = 0; for (let i = 1; i < n; i++) if (Math.abs(x[i]) > Math.abs(x[top])) top = i; shift = top / RATE - 0.05; file = b; if (wanted) join();
    }).catch(error => { console.warn('No music', error); loading = null; });
  }
  function build() {
    ctx = new (window.AudioContext ?? window.webkitAudioContext)({ latencyHint: 'balanced' }); try { navigator.audioSession.type = 'ambient'; } catch {}  // next to whatever else is playing, not instead of it
    const limit = ctx.createDynamicsCompressor(); Object.entries({ threshold: -4, knee: 0, ratio: 20, attack: 0.001, release: 0.12 }).forEach(([k, v]) => { limit[k].value = v; }); limit.connect(ctx.destination);
    out = ctx.createGain(); out.gain.value = 0; out.connect(limit); tune = ctx.createBiquadFilter(); tune.type = 'lowpass'; tune.Q.value = 0.4; tune.connect(out); music = ctx.createGain(); music.gain.value = level; music.connect(tune); air = ctx.createGain(); air.connect(out);
  }
  /** Starts part of the music at a time, `from` seconds into it, and lets go of what was playing. */
  function begin(name, at = 0, from = 0, over = 0.03) {
    const [start, long, loop, round] = places[name], now = ctx.currentTime, when = Math.max(now + 0.005, at); quiet(when, over); if (!file) return;
    const s = ctx.createBufferSource(), g = ctx.createGain(); s.buffer = file; if (round) { s.loop = true; s.loopStart = start + shift + loop; s.loopEnd = start + shift + loop + round; }
    g.gain.setValueAtTime(from ? 0 : 1, when); if (from) g.gain.linearRampToValueAtTime(1, when + 0.05); s.connect(g).connect(music); s.start(when, start + shift + from); if (!round) s.stop(when + long - from); playing = { name, s, g, when, from };
  }
  function quiet(at = ctx.currentTime, over = 0.03) { if (!playing) return; const { s, g } = playing; g.gain.cancelScheduledValues(at); g.gain.setValueAtTime(1, at); g.gain.linearRampToValueAtTime(0, at + over); s.stop(at + over + 0.02); playing = null; }
  /** Where the music should be by now. That's when it has just loaded, or sound's been turned on again. */
  function join() {
    if (!ctx || !file || !on || !wanted) return; const at = ctx.currentTime, { name, when, from } = wanted, gone = at - when + from, [, long, loop, round] = places[name];
    if (gone <= 0) { begin(name, when, from); return; } if (round) begin(name, at + 0.02, gone < loop ? gone + 0.02 : loop + (gone + 0.02 - loop) % round); else if (gone < long - 1) begin(name, at + 0.02, gone + 0.02);
  }
  function want(name, when, from = 0, over) { wanted = { name, when, from }; if (on && file) begin(name, when, from, over); }
  const duck = (depth, long) => { const g = music.gain, t = ctx.currentTime; g.cancelScheduledValues(t); g.setTargetAtTime(level * depth, t, 0.03); g.setTargetAtTime(level, t + long, 0.35); };
  const awake = () => ctx && on && ctx.state === 'running';
  const self = {
    /** Everything that takes a moment, as a list of small steps. One that returns true wants another turn. */
    steps: () => [...Object.keys(recipes).map(name => {
      let job; return () => { job ??= recipes[name](); const start = performance.now(); let part; do part = job.next(); while (!part.done && performance.now() - start < 4); if (part.done) waves[name] = part.value; return !part.done; };
    }), () => { if (on) load(); }, () => { if (on && !ctx && navigator.userActivation?.hasBeenActive) { build(); ctx.suspend(); } }],  // opening the speakers can take 0.1 s, so not when the headset starts to move
    get on() { return on; },
    /** From a click or a key: browsers don't let a page make a sound before that. */
    wake() { clearTimeout(sleep); if (!on) return; if (!ctx) build(); ctx.resume(); load(); },
    turn(to) { on = to; try { localStorage.setItem('usb2frame-sound', on ? 'on' : 'off'); } catch {} if (on) { self.wake(); if (wanted) join(); } else if (ctx) { quiet(); ctx.suspend(); } },
    /** How far on the headset is. Until then, the music only comes out of its speakers. */
    wear(p) { if (!ctx || p === worn) return; worn = p; const t = ctx.currentTime; out.gain.setTargetAtTime(smooth(0, 0.7, p) * 0.75 + 0.25 * smooth(0.6, 1, p), t, 0.05); tune.frequency.setTargetAtTime(260 * (20000 / 260) ** smooth(0.3, 0.95, p), t, 0.05); },
    /** The flight, from `seconds` after its start. It comes in on a bar. */
    fly(seconds = 0) { if (!ctx) { return; } const bar = beat * 4, from = seconds ? Math.ceil(seconds / bar - 0.02) * bar : 0; want('march', ctx.currentTime + Math.max(0.02, from - seconds), from); },
    /** The port comes into view in `soon` seconds. The music changes on the beat, and at the end of the march if that's about then. */
    near(soon) {
      if (!ctx || wanted?.name !== 'march') return; const t = ctx.currentTime + soon, at = t - wanted.when + wanted.from, whole = 104 * beat, end = Math.round((at - whole) / (96 * beat)) * 96 * beat + whole;
      const to = Math.abs(at - end) < 0.7 && end - at > -soon ? end : Math.ceil(at / beat) * beat; want('aim', wanted.when - wanted.from + to);
    },
    /** The file leaves, and is in the port `long` seconds later. */
    launch(long) { if (!ctx) return; self.play('launch'); duck(0.45, long * 0.7); if (awake()) { self.play('arrive', { late: long }); } want('won', ctx.currentTime + long + 0.02, 0, 0.06); },
    lose(late = 0) { if (ctx) want('lost', ctx.currentTime + late, 0, 0.25); },
    play(name, { gain = 1, pan = 0, rate = 1, late = 0 } = {}) {
      if (!awake()) return; const wave = name === 'laser' ? 'laser' + (lately = (lately + 1) % 3) : name; if (!waves[wave]) return;
      if (!buffers[wave]) { buffers[wave] = ctx.createBuffer(1, waves[wave].length, RATE); buffers[wave].copyToChannel(waves[wave], 0); }
      const s = ctx.createBufferSource(), g = ctx.createGain(), p = ctx.createStereoPanner(); s.buffer = buffers[wave]; s.playbackRate.value = rate; g.gain.value = loud[name] * gain; p.pan.value = clamp(pan, -0.8, 0.8); s.connect(g).connect(p).connect(air); s.start(ctx.currentTime + late); self.last = s;
    },
    /** The headset comes off. */
    end() { wanted = null; if (!ctx) return; quiet(ctx.currentTime, 1.5); clearTimeout(sleep); sleep = setTimeout(() => { if (!wanted) ctx.suspend(); }, 3200); },
    /** While nobody's looking at the page, everything waits. */
    pause(away) { if (!ctx || !wanted || !on) return; if (away) ctx.suspend(); else ctx.resume(); },
    remove() { ctx?.close(); ctx = null; worn = -1; playing = wanted = null; },
    get state() { return { on, ready: !!file, ctx, playing: playing?.name ?? null, wanted, out, shift, waves, file, places }; },
  };
  return self;
}
