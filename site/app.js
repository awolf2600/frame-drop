// usb2frame's page, drawn live from start to end: drag the file onto the window, and the camera backs out of the Mac's
// screen and over the headset it's plugged into. There's no video. scene.js has the last scene's shaders and its model.
import { shaders, loadScene } from './scene.js';

const $ = id => document.getElementById(id);
const canvas = $('desktop'), handle = $('file'), hint = $('hint'), arrow = $('arrow'), ending = $('ending'), skip = $('skip');
const calm = matchMedia('(prefers-reduced-motion: reduce)');

// ---- The desktop, in the Mac's own pixels, from the top left ----
const W = 3024, H = 1964;
const win = { x: 1072, y: 440, w: 880, h: 1104 }, icon = { x: win.x + 380, y: win.y + 549, size: 120 };
const sprite = { w: 188, h: 174, x: 94, y: 56 };           // the file's picture, and where it's held
const bobFrames = 48, loopFrames = 90, calmFrames = 30, iconColumns = 12;  // the icon: bobbing, sending, and settling down

// ---- Times, in seconds, counted from the drop ----
const leave = 0.34, trip = 2.75;                            // the camera starts to back away, and how long that takes
const glow = [leave + 1.16, leave + 2.28];                  // the light runs through the cables, into the eyes
const woke = glow[1] + 0.09, wink = woke + 0.98, arrived = leave + trip;  // the light wakes the eyes, they close into a smile, and the camera is there
const links = leave + 2.6;
const homeward = trip / 2.4;                                 // on the way back, the same trip runs backward, this much faster
const starts = 0.25, done = glow[1] - 0.05;                 // the window is sending from the one to the other: 92.4 MB, as fast as the cable is

const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)), mix = (a, b, t) => a + (b - a) * t;
const smooth = (a, b, x) => { const t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); };
/** A file's address, with the mark index.html has for its newest version. */
const newest = name => import.meta.resolve?.('./' + name) ?? name;
const add = (a, b) => a.map((v, i) => v + b[i]), scale = (a, k) => a.map(v => v * k), dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
const minus = (a, b) => a.map((v, i) => v - b[i]), size = a => Math.hypot(...a);
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const unit = a => scale(a, 1 / size(a)), blend = (a, b, t) => a.map((v, i) => mix(v, b[i], t));

const state = {
  phase: 'waiting',                                          // waiting, dragging, returning, sent
  file: null, home: null, grip: { x: 0, y: 0 },
  over: false, hover: 0, hoverStart: 0, near: 0, sway: [0, 0], swayTo: [0, 0],
  dropped: 0, dropAt: null, returning: null, shown: true, from: null, late: 0, blink: 0,
  back: null, look: null,                                    // on the way back to the Mac's screen, and the eyes as they were last drawn
};
let scene = null;  // the headset, the desk and the laptop, once they have loaded

// ---- Camera ----
const tanHalf = 0.364;
let frame = {};
function arrange() {
  const aspect = innerWidth / innerHeight, tall = aspect < 1.1;
  state.tall = tall;
  state.home = tall ? { x: 1512, y: 1660 } : { x: 640, y: 1250 };
  if (tall) {
    // The window fills the width, and what shows above and below it stays on the Mac's screen.
    const half = Math.max(4.75 / aspect, Math.min(9.5, Math.max(7.7, 5.2 / aspect))), low = -Math.min(1.5, Math.max(0, 9.8 - half));
    frame = { wide: [0, low, 0], near: [0, low * 0.6, 0], from: half / tanHalf, to: Math.max(4.75 / aspect, half * 0.96) / tanHalf };
  } else {
    frame = { wide: [mix(-2.7, -2.2, clamp((aspect - 1.1) / 0.68)), -0.25, 0], near: [-0.7, -0.1, 0], from: clamp(37.5 / aspect, 17, 19.4), to: clamp(35.5 / aspect, 16.4, 16.9) };
  }
  if (state.phase === 'waiting' || state.back) state.file = { ...state.home };
}
/** In front of the Mac's screen. One unit is 100 of its pixels. */
function before() {
  const look = blend(frame.wide, frame.near, state.near), away = mix(frame.from, frame.to, state.near), k = away / 17;
  const at = add(look, [(-1.5 * mix(1, 0.4, state.near) + state.sway[0]) * k, (0.75 + state.sway[1]) * k, -away]);
  const f = unit(minus(look, at)), r = unit(cross([0, 1, 0], f)), u = cross(f, r);
  return { at, f, r, u, lens: [2 * tanHalf * innerWidth / innerHeight, 2 * tanHalf], focus: away };
}
/** Where the camera ends up. In a tall window it's farther back and more to the side, so the Mac is above the headset. */
function rest() {
  const aspect = innerWidth / innerHeight, k = smooth(1.5, 0.62, aspect);
  const wide = { at: [-10.96, 11.23, -36.17], f: [0.159, -0.1208, 0.98], across: Math.min(0.5956, 0.335 * Math.max(aspect, 1.55)) };
  const tall = { at: TALL.at, f: unit(minus(TALL.look, TALL.at)), across: TALL.across };
  const up = Math.max(mix(wide.across, tall.across, k) / aspect, k ? 0 : 0.335);
  return { at: blend(wide.at, tall.at, k), f: unit(blend(wide.f, tall.f, k)), up };
}
const TALL = { at: [-23, 17, -54], look: [2.0, 0.5, 4], across: 0.215 };
const swaying = t => smooth(arrived - 1.2, arrived + 0.4, t);
/** On the way from the one to the other. It turns one way only, evenly. On the way back, `t` runs backward, and `real` still doesn't. */
function away(t, real = t) {
  const { back } = state;
  const { at: p, f, u, reach } = state.from, end = rest(), x = clamp((t - leave) / trip), k = x * x * x * (x * (x * 6 - 15) + 10);
  const seen = add(p, scale(f, reach)), far = size(minus(seen, end.at)), along = (reach * (far / reach) ** k - reach) / (far - reach), over = Math.sin(along * Math.PI);
  const at = add(blend(p, end.at, along), [0, 2.6 * over * over, 0]), idle = (back ? back.idle * smooth(back.from - 1.2, back.from, t) : swaying(t)) * (calm.matches ? 0 : 1), phase = (real - arrived) / 6 * 2 * Math.PI;
  const sway = [(0.75 * Math.sin(phase) + state.sway[0] * 1.6) * idle, (0.22 * Math.cos(phase) + state.sway[1] * 0.9) * idle, 0];
  const forward = unit(minus(scale(unit(blend(f, end.f, k)), 40), sway)), r = unit(cross(blend(u, [0, 1, 0], k), forward));
  const up = 2 * mix(tanHalf, end.up, k), settled = smooth(0.55, 1, k);
  return { at: add(at, sway), f: forward, r, u: cross(forward, r), lens: [up * innerWidth / innerHeight, up], look: smooth(leave, leave + 0.9, t), wake: smooth(leave, leave + 1.1, t),
    focus: mix(size(minus(seen, at)), size(minus([0, 5, -4], at)), settled), blur: 0.085 * settled };
}
function toRoom(c) {
  const [o, x, y, z] = scene ? scene.mac : [[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]], turn = v => add(add(scale(x, v[0]), scale(y, v[1])), scale(z, v[2])), s = size(x);
  return { ...c, at: add(o, turn(c.at)), f: unit(turn(c.f)), r: unit(turn(c.r)), u: unit(turn(c.u)), look: 0, wake: 0, blur: 0, focus: c.focus * s, reach: size(minus(blend(frame.wide, frame.near, state.near), c.at)) * s };
}
function toDesktop(c, x, y) {
  const qx = (x / innerWidth - 0.5) * c.lens[0], qy = (0.5 - y / innerHeight) * c.lens[1];
  const d = add(c.f, add(scale(c.r, qx), scale(c.u, qy))), t = -c.at[2] / d[2];
  return { x: (c.at[0] + d[0] * t) * 100 + W / 2, y: H / 2 - (c.at[1] + d[1] * t) * 100 };
}
function toPage(c, x, y) {
  const p = minus([(x - W / 2) / 100, (H / 2 - y) / 100, 0], c.at), z = dot(p, c.f);
  return { x: (dot(p, c.r) / z / c.lens[0] + 0.5) * innerWidth, y: (0.5 - dot(p, c.u) / z / c.lens[1]) * innerHeight };
}

// ---- The headset's eyes ----
/** They're open as the camera comes around, close at `close`, and spring up into a smile: half width, bend, thickness, height, and how bright. */
function eyesAt(t, close = 0) {
  const open = [0.06, 0, 0.47, 1.18, 0.62], shut = [0.72, -0.06, 0.155, 0.60, 1], smile = [0.86, 0.56, 0.155, 1, 1], spring = close + 0.12;
  if (t >= 0) open[4] = mix(0.4, 1.1, smooth(glow[1] - 0.05, glow[1] + 0.05, t));
  if (t < spring) return blend(open, shut, smooth(close, close + 0.10, t));
  const s = t - spring, k = 1 - Math.exp(-s * 15) * (Math.cos(s * 24) + 0.4 * Math.sin(s * 24)), now = blend(shut, smile, smooth(0, 0.11, s));
  now[0] = mix(shut[0], smile[0], Math.min(1.06, k)); now[1] = mix(shut[1], smile[1], k); return now;
}
/** Every few seconds, it opens them for a moment, and smiles again. */
function eyes(t) {
  const none = [0, 0];
  if (calm.matches) return [eyesAt(9), none];
  if (t < woke) return [[0.03, 0, 0.08, 0.3, 0], none];  // asleep, until the file gets there
  if (t < arrived + 2.5) {
    const own = eyesAt(t, wink), s = t - woke, k = 1 - Math.exp(-s * 11) * (Math.cos(s * 25) + 0.44 * Math.sin(s * 25));  // they pop open, a little too far at first
    if (s < 0.6) { own[2] *= mix(0.12, 1, k); own[3] *= mix(0.45, 1, k); own[4] = 1.1 * smooth(0, 0.05, s) + 0.5 * Math.exp(-s * 7) * smooth(0, 0.05, s); } return [own, none];
  }
  if (!state.blink || t > state.blink + 1.6) state.blink = t + (state.blink ? 3 + Math.random() * 4 : 0.6);
  const s = t - state.blink; if (s < 0) return [eyesAt(9), none];
  if (s < 0.09) return [blend(eyesAt(9), eyesAt(0.11), smooth(0, 0.09, s)), none];
  if (s < 0.22) return [blend(eyesAt(0.11), eyesAt(-1), smooth(0.09, 0.22, s)), none];
  return [eyesAt(s, 0.75), none];
}

// ---- Petting it ----
// Not mentioned anywhere: rub the headset, and it squeezes its eyes shut, and then they turn into hearts. It leans into the hand, too.
const watching = [0.06, 0, 0.47, 1.18, 0.8], happy = [0.92, 0.66, 0.165, 1, 1.2], smiling = eyesAt(9);
const pet = { at: null, held: false, seen: -9, turned: -9, rub: 0, stroke: [0, 0], pull: 0, beat: 0, joy: false, quiet: 0, wary: false, since: 0, enjoyed: 0, mood: [0, 0, 1], face: null, speed: null, lean: [0, 0, 0], leanSpeed: [0, 0, 0] };
// About the shape of the headset: its front, its straps, and the pad at the back.
const lumps = [[[0, 4.6, 0.3], [8.7, 5.0, 4.7]], [[0, 4.6, 7], [8.8, 3.2, 9]], [[0, 4.4, 14], [5.6, 4.4, 4.2]]];
function ray(x, y) { const c = state.local; return unit(add(c.f, add(scale(c.r, (x / innerWidth - 0.5) * c.lens[0]), scale(c.u, (0.5 - y / innerHeight) * c.lens[1])))); }
/** Whether a place on the page is on the headset. `room` makes it bigger. */
function onHeadset(x, y, room = 1) {
  if (!state.local || !model) return false; const d = ray(x, y);
  return lumps.some(([middle, radius]) => { const o = minus(state.local.at, middle).map((v, i) => v / radius[i] / room), e = d.map((v, i) => v / radius[i] / room), b = dot(o, e); return b < 0 && b * b > dot(e, e) * (dot(o, o) - 1); });
}
const settled = () => state.phase === 'sent' && !state.back && performance.now() / 1000 - state.dropped - state.late > arrived + 0.15;
function stroke(e, down) {
  const now = performance.now() / 1000, x = e.clientX, y = e.clientY, was = pet.on && pet.at, on = settled() && onHeadset(x, y); pet.on = on;
  if (e.pointerType !== 'touch') canvas.style.cursor = on ? (e.buttons ? 'grabbing' : 'grab') : ''; pet.at = settled() ? [x, y] : null; pet.held = on && (e.pointerType === 'touch' || e.buttons > 0);
  if (!on) pet.wary = false;
  if (!on || now < pet.quiet) return;
  pet.seen = now; if (down && pet.wary) return; if (down) { pet.rub = Math.min(1, pet.rub + 0.6); pet.turned = now; return; }  // a pat
  if (!was) { pet.stroke = [0, 0]; return; }  // only what happens on the headset counts
  const wide = 17 / dot(minus(lumps[0][0], state.local.at), state.local.f) / state.local.lens[0] * innerWidth, move = [(x - was[0]) / wide, (y - was[1]) / wide], far = Math.hypot(...move);
  if (move[0] * pet.stroke[0] + move[1] * pet.stroke[1] < 0) pet.turned = now;  // rubbing goes back and forth, and passing by doesn't
  pet.stroke = pet.stroke.map((v, i) => v * 0.7 + move[i]); pet.rub = Math.min(1, pet.rub + far * (pet.wary ? 0.4 : 1.2)); pet.beat += far * 11; pet.pull += move[0];
}
let press = null, taps = [];
canvas.addEventListener('pointerdown', e => { press = settled() && onHeadset(e.clientX, e.clientY) ? { x: e.clientX, y: e.clientY, at: performance.now() } : null; if (!press) taps = []; });
canvas.addEventListener('pointerup', e => {
  const now = performance.now(); if (!press || now - press.at > 350 || Math.hypot(e.clientX - press.x, e.clientY - press.y) > 14) { taps = []; return; }
  taps = [...taps.filter(t => now - t < 900), now]; if (taps.length > 2) { taps = []; turnGravity(); }
});
canvas.addEventListener('pointerdown', e => { if (settled() && onHeadset(e.clientX, e.clientY)) canvas.setPointerCapture(e.pointerId); stroke(e, true); });
canvas.addEventListener('pointermove', e => { for (const one of e.getCoalescedEvents?.().length ? e.getCoalescedEvents() : [e]) stroke(one); });
for (const kind of ['pointerup', 'pointercancel', 'pointerleave']) canvas.addEventListener(kind, e => { pet.held = false; if (e.pointerType === 'touch' || kind === 'pointerleave') pet.at = null; else canvas.style.cursor = pet.at && onHeadset(...pet.at) ? 'grab' : ''; });

/** Moves values toward others like springs. */
function spring(values, speeds, to, fast, soft, step) { for (let n = Math.ceil(step / 0.004), h = step / n, i = 0; i < n; i++) for (let k = 0; k < to.length; k++) { speeds[k] += ((to[k] - values[k]) * fast * fast - speeds[k] * 2 * soft * fast) * h; values[k] += speeds[k] * h; } }
/** As the camera leaves, it closes its eyes and dozes off, until the next file wakes it. */
function dozing(now, step) {
  const { at, wait, look: [shape, gaze, mood = [0, 0, 1]] } = state.back, s = now - at - (wait ? falls[0].wait + falls[0].time : 0.12), k = smooth(0, 0.12, s), dim = 1 - smooth(0.34, 0.8, s);
  pet.lean = scale(pet.lean, Math.exp(-step * 9)); const lids = blend(shape, shut, k); lids[4] *= dim; lids[2] = mix(0.08, lids[2], dim);
  return [lids, scale(gaze, 1 - k), [mood[0] * (1 - k), mood[1] * (1 - k), mood[2]]];
}
/** The eyes for this moment: their shape, and where they look. */
function face(t, now, step) {
  if (state.back) return dozing(now, step);
  const own = eyes(t); if (t < arrived + 0.15 || !state.local) { Object.assign(pet, { face: null, lean: [0, 0, 0], leanSpeed: [0, 0, 0], mood: [0, 0, 1], enjoyed: 0 }); return own; }
  pet.rub *= Math.exp(-step / 0.9); pet.pull *= Math.exp(-step * 9);
  const on = pet.at && now > pet.quiet && onHeadset(...pet.at); if (on) pet.left = now;
  pet.joy = !space.on && (on || now - pet.left < 0.25) && (pet.held || now - pet.turned < 1.1) && pet.rub > (pet.joy ? 0.12 : 0.34);
  if (pet.joy) pet.wary = false;
  pet.enjoyed = pet.joy ? pet.enjoyed + step : Math.max(0, pet.enjoyed - step * 2.5);
  const feel = feeling(now), watch = feel || pet.joy || on && now - pet.seen < 4; if (watch) pet.since = now;
  if (watch && !pet.face) { pet.face = [...own[0], ...own[1]]; pet.speed = pet.face.map(() => 0); }
  let look = [0, 0], tip = [0, 0, 0], side = 0;
  if (on) {  // only while the hand is on it
    const d = ray(...pet.at), far = (-4 - state.local.at[2]) / d[2], x = state.local.at[0] + d[0] * far, y = state.local.at[1] + d[1] * far - scene.height + 1.83;
    look = [1.15 * Math.tanh(x / 4.5), y > 0 ? 0.95 * Math.tanh(y / 3.5) : 0.5 * Math.tanh(y / 2.5)]; side = Math.tanh(x / 4);
  }
  if (pet.joy) { look = [look[0] * 0.75, look[1] * 0.6 + (calm.matches ? 0 : 0.10 * Math.sin(pet.beat))]; if (!calm.matches) tip = [0.034 * side + clamp(pet.pull * 0.05, -0.03, 0.03), -0.012, 0.022]; }
  if (feel) { look = feel.look; tip = [0, 0, 0]; }
  spring(pet.lean, pet.leanSpeed, tip, 13, 0.42, step);
  const loving = !feel && pet.joy && pet.enjoyed > 1.1, thump = now * 1.7 % 1, ease = 1 - Math.exp(-step * 16);
  pet.mood[0] += ((feel ? feel.squeeze : pet.joy && !loving) ? 1 - pet.mood[0] : -pet.mood[0]) * ease; pet.mood[1] += ((loving ? 1 : 0) - pet.mood[1]) * ease;
  pet.mood[2] = calm.matches ? 1 : 1 + 0.13 * Math.exp(-thump * 7) + 0.08 * Math.exp(-((thump + 0.72) % 1) * 7);
  if (!pet.face) return own;
  spring(pet.face, pet.speed, [...(feel ? feel.shape : pet.joy ? happy : watch ? watching : smiling), ...look], feel && space.on ? 34 : 21, calm.matches ? 1 : 0.58, step); state.blink = t + 1.4;
  if (now - pet.since > 1.2) { pet.face = null; return [smiling, [0, 0]]; }  // back to what it does by itself
  const [w, bend, thick, high, light, gx, gy] = pet.face; return [[Math.max(0.03, w), bend, Math.max(0.08, thick), Math.max(0.3, high), light], [gx, gy], pet.mood];
}

// ---- Gravity ----
// Not mentioned anywhere either: three quick clicks or taps on the headset turn gravity off, and three more turn it back on.
// The headset is the first of the two things that float, and the Mac is the other. Each has a place and a tilt: x, y, z, and turns around those.
const pivots = [[0, 4.5, 5], [24.5, 5, 35]], down = [0, 0, 0, 0, 0, 0], split = [24.5, 33, Math.sin(0.30), Math.cos(0.30)];
const space = { on: false, at: null, sky: 0, slack: 0, below: 0, desk: 1, poses: [down, down], from: null, body: [], streak: null, landed: null }, gone = 6;
const amazed = [0.10, 0, 0.56, 1.2, 1.15], shut = [0.72, -0.06, 0.155, 0.60, 1];
const falls = [{ wait: 0.17, time: 0.21, bounce: 0.15 }, { wait: 0.19, time: 0.24, bounce: 0.07 }];
/** Where something drifts to, slowly and never quite the same. */
function drifting(i, s) {
  if (calm.matches) s = 0; const w = (speed, off) => Math.sin(s * speed + off);
  return i ? [0.7 + 0.4 * w(0.31, 1), 3.2 + 0.5 * w(0.45, 2), 0.5 + 0.3 * w(0.27, 0), -0.055 + 0.02 * w(0.38, 1), 0.03 + 0.02 * w(0.30, 3), -0.05 + 0.022 * w(0.41, 0)]
    : [0.3 * w(0.37, 0), 1.9 + 0.4 * w(0.62, 0), 0.25 * w(0.33, 1), 0.05 + 0.022 * w(0.50, 0), 0.025 * w(0.42, 2), 0.04 + 0.025 * w(0.55, 1)];
}
/** How high something still is, `s` seconds after gravity came back: it falls, and bounces twice. Below zero, it's in a bounce. */
function falling({ wait, time, bounce }, s) {
  s -= wait; if (s < 0) return 1; if (s < time) return 1 - (s / time) ** 2.4; s -= time;
  for (const high of [bounce, bounce * bounce]) { const long = 2 * time * Math.sqrt(high); if (s < long) return -4 * high * (s / long) * (1 - s / long) - 1e-6; s -= long; }
  return 0;
}
function showGravity() { document.body.classList.toggle('space', space.on); $('sky').ariaLabel = space.on ? 'Back to the desk' : 'Float in space'; }
$('sky').addEventListener('click', () => { if (model && state.local && !ride.goal && !ride.p) turnGravity(); });
function turnGravity() {
  if (calm.matches) dissolveNext = true; space.landed = space.on ? performance.now() / 1000 : null;
  // The mouse that dropped it is still on it, and that isn't petting. It takes a proper rub, or coming back to it.
  if (space.on) Object.assign(pet, { quiet: performance.now() / 1000 + (calm.matches ? 2.5 : 3.6), wary: true }); else pet.quiet = 0;
  Object.assign(space, { on: !space.on, at: performance.now() / 1000, from: { sky: space.sky, slack: space.slack, below: space.below, desk: space.desk, poses: space.poses } }); Object.assign(pet, { rub: 0, turned: -9, joy: false, enjoyed: 0 }); showGravity();
}
function gravityReset() { Object.assign(space, { on: false, at: null, sky: 0, slack: 0, below: 0, desk: 1, poses: [down, down], from: null, streak: null }); showGravity(); }
let dissolveNext = false;
/** Moves everything that floats. */
function float(now) {
  const { from } = space, s = calm.matches ? 99 : now - space.at;
  if (space.at !== null && space.on) {
    space.sky = mix(from.sky, 1, smooth(0.05, 0.85, s)); space.below = mix(from.below, gone, smooth(0, 1.1, s)); space.desk = from.desk * (1 - smooth(0.04, 0.62, s));  // the desk sinks a little as it fades
    space.poses = from.poses.map((p, i) => { const k = Math.max(0, s - 0.05 - i * 0.1), go = 1 - Math.exp(-2.3 * k) * (1 + 2.3 * k); if (!i) space.slack = mix(from.slack, 1, go); return blend(p, drifting(i, s), go); });
    if (!calm.matches && s > 4 && now > (space.streak?.next ?? 0)) {  // now and then, a shooting star
      const side = Math.random() < 0.5 ? -1 : 1, way = -0.35 - Math.random() * 0.5; space.streak = { began: now, next: now + 7 + Math.random() * 9, at: [-side * (0.15 + Math.random() * 0.5), 0.35 + Math.random() * 0.5], way: [side * Math.cos(way), Math.sin(way)] };
    }
  } else if (space.at !== null) {
    space.sky = from.sky * (1 - smooth(0, 0.40, s)); space.below = from.below * (1 - smooth(0, 0.26, s)); space.desk = mix(from.desk, 1, smooth(0, 0.30, s));  // the desk is there before they hit it
    const high = falls.map(f => falling(f, s));
    space.poses = from.poses.map((p, i) => { const h = high[i], up = Math.abs(h), k = h > 0 ? h : -Math.sqrt(up) * 0.45;  // it rocks as it bounces
      return p.map((v, n) => v * (n === 1 ? up : k)); });
    space.slack = from.slack * Math.abs(high[0]); if (!high[0] && !high[1] && s > 1) gravityReset();
  }
  ride.pose(); space.body = (ride.p > 0 ? ride.poses : space.poses).flatMap(([x, y, z, a, b, c], i) => {
    const [ca, sa, cb, sb, cc, sc] = [a, b, c].flatMap(v => [Math.cos(v), Math.sin(v)]), p = pivots[i];
    const turn = [[cc * cb, sc * cb, -sb], [cc * sb * sa - sc * ca, sc * sb * sa + cc * ca, cb * sa], [cc * sb * ca + sc * sa, sc * sb * ca - cc * sa, cb * ca]];
    return [...turn, minus(add(p, [x, y, z]), add(add(scale(turn[0], p[0]), scale(turn[1], p[1])), scale(turn[2], p[2])))];
  });
}
/** Turns a direction the way the headset (0) or the Mac (4) is turned, or puts a place where it has gone. */
const turned = (i, v) => add(add(scale(space.body[i], v[0]), scale(space.body[i + 1], v[1])), scale(space.body[i + 2], v[2])), moved = (i, p) => add(turned(i, p), space.body[i + 3]);
/** The camera, as the headset sees it. */
function fromHeadset(c) { const back = v => [0, 1, 2].map(k => dot(space.body[k], v)); return { ...c, at: back(minus(c.at, space.body[3])), f: back(c.f), r: back(c.r), u: back(c.u) }; }

// ---- Putting it on ----
// While it floats, there's a game to play: the headset turns its back, the camera goes in between its straps to the lenses, and what's in them fills the page. run.js has the game.
const ride = { targets: null, sound: null, p: 0, goal: 0, jump: null, full: false, lid: 0, mac: true, apart: [0, 0], poses: null, run: null, inside: null, loading: null, steps: [], wanted: false, warm: false,
  pose() {
    const { p } = this, k = clamp(p / 0.58), turn = k * k * k * (k * (k * 6 - 15) + 10), go = clamp((p - 0.18) / 0.36) ** 2; this.full = p >= 1; this.lid = settle(clamp(p / 0.27)); this.mac = p < 0.62; this.apart = p > 0 ? [1, smooth(0, 0.16, p)] : [0, 0]; this.turn = turn; if (!p) return;
    const [head, mac] = space.poses; this.poses = [add(head, [0, 0, 0, 0.24 * smooth(0, 0.5, p), -Math.PI * turn, 0]), add(mac, [95 * go, 2 * go, 30 * go, -0.26 * this.lid, 0.25 * go, -0.2 * go])];  // it turns to its right
  } };
const settle = x => x * x * x * (x * (x * 6 - 15) + 10);
/** The Mac's lid, from 0 (open) to 1 (shut): where its hinge is, how far it has turned, and what that does to a place or a direction on it. */
function closing(lid) {
  if (!scene || !lid) return { hinge: new Array(9).fill(0), shut: [1, 0, 0, 0], turn: v => v };
  const up = unit(scene.mac[2]), front = scale(unit(scene.mac[3]), -1), at = add(scene.mac[0], add(scale(up, -10.75), scale(front, -0.035))), a = lid * (Math.PI / 2 + Math.acos(up[1])), c = Math.cos(a), s = Math.sin(a), lift = 0.26 * lid;  // it comes to rest on the keys, not in them
  return { hinge: [...at, ...up, ...front], shut: [c, s, lift, lid], turn(p, place) {
    const l = place ? minus(p, at) : p, u = dot(l, up), v = dot(l, front), q = add(p, add(scale(up, u * c - v * s - u), scale(front, u * s + v * c - v))); return place ? add(q, [0, lift, 0]) : q;
  } };
}
/** The camera on its way into the headset. It comes in along the headset's own axis, over the battery. */
function inward(c) {
  const e = settle(ride.p), back = turned(0, [0, 0, 1]), last = moved(0, [0, 4.08, 3.0]), near = add(add(last, scale(back, 22)), [0, 4, 0]);
  const at = c.at.map((v, i) => (1 - e) ** 2 * v + 2 * e * (1 - e) * near[i] + e * e * last[i]), f = unit(blend(c.f, unit(minus(moved(0, [0, 4.08, -7]), at)), smooth(0, 0.5, ride.p))), r = unit(cross(blend(c.u, turned(0, [0, 1, 0]), e), f)); return { ...c, at, f, r, u: cross(f, r), focus: Math.max(4, size(minus(moved(0, [0, 4, -0.8]), at))), blur: c.blur * (1 - smooth(0.4, 0.8, ride.p)) };
}
/** Whether the camera still sees the front of the glass. */
const glassy = () => state.local.at[2] < 3;
/** The headset from behind, which the scene's own model leaves out. */
function drawInside(use) {
  const { inside } = ride, lit = smooth(0.34, 0.62, ride.p);
  use('inside', { low: inside.low, span: inside.span, body: space.body.flat(), turn: ride.turn, sag: 5.2 * smooth(0.12, 0.5, ride.p), dark: 1 - smooth(0.74, 0.90, ride.p), eyes: scale([0.10, 0.17, 0.34], lit) }); gl.bindVertexArray(inside.solid); gl.drawElements(gl.TRIANGLES, inside.indices, gl.UNSIGNED_INT, 0);
  // The back of the front glass, in black, so that nothing outside shows through the gaps around the lenses.
  if (state.local && !glassy()) {
    const body = space.body.flat(); use('lens', { low: scene.low, span: scene.span, body, merge: 0, plate: [0, 0, 0, 0], focus: 8 }); gl.bindVertexArray(model.glass); gl.drawElements(gl.TRIANGLES, scene.glass, gl.UNSIGNED_INT, 0);
    // And a plate behind each lens for the thin cracks: a little larger than the lens, then once more farther up and once farther down.
    gl.bindVertexArray(inside.lenses); for (const plate of [[0.14, 1, 0, 0], [0.15, 1, 0.6, 0.7], [0.2, 0.6, 0.5, -0.7]]) { use('lens', { low: inside.low, span: inside.span, body, merge: 0, plate, focus: 8 }); gl.drawArrays(gl.TRIANGLES, 0, inside.lens); }
  }
}
/** The game, where the lenses are. They slide together, like they do for whoever wears it. */
function drawThrough(use, h, focus) {
  if (ride.p < 0.2) return; const { inside } = ride; focus = -focus;  // which marks what's seen through a lens
  gl.enable(gl.STENCIL_TEST); gl.stencilFunc(gl.ALWAYS, 1, 1); gl.stencilOp(gl.KEEP, gl.KEEP, gl.REPLACE); use('lens', { low: inside.low, span: inside.span, body: space.body.flat(), merge: smooth(0.77, 0.95, ride.p), plate: [0, 0, 0, 0], focus }); gl.bindVertexArray(inside.lenses); gl.drawArrays(gl.TRIANGLES, 0, inside.lens);
  gl.clear(gl.DEPTH_BUFFER_BIT); gl.stencilFunc(gl.EQUAL, 1, 1); gl.stencilOp(gl.KEEP, gl.KEEP, gl.KEEP); ride.run.draw(use, bind, { bright: smooth(0.34, 0.66, ride.p), focus, px: h }); gl.disable(gl.STENCIL_TEST);
}
/** Where the lenses are in the picture, and how much they bend what's in them. That's only on the way there: it's over before they start to slide together. */
function lensing(c) {
  if (!(ride.p > 0.2) || ride.full) return { bend: 0 };
  const merge = smooth(0.77, 0.95, ride.p), wide = 2.75 * (1 + 0.75 * merge * merge), x = turned(0, [wide, 0, 0]), y = turned(0, [0, wide, 0]), one = side => {
    const d = minus(moved(0, [side * 3.54 * (1 - merge), 4.08, -0.71]), c.at), z = dot(d, c.f), at = [dot(d, c.r) / z / c.lens[0] + 0.5, dot(d, c.u) / z / c.lens[1] + 0.5];
    const [a, b, e, f] = [x, y].flatMap(v => [(dot(v, c.r) - dot(d, c.r) / z * dot(v, c.f)) / z / c.lens[0], (dot(v, c.u) - dot(d, c.u) / z * dot(v, c.f)) / z / c.lens[1]]), all = a * f - b * e || 1e-9; return [at, [f / all, -e / all, -b / all, a / all]];
  };
  const [[a, a_], [b, b_]] = [one(-1), one(1)]; return { bend: 0.42 * (1 - smooth(0.54, 0.74, ride.p)), lensA: a, lensA_: a_, lensB: b, lensB_: b_ };
}
/** Gets the game ready in small steps while the headset floats, so that nothing stops moving for it. */
function prepare() {
  ride.loading ??= Promise.all([import('./run.js'), import('./run.js').then(m => m.loadInside(newest('inside.bin.gz'))), import('./sound.js')]).then(([m, inside, { createSound }]) => {
    const sound = createSound(newest('assets/music.mp3'));
    const now = gl, buffer = (kind, data) => { const b = gl.createBuffer(); gl.bindBuffer(kind, b); gl.bufferData(kind, data, gl.STATIC_DRAW); };
    ride.steps = [...Object.entries(m.runShaders).map(([name, [v, f]]) => () => { programs[name] = program(v, f); }), () => {
      const solid = gl.createVertexArray(); gl.bindVertexArray(solid); buffer(gl.ARRAY_BUFFER, inside.places); gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 4, gl.UNSIGNED_SHORT, true, 0, 0);
      buffer(gl.ARRAY_BUFFER, inside.colors); for (let i = 0; i < 2; i++) { gl.enableVertexAttribArray(1 + i); gl.vertexAttribPointer(1 + i, 4, gl.UNSIGNED_INT_2_10_10_10_REV, true, 8, i * 4); } buffer(gl.ELEMENT_ARRAY_BUFFER, inside.order);
      const lenses = gl.createVertexArray(); gl.bindVertexArray(lenses); buffer(gl.ARRAY_BUFFER, inside.faces); gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 4, gl.UNSIGNED_SHORT, true, 0, 0); gl.bindVertexArray(null); ride.inside = { ...inside, solid, lenses };
    }, () => { const all = sprite.w + pad * 2, tall = sprite.h + pad * 2, x = sprite.w / 2 + pad, h = 124; ride.run = m.createRun({ gl, programs, file: () => textures.file, crop: [(x - h / 2) / all, pad / tall, (x + h / 2) / all, (pad + h) / tall], calm, leave: takeOff, sound }); ride.sound = sound; }, ...sound.steps(),
    // The first time something's drawn is slow, so all of it is now: once for the way in, and once for the game.
    () => rehearse(targets), () => rehearse(playTargets()), () => ride.run.begin()]; if (now !== gl) ride.steps = [];
  }).catch(error => { console.error(error); ride.loading = null; ride.wanted = false; document.body.classList.remove('playing'); });
}
function rehearse(to) {
  if (!to) return; ride.run.rehearse(); gl.bindFramebuffer(gl.FRAMEBUFFER, to.many); gl.viewport(0, 0, 4, 4); gl.activeTexture(gl.TEXTURE0 + 3); gl.bindTexture(gl.TEXTURE_CUBE_MAP, textures.milky); gl.enable(gl.DEPTH_TEST);
  if (to === targets) { gl.enable(gl.STENCIL_TEST); gl.stencilFunc(gl.ALWAYS, 1, 1); } ride.run.draw(using(state.view), bind, { focus: 30, px: 900 }); gl.disable(gl.STENCIL_TEST); gl.disable(gl.DEPTH_TEST);
  gl.bindFramebuffer(gl.READ_FRAMEBUFFER, to.many); gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, to.whole.frame); gl.blitFramebuffer(0, 0, to.w, to.h, 0, 0, to.w, to.h, gl.COLOR_BUFFER_BIT, gl.NEAREST); gl.bindFramebuffer(gl.FRAMEBUFFER, null);
}
function putOn() {
  if (!space.on || !model || ride.goal || ride.p > 0) return; prepare(); if (!ride.run || ride.steps.length || space.desk > 0.01) { ride.wanted = true; return; }
  ride.wanted = false; ride.goal = 1; ride.run.begin(); ride.run.show(true); ride.sound.wake(); ride.sound.fly(); if (calm.matches) { ride.jump = 1; dissolveNext = true; } document.body.classList.add('playing'); ending.inert = true;
}
function takeOff() { if (!ride.goal) return; ride.goal = 0; ride.run.show(false); if (calm.matches) { ride.jump = 0; dissolveNext = true; } }
/** Without the game, such as when the browser has lost its drawings. */
function rideReset() { ride.run?.remove(); Object.assign(ride, { targets: null, sound: null, p: 0, goal: 0, jump: null, full: false, run: null, inside: null, loading: null, steps: [], wanted: false }); document.body.classList.remove('playing'); ending.inert = !ending.classList.contains('shown'); ride.pose(); }
$('play').addEventListener('click', () => { ride.sound?.wake(); putOn(); });
function riding(step) {
  if (ride.steps.length) { const one = ride.steps.shift(); if (one() === true) ride.steps.unshift(one); }
  if (ride.wanted) { if (space.on) putOn(); else ride.wanted = false; }
  if (space.on && !ride.loading && performance.now() / 1000 - space.at > 1.6) prepare();
  if (ride.jump === null && ride.p !== ride.goal) ride.p = ride.goal ? Math.min(1, ride.p + step / 3.3) : Math.max(0, ride.p - step / 2.7);
  // The name and the links wait until it's off, and has nearly turned back.
  if (!ride.goal && ride.p < 0.13 && document.body.classList.contains('playing')) { document.body.classList.remove('playing'); ending.inert = false; $('play').focus({ preventScroll: true }); }
  if (ride.p > 0) { ride.run.step(step, ride.p >= 1 && ride.goal === 1); ride.sound.wear(ride.p); }
}
float(0);
/** Floating makes it half panic: its eyes stay wide open and dart around until it's back on the desk. Landing makes it squeeze them shut. */
const panic = { look: [0, 0], next: 0, blink: 0 };
function feeling(now) {
  if (ride.p > 0) return { shape: ride.p < 0.09 ? amazed : happy, look: ride.p < 0.09 ? [-1, 0.1] : [-0.5, 0] }; if (calm.matches && space.on) return { shape: amazed, look: [0, 0.1] };
  if (space.on ? space.at === null : space.landed === null) return null; const s = now - (space.on ? space.at : space.landed), hit = calm.matches ? 0 : falls[0].wait + falls[0].time;
  if (space.on) {
    if (s < 0.55) { panic.next = 0; panic.blink = now + 1.6; return { shape: amazed, look: [0.1, 0.55] }; }  // what's happening?
    if (now > panic.next) {
      const old = panic.look; do panic.look = [Math.random() * 2.3 - 1.15, Math.random() * 1.35 - 0.5]; while (Math.hypot(panic.look[0] - old[0], panic.look[1] - old[1]) < 0.7);
      panic.next = now + (Math.random() < 0.35 ? 0.13 + Math.random() * 0.1 : 0.28 + Math.random() * 0.5);
    }
    if (now > panic.blink + 0.1) panic.blink = now + (Math.random() < 0.3 ? 0.14 : 1 + Math.random() * 2);
    const [w, bend, thick, high, light] = amazed; return { shape: now > panic.blink ? shut : [w, bend, thick * (0.92 + 0.05 * Math.sin(now * 23)), high, light], look: [panic.look[0] + 0.035 * Math.sin(now * 41), panic.look[1] + 0.03 * Math.sin(now * 37)] };
  }
  return s < hit ? { shape: amazed, look: [0, -0.5] } : s < hit + 0.12 ? { shape: shut, look: [0, 0] } : s < bead() + 2.5 ? { shape: happy, look: [0, 0], squeeze: true } : null;
}

/** How long after gravity came back the bead of sweat shows. It keeps its eyes squeezed shut until that's gone. */
const bead = () => calm.matches ? 0 : falls[0].wait + falls[0].time + 0.42;
/** Back on the desk, a small bead of sweat: it gathers by its temple, runs down, and is gone. */
function sweat(now) {
  if (space.landed === null) return null;
  const s = now - space.landed - bead(); if (!(s > 0 && s < 2.5)) return null;
  const still = calm.matches, grow = still ? 1 : 1 - (1 - clamp(s / 0.5)) ** 3, run = still ? 0 : 2.4 * (s / 2.5) ** 1.5;
  return { spot: [-6.2, 7.0 - run, -3.8], tall: 0.68 * grow, clear: 1 - smooth(1.7, 2.5, s), stretch: 1 + (still ? 0 : 0.10 * smooth(0.2, 1.5, s)) };
}

// ---- Drawing ----
const vertexPiece = `#version 300 es
uniform vec4 place, part; out vec2 uv;
void main() { vec2 c = vec2(gl_VertexID & 1, gl_VertexID >> 1); uv = part.xy + c * part.zw;
  gl_Position = vec4((place.xy + c * place.zw) / vec2(${W}., ${H}.) * 2. - 1., 0, 1); }`;
const fragmentPiece = `#version 300 es
precision highp float; uniform sampler2D picture; uniform float alpha; in vec2 uv; out vec4 o;
void main() { vec4 c = texture(picture, uv); o = vec4(c.rgb, 1) * c.a * alpha; }`;

let gl, programs = {}, textures = {}, deskFrame, dirty = true, model = null, targets = null, warm = false;
function program(vertex, fragment) {
  const p = gl.createProgram();
  for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
    const s = gl.createShader(type); gl.shaderSource(s, source); gl.compileShader(s); gl.attachShader(p, s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS) && !gl.isContextLost()) throw new Error(gl.getShaderInfoLog(s));
  }
  gl.linkProgram(p);
  if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
  const at = {};
  for (let i = 0; i < gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS); i++) { const { name } = gl.getActiveUniform(p, i); at[name] = gl.getUniformLocation(p, name); }
  return { p, at };
}
function texture(source, w = source.width, h = source.height, levels = 1) {
  const t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, t);
  gl.texStorage2D(gl.TEXTURE_2D, levels, gl.SRGB8_ALPHA8, w, h);
  if (source.nodeName || source instanceof ImageBitmap) gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, gl.RGBA, gl.UNSIGNED_BYTE, source);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, levels > 1 ? gl.LINEAR_MIPMAP_LINEAR : gl.NEAREST);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, levels > 1 ? gl.LINEAR : gl.NEAREST);
  for (const side of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D, side, gl.CLAMP_TO_EDGE);
  return t;
}
function sheet(w, h) { const c = document.createElement('canvas'); c.width = w; c.height = h; return [c, c.getContext('2d')]; }

/** The wallpaper with the window on it, before anything happens. */
function drawBase(idle) {
  const [c, g] = sheet(W, H);
  const wash = g.createLinearGradient(0, 0, W, H); wash.addColorStop(0, 'rgb(13 18 51)'); wash.addColorStop(1, 'rgb(5 5 15)');
  g.fillStyle = wash; g.fillRect(0, 0, W, H);
  for (const [x, y, r, ink, a] of [[0.12, 0.90, 0.62, '41 51 191', 0.55], [0.92, 0.12, 0.55, '107 36 184', 0.5], [0.75, 0.95, 0.40, '13 115 179', 0.35]]) {
    const glow = g.createRadialGradient(x * W, y * H, 0, x * W, y * H, r * W);
    glow.addColorStop(0, `rgb(${ink} / ${a})`); glow.addColorStop(1, `rgb(${ink} / 0)`); g.fillStyle = glow; g.fillRect(0, 0, W, H);
  }
  const shape = new Path2D(); shape.roundRect(win.x, win.y, win.w, win.h, 32);
  g.save(); g.shadowColor = 'rgb(0 0 0 / .75)'; g.shadowBlur = 110; g.shadowOffsetY = 36; g.fillStyle = '#1f1f1f'; g.fill(shape); g.restore();
  g.save(); g.clip(shape); g.drawImage(idle, win.x, win.y); g.restore();
  g.strokeStyle = 'rgb(255 255 255 / .2)'; g.lineWidth = 1.5; g.stroke(shape);
  return c;
}
/** The file as it looks on the desktop, with room for its shadow while it's being dragged. */
const pad = 60;
function drawFile(picture, lifted) {
  const [c, g] = sheet(sprite.w + pad * 2, sprite.h + pad * 2);
  if (lifted) { g.shadowColor = 'rgb(0 0 0 / .5)'; g.shadowBlur = 30; g.shadowOffsetY = 14; }
  g.drawImage(picture, pad, pad); g.shadowColor = 'transparent'; g.drawImage(picture, pad, pad);
  return c;
}

// ---- The window while it sends ----
// These are pictures of the app's own window, taken while it sent a file. transfer.webp has its parts, one below the other:
// the smaller drop area, the list while it's getting ready, while it sends with the bar empty and full, and once it's sent, and then 20 steps of the numbers.
const top = 260, list = 620, tall = 220, rows = { ready: 352, empty: 572, full: 792, sent: 1012, numbers: 1232, end: 1552 }, bar = { x: 92, y: 750, w: 686, h: 16 };
/** How far the drop area has shrunk to make room for the list. */
const opened = t => clearing() ? 1 - glide(state.back.clear - 0.12, 0.6) : calm.matches ? 1 : glide(t - 0.05);
/** The app's own way of moving things in its window. */
const glide = (t, long = 0.3) => { const x = Math.max(0, t) / long * 2 * Math.PI, k = 1 - (1 + x) * Math.exp(-x); return k > 0.998 ? 1 : k; };
/** Clear Finished: as in the app, the list goes first, and the drop area grows into its place. It's calmer than there, since nobody has clicked anything. */
const clearing = () => state.back?.clear > 0;
const iconTop = t => Math.round(mix(icon.y - win.y, 316, opened(t)));
const portion = t => clamp((t - starts) / (done - starts));
/** The list of transfers. `put` copies part of the picture (x, y, width, height) to a place in the window. */
function drawList(put, t) {
  const all = y => put(8, y, win.w - 16, tall, 8, list), p = portion(t);
  if (t < starts) return all(rows.ready);
  if (p >= 1) return all(rows.sent);
  all(rows.empty);
  const w = Math.round(bar.w * p), y = rows.full + bar.y - list, n = Math.floor(p * 20);
  if (w > bar.h) { put(bar.x, y, w - 8, bar.h, bar.x, bar.y); put(bar.x + bar.w - 8, y, 8, bar.h, bar.x + w - 8, bar.y); }
  put(Math.floor(n / 10) * 440, rows.numbers + n % 10 * 32, 440, 32, 80, 784);
}
/** The part of the window that changes, on the same sheet as the pieces of the file. */
function drawWindow(g, t) {
  const k = opened(t), listed = clearing() ? 1 - smooth(0, 0.28, state.back.clear) : k, put = (x, y, w, h, a, b) => g.drawImage(transferPicture, x, y, w, h, a, b, w, h), dy = iconTop(t) + win.y - icon.y;
  g.save(); g.translate(win.x - spill.x, win.y - spill.y);
  g.fillStyle = '#1e1e1e'; g.fillRect(8, top, win.w - 16, 1088 - top);
  if (k === 1) put(8, 0, win.w - 16, rows.ready, 8, top);
  else {
    const h = mix(808, 340, k), box = new Path2D(), edge = new Path2D(); box.roundRect(32, 266, 816, h, 24); edge.roundRect(33, 267, 814, h - 2, 23);
    g.fillStyle = '#262626'; g.fill(box); g.strokeStyle = 'rgb(86 86 86)'; g.lineWidth = 2; g.setLineDash([12, 8]); g.stroke(edge);
  }
  if (listed > 0) {
    // The list's dark background leaves the edge of the drop area showing, but the numbers cover the ones under them.
    g.globalAlpha = listed; drawList((x, y, w, ...at) => { g.globalCompositeOperation = w > bar.w ? 'lighten' : 'source-over'; put(x, y, w, ...at); }, t);
    g.globalAlpha = 1; g.globalCompositeOperation = 'source-over';
  }
  if (k < 1) g.drawImage(idlePicture, 270, 676, 340, 124, 270, 676 + dy, 340, 124);
  if (clearing()) { g.globalAlpha = smooth(0.7, 0.95, state.back.clear); g.drawImage(idlePicture, 8, top, win.w - 16, 1088 - top, 8, top, win.w - 16, 1088 - top); g.globalAlpha = 1; }  // so that its dashes don't jump at the end
  g.restore();
}
/** Which picture of the icon shows. As in the app, the arrow joins the loop where it is, and once everything's sent, the loop plays out and a new arrow comes in. */
function iconFrame(since) {
  if (calm.matches) { state.quiet = done + 1; return 0; }
  const loop = loopFrames / 60, time = since + state.join * loop, end = Math.ceil((done + state.late + state.join * loop) / loop) * loop;
  state.quiet = end - state.join * loop + calmFrames / 60;
  return bobFrames + (time < end ? Math.floor(time % loop * 60) : loopFrames + Math.min(calmFrames - 1, Math.floor((time - end) * 60)));
}

// The dropped file breaks into pieces, which pour into the icon.
const spill = { x: win.x - 130, y: win.y - 130, w: win.w + 260, h: win.h + 260 };
let spillSheet, spillPen, crumbs, filePicture, idlePicture, transferPicture, iconPicture;
function breakApart() {
  crumbs = [];
  const columns = 9, rows = 8;
  for (let j = 0; j < rows; j++) for (let i = 0; i < columns; i++) {
    crumbs.push({ i, j, w: sprite.w / columns, h: sprite.h / rows, r1: Math.random(), r2: Math.random(), delay: 0.1 * j / rows + 0.1 * Math.random() });
  }
}
function drawSpill(t) {
  const g = spillPen, from = state.dropAt, goal = { x: icon.x + 60, y: win.y + iconTop(t) + 40 }, n = iconFrame(t); let moving = false;
  g.clearRect(0, 0, spill.w, spill.h); drawWindow(g, t); if (state.poured) return showSpill();
  g.drawImage(iconPicture, n % iconColumns * icon.size, Math.floor(n / iconColumns) * icon.size, icon.size, icon.size, icon.x - spill.x, win.y + iconTop(t) - spill.y, icon.size, icon.size);
  for (const c of crumbs) {
    const k = clamp((t - c.delay) / 0.42); if (k >= 1) continue; moving = true;
    const x0 = from.x - sprite.x + (c.i + 0.5) * c.w, y0 = from.y - sprite.y + (c.j + 0.5) * c.h, e = k * k * (2.4 - 1.4 * k), arc = Math.sin(k * Math.PI), size = 1 - 0.72 * e;
    const x = x0 + (goal.x - x0) * e + arc * (c.r2 - 0.5) * 150 - spill.x, y = y0 + (goal.y - y0) * e - arc * 40 * c.r1 - spill.y;
    g.drawImage(filePicture, c.i * c.w, c.j * c.h, c.w, c.h, x - c.w / 2 * size, y - c.h / 2 * size, c.w * size, c.h * size);
  }
  if (!moving) { g.clearRect(0, 0, spill.w, spill.h); drawWindow(g, 0.7); state.poured = true; }  // the window is all that's left, and what still changes is drawn over it
  showSpill();
}
function showSpill() { gl.bindTexture(gl.TEXTURE_2D, textures.spill); gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, gl.RGBA, gl.UNSIGNED_BYTE, spillSheet); }

function piece(picture, x, y, w, h, alpha = 1, part = [0, 0, 1, 1]) {
  const { at } = programs.piece;
  gl.bindTexture(gl.TEXTURE_2D, picture); gl.uniform4f(at.place, x, y, w, h); gl.uniform4f(at.part, ...part); gl.uniform1f(at.alpha, alpha);
  gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
}
/** What's on the Mac's keys, drawn on one sheet that lies over all of them. */
const board = { w: 26.9, h: 10, px: 76 };
function drawLetters(keys) {
  const [c, g] = sheet(Math.round(board.w * board.px), board.h * board.px), font = (n, w = 500) => { g.font = `${w} ${n * board.px}px -apple-system, "SF Pro Text", system-ui, sans-serif`; };
  const names = ['fn', '⌃|control', '⌥|option', '⌘|command', '', '⌘|command', '⌥|option', '◀', '▼', '▲', '▶', '<shift', ...'ZXCVBNM', '<,', '>.', '?/', '>shift', '<caps lock', ...'ASDFGHJKL', ':;', `"'`, '>return',
    '<tab', ...'QWERTYUIOP', '{[', '}]', '|\\', '~`', '!1', '@2', '#3', '$4', '%5', '^6', '&7', '*8', '(9', ')0', '_-', '+=', '>delete', '<esc', ...Array.from({ length: 12 }, (_, i) => `F${i + 1}`), ''];
  g.fillStyle = '#fff'; g.textBaseline = 'middle'; g.scale(1, 1);
  keys.forEach(([x, y, w, h], i) => {
    const name = names[i] ?? '', put = (text, dx, dy, n, align = 'center') => { font(n); g.textAlign = align; g.fillText(text, (x + dx + board.w / 2) * board.px, (board.h / 2 - y + dy) * board.px); };
    if (!name) return;
    const word = name.length > 3 || name === '<tab' || name === '<esc';
    if (name.includes('|') && name.length > 2) { const [sign, text] = name.split('|'); put(sign, w / 2 - 0.42, -0.32, 0.5); put(text, 0, 0.38, 0.33); }
    else if (word) put(name.slice(1), name[0] === '<' ? 0.2 - w / 2 : w / 2 - 0.2, 0.36, 0.42, name[0] === '<' ? 'left' : 'right');
    else if (name === 'fn') put(name, w / 2 - 0.22, 0.36, 0.42, 'right');
    else if (name[0] === 'F' && name.length > 1) put(name, 0, 0.34, 0.4);
    else if (name.length === 2) { put(name[0], 0, -0.33, 0.52); put(name[1], 0, 0.33, 0.56); }
    else put(name, 0, h < 1 ? 0.02 : 0.03, h < 1 ? 0.36 : 0.74);
  });
  return c;
}
/** Puts the desktop together at the Mac's full resolution. */
function drawDesktop(now, since, t) {
  const sent = since >= 0; if (sent && (!state.poured || clearing())) drawSpill(since);
  gl.bindVertexArray(null); gl.bindFramebuffer(gl.FRAMEBUFFER, deskFrame); gl.viewport(0, 0, W, H); gl.useProgram(programs.piece.p); gl.activeTexture(gl.TEXTURE0); gl.disable(gl.DEPTH_TEST);
  gl.disable(gl.BLEND); piece(textures.base, 0, 0, W, H);
  gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  if (state.hover > 0 && !sent) piece(textures.hover, win.x, win.y, win.w, win.h, state.hover);
  if (sent) piece(textures.spill, spill.x, spill.y, spill.w, spill.h);
  if (!sent || state.poured) {
    const n = sent ? iconFrame(since) : state.hover > 0 ? Math.floor((now - state.hoverStart) * 60) % bobFrames : 0, rows = (bobFrames + loopFrames + calmFrames) / iconColumns;
    piece(textures.icon, icon.x, sent ? win.y + iconTop(since) : icon.y, icon.size, icon.size, 1, [(n % iconColumns) / iconColumns, Math.floor(n / iconColumns) / rows, 1 / iconColumns, 1 / rows]);
  }
  if (sent && state.poured && !clearing()) drawList((x, y, w, h, a, b) => piece(textures.transfer, win.x + a, win.y + b, w, h, 1, [x / win.w, y / rows.end, w / win.w, h / rows.end]), t);
  if (state.shown || clearing()) piece(state.phase === 'waiting' || state.back ? textures.file : textures.lifted, Math.round(state.file.x - sprite.x - pad), Math.round(state.file.y - sprite.y - pad), sprite.w + pad * 2, sprite.h + pad * 2, state.back ? smooth(0.4, 0.9, state.back.clear) : 1);
  gl.disable(gl.BLEND); gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  gl.bindTexture(gl.TEXTURE_2D, textures.desk); gl.generateMipmap(gl.TEXTURE_2D);
}

/** The Milky Way, on the six sides of a cube. */
function drawMilky() {
  const wide = 384, cube = gl.createTexture(), frame = gl.createFramebuffer(); gl.bindTexture(gl.TEXTURE_CUBE_MAP, cube); gl.texStorage2D(gl.TEXTURE_CUBE_MAP, 1, gl.RGBA16F, wide, wide);
  for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_CUBE_MAP, k, v);
  const { p, at } = programs.milky; gl.useProgram(p); gl.uniform1f(at.wide, wide); gl.bindFramebuffer(gl.FRAMEBUFFER, frame); gl.viewport(0, 0, wide, wide); gl.disable(gl.DEPTH_TEST); gl.disable(gl.BLEND); gl.bindVertexArray(null);
  for (let i = 0; i < 6; i++) { gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_CUBE_MAP_POSITIVE_X + i, cube, 0); gl.uniform1f(at.side, i); gl.drawArrays(gl.TRIANGLES, 0, 3); }
  gl.bindFramebuffer(gl.FRAMEBUFFER, null); gl.deleteFramebuffer(frame); return cube;
}
/** The pictures that a frame is put together from: the scene itself, in more colors than a screen has, and smaller and smaller ones for the glare. `light` ones take half the memory, and can't tell how far away things are. */
function makeTargets(w, h, light) {
  const all = [];
  const target = (w, h) => {
    const picture = gl.createTexture(), frame = gl.createFramebuffer(); gl.bindTexture(gl.TEXTURE_2D, picture); gl.texStorage2D(gl.TEXTURE_2D, 1, light ? gl.R11F_G11F_B10F : gl.RGBA16F, w, h);
    for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
    gl.bindFramebuffer(gl.FRAMEBUFFER, frame); gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, picture, 0);
    const t = { picture, frame, w, h }; all.push(t); return t;
  };
  const whole = target(w, h), down = [], up = []; let a = w, b = h;
  for (let i = 0; i < 6; i++) { a = Math.max(2, a >> 1); b = Math.max(2, b >> 1); down.push(target(a, b)); up.push(target(a, b)); }
  const many = gl.createFramebuffer(), buffers = [gl.createRenderbuffer(), gl.createRenderbuffer()], colors = light ? gl.R11F_G11F_B10F : gl.RGBA16F, samples = Math.min((light ? pace.play : pace.size) > 1 ? 2 : 4, gl.getInternalformatParameter(gl.RENDERBUFFER, colors, gl.SAMPLES)?.[0] ?? 0);
  gl.bindFramebuffer(gl.FRAMEBUFFER, many);
  for (const [i, kind, place] of [[0, colors, gl.COLOR_ATTACHMENT0], light ? [1, gl.DEPTH_COMPONENT24, gl.DEPTH_ATTACHMENT] : [1, gl.DEPTH24_STENCIL8, gl.DEPTH_STENCIL_ATTACHMENT]]) {
    gl.bindRenderbuffer(gl.RENDERBUFFER, buffers[i]); gl.renderbufferStorageMultisample(gl.RENDERBUFFER, samples, kind, w, h); gl.framebufferRenderbuffer(gl.FRAMEBUFFER, place, gl.RENDERBUFFER, buffers[i]);
  }
  const made = { all, whole, down, up, many, buffers, w, h, depth: light ? gl.DEPTH_ATTACHMENT : gl.DEPTH_STENCIL_ATTACHMENT }, works = gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE; gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  if (!works) { dropTargets(made); return null; } return made;
}
function dropTargets(old) {
  if (!old) return; for (const t of old.all) { gl.deleteFramebuffer(t.frame); gl.deleteTexture(t.picture); }
  gl.deleteFramebuffer(old.many); for (const b of old.buffers) gl.deleteRenderbuffer(b);
}
function resize() {
  dropTargets(targets); targets = makeTargets(canvas.width, canvas.height); if (!targets) throw new Error('This browser cannot draw the scene');
}
/** On a phone, the game gets its own, smaller pictures: everything in it moves too fast to miss the rest. */
function playTargets() {
  if (!coarse()) return null; const k = Math.min(1, Math.sqrt(1.1e6 / (canvas.width * canvas.height))) * sizes[pace.play], w = Math.round(canvas.width * k), h = Math.round(canvas.height * k);
  if (ride.targets && (ride.targets.w !== w || ride.targets.h !== h)) { dropTargets(ride.targets); ride.targets = null; }
  return ride.targets ??= gl.getExtension('EXT_color_buffer_float') ? makeTargets(w, h, true) : null;
}
const coarse = () => matchMedia('(pointer: coarse)').matches;
/** Hands the model to the graphics card. */
function upload() {
  const buffer = (kind, data) => { const b = gl.createBuffer(); gl.bindBuffer(kind, b); gl.bufferData(kind, data, gl.STATIC_DRAW); return b; };
  const solid = gl.createVertexArray(); gl.bindVertexArray(solid); buffer(gl.ARRAY_BUFFER, scene.places); gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 4, gl.UNSIGNED_SHORT, true, 0, 0);
  buffer(gl.ARRAY_BUFFER, scene.colors); for (let i = 0; i < 5; i++) { gl.enableVertexAttribArray(1 + i); gl.vertexAttribPointer(1 + i, 4, gl.UNSIGNED_INT_2_10_10_10_REV, true, 20, i * 4); }
  buffer(gl.ELEMENT_ARRAY_BUFFER, scene.order);
  const glass = gl.createVertexArray(); gl.bindVertexArray(glass); buffer(gl.ARRAY_BUFFER, scene.glassPlaces); buffer(gl.ELEMENT_ARRAY_BUFFER, scene.glassOrder);
  for (let i = 0; i < 2; i++) { gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, 3, i ? gl.SHORT : gl.UNSIGNED_SHORT, true, 16, i * 8); }
  gl.bindVertexArray(null); const ground = gl.createTexture(), n = scene.desk.size; gl.bindTexture(gl.TEXTURE_2D_ARRAY, ground); gl.texStorage3D(gl.TEXTURE_2D_ARRAY, 1, gl.RGB10_A2, n, n, 6);
  gl.texSubImage3D(gl.TEXTURE_2D_ARRAY, 0, 0, 0, 0, n, n, 6, gl.RGBA, gl.UNSIGNED_INT_2_10_10_10_REV, scene.floor);
  for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D_ARRAY, k, v);
  const ink = texture(drawLetters(scene.keys), undefined, undefined, 8), fine = gl.getExtension('EXT_texture_filter_anisotropic'); gl.generateMipmap(gl.TEXTURE_2D);
  if (fine) gl.texParameterf(gl.TEXTURE_2D, fine.TEXTURE_MAX_ANISOTROPY_EXT, Math.min(8, gl.getParameter(fine.MAX_TEXTURE_MAX_ANISOTROPY_EXT)));
  model = { solid, glass, ground, ink }; warm = true;
}
/** Which of the four places with saved light the camera is between, and how far. */
function between(at) {
  const v = scene.views; let best = [1e9, 0];
  for (let i = 0; i < v.length - 1; i++) { const d = minus(v[i + 1], v[i]), k = clamp(dot(minus(at, v[i]), d) / dot(d, d)), far = size(minus(at, add(v[i], scale(d, k)))); if (far < best[0]) best = [far, i + k]; }
  const i = Math.min(v.length - 2, Math.floor(best[1])); return [i, i + 1, best[1] - i];
}
function using(c) {
  return (name, values) => {
    const { p, at } = programs[name]; gl.useProgram(p);
    for (const [key, v] of Object.entries({ at: c.at, r: c.r, u: c.u, f: c.f, lens: [c.lens[0] / 2, c.lens[1] / 2], ...values })) {
      const place = at[key] ?? at[key + '[0]']; if (place === undefined) continue; if (key === 'milky') { gl.uniform1i(place, v); continue; }
      if (typeof v === 'number') gl.uniform1f(place, v); else gl[at[key + '[0]'] ? 'uniform3fv' : `uniform${v.length}fv`](place, v);
    }
  };
}
const bind = (unit, kind, texture, name, sampler) => { gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(kind, texture); gl.uniform1i(programs[name].at[sampler], unit); };
function drawView(c, t, now, [shape, gaze, mood = [0, 0, 1]] = eyes(t)) {
  const { full, lid } = ride, seen = ride.mac, { whole, down, up, many, w, h, depth } = full && playTargets() || targets, use = using(c);
  if (ride.p > 0) ride.run?.ready();
  gl.bindFramebuffer(gl.FRAMEBUFFER, many); gl.viewport(0, 0, w, h); gl.enable(gl.DEPTH_TEST); gl.clearColor(0.0016 * c.wake, 0.0024 * c.wake, 0.0056 * c.wake, 300); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT | gl.STENCIL_BUFFER_BIT);
  const loose = t >= 0 && space.at !== null, away = [loose ? space.sky * (1 - smooth(0.74, 0.88, ride.p)) : 0, calm.matches ? 40 : now % 3600, loose ? space.slack || 1e-6 : 0], floats = { body: space.body.flat(), split, space: away, px: c.lens[1] / Math.min(innerHeight, h) * 0.72 }; gl.activeTexture(gl.TEXTURE0 + 3); gl.bindTexture(gl.TEXTURE_CUBE_MAP, textures.milky);
  const { hinge, shut, turn } = closing(lid), mac = (scene?.mac ?? [[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]]).map((v, i) => turn(v, !i)).map((v, i) => !loose ? v : i ? turned(4, v) : moved(4, v)).flat();
  if (full) ride.run.draw(use, bind, { focus: c.focus, px: h }); else {
  if (away[0] > 0) {
    const shot = space.streak, k = shot ? (now - shot.began) / 0.75 : 2, end = (n) => [0, 1].map(i => (shot.at[i] + shot.way[i] * n) * c.lens[1] / 2);
    gl.disable(gl.DEPTH_TEST); gl.bindVertexArray(null); use('sky', { ...floats, milky: 3, tall: state.tall ? 1 : 0, focus: c.focus, streak: k < 1 ? [...end(k * 0.8), ...end(Math.max(0, k * 0.8 - 0.35))] : [0, 0, 1, 1], flash: k < 1 ? Math.sin(k * Math.PI) : 0 }); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4); gl.enable(gl.DEPTH_TEST);
  }
  if (seen) { gl.bindVertexArray(null); use('display', { mac, half_: [W / 200, H / 200], more: 1 + (state.tall || innerWidth > innerHeight * 1.8 ? 0.1 * (1 - smooth(leave, leave + 0.5, t)) : 0), bright: mix(1, 1.5, c.wake) * (1 - smooth(0.72, 0.98, lid)) }); bind(0, gl.TEXTURE_2D, textures.desk, 'display', 'desk'); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4); }
  if (model && t >= 0) {
    const [a, b, k] = between(c.at), share = [0, 0, 0, 0]; share[a] = 1 - k; share[b] = k;
    const go = clamp((t - glow[0]) / (glow[1] - glow[0]), 0, 1.1) ** 1.7, bright = smooth(glow[0] - 0.08, glow[0] + 0.04, t) * (1 - smooth(glow[1], glow[1] + 0.12, t)), pulse = [go, calm.matches || state.back ? 0 : bright], line = scene.cable;
    let i = line.length - 1; while (i > 0 && line[i][3] > go) i--; const j = Math.min(line.length - 1, i + 1), n = clamp((go - line[i][3]) / ((line[j][3] - line[i][3]) || 1)), spot = blend(line[i], line[j], n).slice(0, 3);
    const lean = pet.lean, warp = [...scene.desk.middle, scene.desk.reach, scene.desk.bend], layer = [a, b, k];
    if (seen) { use('solid', { low: scene.low, span: scene.span, share, wake: c.wake, hinge, shut, apart: ride.apart, pulse, glow: spot, lean, ...floats }); gl.bindVertexArray(model.solid); gl.drawElements(gl.TRIANGLES, scene.indices, gl.UNSIGNED_INT, 0);
      if (lid) { gl.bindVertexArray(null); use('lid', { mac: [moved(4, turn(hinge.slice(0, 3), true)), turned(4, unit(scene.mac[1])), turned(4, turn(hinge.slice(3, 6))), turned(4, turn(hinge.slice(6)))].flat() }); gl.drawArrays(gl.TRIANGLES, 0, 36); } }
    if (ride.p > 0) drawInside(use);
    const list = key => scene.lights.flatMap(l => l[key]);
    if (!(ride.p > 0) || glassy()) { use('glass', { milky: 3, low: scene.low, span: scene.span, warp, shape: shape.slice(0, 4), layer, la: list('at'), lx: list('x'), ly: list('y'), lc: list('color'), wake: c.wake, bright: shape[4], height: scene.height, gaze, mood, lean, ...floats, from: (loose ? fromHeadset(c) : c).at });
    bind(1, gl.TEXTURE_2D_ARRAY, model.ground, 'glass', 'floor_'); gl.bindVertexArray(model.glass); gl.drawElements(gl.TRIANGLES, scene.glass, gl.UNSIGNED_INT, 0); }
    const below = loose ? space.below : 0, solid = loose ? space.desk : 1; if (solid > 0) {
    if (solid < 1) { gl.enable(gl.BLEND); gl.blendColor(0, 0, 0, solid); gl.blendFunc(gl.CONSTANT_ALPHA, gl.ONE_MINUS_CONSTANT_ALPHA); }
    use('desk', { below, bare: smooth(0.1, 4, below), warp, layer, wake: c.wake, tall: state.tall ? 1 : 0, love: mood[1], eyes: shape[4] * (1 + 0.5 * smooth(0.2, 0.45, shape[2])) * (1 - smooth(0, 5, below)), pulse, glow: spot }); bind(1, gl.TEXTURE_2D_ARRAY, model.ground, 'desk', 'floor_'); gl.bindVertexArray(null); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4); gl.disable(gl.BLEND);
    }
    gl.bindVertexArray(null);
    // Added to the keys under them, which keep their distance.
    if (seen) { use('letters', { board: scene.keyboard.map((v, i) => !loose ? v : i ? turned(4, v) : moved(4, v)).flat(), half_: [board.w / 2, board.h / 2], wake: c.wake * (1 - smooth(0.3, 0.8, lid)) }); bind(0, gl.TEXTURE_2D, model.ink, 'letters', 'ink');
    gl.enable(gl.BLEND); gl.blendFuncSeparate(gl.ONE, gl.ONE, gl.ZERO, gl.ONE); gl.depthMask(false); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    const drop = sweat(now);
    if (drop) { use('sweat', { ...drop, spot: loose ? moved(0, drop.spot) : drop.spot }); gl.disable(gl.DEPTH_TEST); gl.blendFuncSeparate(gl.ONE, gl.ONE_MINUS_SRC_ALPHA, gl.ZERO, gl.ONE); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4); gl.enable(gl.DEPTH_TEST); }
    gl.depthMask(true); gl.disable(gl.BLEND); }
    if (ride.p > 0) drawThrough(use, h, c.focus);
  }
  }
  gl.disable(gl.DEPTH_TEST); gl.invalidateFramebuffer(gl.FRAMEBUFFER, [depth]);  // a phone would save it otherwise
  gl.bindFramebuffer(gl.READ_FRAMEBUFFER, many); gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, whole.frame); gl.blitFramebuffer(0, 0, w, h, 0, 0, w, h, gl.COLOR_BUFFER_BIT, gl.NEAREST);
  gl.invalidateFramebuffer(gl.READ_FRAMEBUFFER, [gl.COLOR_ATTACHMENT0]);
  const fill = (name, target, pictures, values) => {
    gl.bindFramebuffer(gl.FRAMEBUFFER, target?.frame ?? null); gl.viewport(0, 0, target?.w ?? canvas.width, target?.h ?? canvas.height); use(name, values);
    Object.entries(pictures).forEach(([key, t], i) => bind(i, gl.TEXTURE_2D, t.picture, name, key)); gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
  down.forEach((d, i) => fill('shrink', d, { from: i ? down[i - 1] : whole }, { px: [1 / d.w, 1 / d.h] }));
  for (let i = down.length - 2; i >= 0; i--) fill('grow', up[i], { below: i === down.length - 2 ? down[i + 1] : up[i + 1], same: down[i] }, { px: [1 / up[i].w, 1 / up[i].h] });
  fill('finish', null, { scene: whole, bloom: up[0] }, { ...lensing(c), size: [canvas.width, canvas.height], seed: now * 60 % 61, look: c.look, blur: c.blur * (1 - 0.7 * away[0]) / c.lens[1] * h, focus: c.focus }); gl.activeTexture(gl.TEXTURE0);
}

// ---- Keeping up ----
// A slow machine gets a less sharp picture, down to one that it can move smoothly. And when hardly anything moves, it's drawn less often.
const sizes = [1, 0.8, 0.62, 0.48], pace = { size: 0, play: 0, usual: 16.7, gaps: [], wait: 30, falling: false, good: 0, tries: 0, full: false, busy: 0, drawn: 0, idle: 0, idles: [] };
for (const kind of ['pointermove', 'pointerdown', 'pointerup', 'pointercancel', 'keydown', 'dragover', 'drop']) addEventListener(kind, () => { pace.busy = performance.now() / 1000 + 1.2; }, { capture: true, passive: true });
/** Learns from how long the frames take, in milliseconds. */
function keepUp(gap) {
  if (pace.wait > 0 || gap > 1500) { pace.wait--; pace.gaps = []; return; }
  pace.gaps.push(gap);
  if (ride.targets && ride.full) {  // the game has pictures of its own, which never grow back while someone's flying
    if (pace.gaps.length < 24) return; const late = pace.gaps.filter(v => v > pace.usual * 1.35).length; pace.gaps = [];
    if (late > 7 && pace.play < sizes.length - 1) { pace.play++; pace.wait = 6; } return;
  } if (pace.gaps.length < 14) return;
  const typical = pace.gaps.sort((a, b) => a - b)[7], limit = Math.max(21, pace.usual * 1.35), now = pace.size; pace.gaps = [];
  if (typical > limit) {
    pace.good = 0; pace.size = Math.min(sizes.length - 1, now + (typical > limit * 2.2 ? 2 : 1)); pace.falling = pace.size !== now;
  } else {
    pace.falling = false; pace.good++;
    if (now && pace.tries < 3 && pace.good > 7) Object.assign(pace, { size: now - 1, good: 0, tries: pace.tries + 1 });  // maybe it was only busy for a moment
  }
  if (pace.size !== now) { pace.wait = 4; sharpen(); }
}
/** How long the picture may stay as it is, in seconds. */
function patience(now, t) {
  if (state.back) return 0;
  if (ride.p > 0 || ride.goal || ride.wanted || ride.steps.length) return 0;
  if (!model || !curtain.up || dirty || state.hold || dissolveNext || now < pace.busy || pace.falling || pace.size && pace.tries < 3) return 0;
  if (state.phase === 'waiting') return state.hover > 0 || state.near > 0.002 ? 0 : 0.5;
  if (state.phase !== 'sent' || t < arrived + 0.6 || now - state.dropped < state.quiet + 0.2 && !state.ended) return 0;
  if (space.at !== null && (!space.on || now - space.at < 3.2) || space.landed !== null && now - space.landed < 3.8 || space.streak && now - space.streak.began < 0.9) return 0;
  if (pet.joy || pet.enjoyed > 0 || pet.mood[0] > 0.01 || pet.mood[1] > 0.01 || pet.face && pet.speed.some(v => Math.abs(v) > 0.5) || pet.leanSpeed.some(v => Math.abs(v) > 0.004)) return 0;
  if (calm.matches) return 0.5;
  return !pet.face && t > state.blink - 0.05 && t < state.blink + 1.6 ? 0 : 0.026;  // it blinks now and then
}

// ---- Every frame ----
let last = 0;
function tick(ms) {
  requestAnimationFrame(tick);
  if (!gl || gl.isContextLost()) return;
  const now = state.hold ? state.hold.now : ms / 1000, wait = patience(now, state.phase === 'sent' ? now - state.dropped - state.late : -1);
  if (now < last) last = now - 1;
  if (now - last < wait) {
    // With nothing to draw, this shows how often the browser draws at all: some phones halve that to save power.
    if (pace.idle) pace.idles.push(ms - pace.idle); pace.idle = ms; pace.full = false;
    if (pace.idles.length > 7) { pace.usual = pace.idles.sort((a, b) => a - b)[2] > 28 ? 33.3 : 16.7; pace.idles = []; }
    return;
  }
  pace.idle = 0;
  if (!wait && pace.full) keepUp((now - last) * 1000); pace.full = !wait; pace.drawn++;
  const step = clamp(now - last, 0, 0.05); last = now;
  if (scene && !model) { upload(); pace.wait = 30; }
  if (!targets || targets.w !== canvas.width || targets.h !== canvas.height) resize();
  if (warm) { warm = false; state.from ??= toRoom(before()); for (const t of [1.8, 2.6]) drawView(away(t), t, now); Object.assign(space, { on: true, at: now - 0.35, landed: now - 1.9, from: { sky: 0, slack: 0, below: 0, desk: 1, poses: space.poses } }); float(now); drawView(away(3), 3, now); gravityReset(); space.landed = null; float(now); }  // the first time is slow, so it's now, out of sight
  if (state.back) goBack(now, step);
  const since = state.phase === 'sent' ? now - state.dropped : -1, still = calm.matches && since >= 0 && !state.ended;
  if (still && since > done + 0.45) { finish(); return; }
  // The camera waits for the scene to load, while the file finishes pouring in.
  if (since > leave - 0.02 + state.late && !model && !state.hold && !still && !state.ended) state.late = since - leave + 0.02;
  $('wait').hidden = !(since >= 0 && !model && state.late > 0.6);
  if (state.early && !model) return; state.early = false;  // it was skipped before the scene had loaded, so there's nothing to show until then
  const t = since - state.late;

  if (state.phase === 'returning') {
    const k = clamp((now - state.returning.at) / 0.38), e = 1 - (1 - k) ** 3;
    state.file = { x: mix(state.returning.x, state.home.x, e), y: mix(state.returning.y, state.home.y, e) }; dirty = true;
    if (k >= 1) { state.phase = 'waiting'; hint.classList.add('shown'); }
  }
  const lit = state.over && since < 0.05 ? 1 : 0;
  if (state.hover !== lit) { state.hover = clamp(state.hover + Math.sign(lit - state.hover) * step / 0.1); dirty = true; }
  state.sway = state.sway.map((v, i) => v + ((calm.matches ? 0 : state.swayTo[i]) - v) * (1 - Math.exp(-step * 3)));
  if (since < 0) {
    const toward = state.phase === 'dragging' && !calm.matches ? clamp(1 - (state.tall ? state.file.y - 1100 : win.x + 300 - state.file.x) / 900) : 0;
    state.near += (toward - state.near) * (1 - Math.exp(-step * 3.2));
  }
  const front = before();
  // The camera moves under the pointer, so keep the file in the hand that holds it.
  if (state.phase === 'dragging') { hold(front); dirty = true; }
  // From farther away, the Mac's screen is drawn half as often.
  const busy = since >= 0 && since < state.quiet; if (dirty || state.hover > 0 || busy && (t < 1.2 || (state.turn = !state.turn))) { drawDesktop(now, since, t); dirty = false; }
  if (state.busy && !busy) dirty = true; state.busy = busy;
  if (since < 0) follow(front); else if (!state.from || t < leave || state.back) state.from = toRoom(front);
  if (since < 0 || still && !state.ended) drawView(toRoom(front), -1, now); else {
    riding(step); const there = state.back?.t ?? t; state.view = away(there, t); float(now); if (ride.full) state.view = { ...state.view, blur: 0, focus: 30 }; else if (ride.p > 0) state.view = inward(state.view); state.local = fromHeadset(state.view); drawView(state.view, there, now, state.look = face(t, now, step));
    if (dissolveNext) { dissolveNext = false; dissolve(); if (ride.jump !== null) { ride.p = ride.jump; ride.jump = null; } }
  }
  if (since >= 0 && !still && t > links && model && !state.back) showEnding();
  if (!curtain.up) raise();
}
/** The canvas stays hidden until what's on it is right, and the graphics card is done with it. Otherwise some browsers show what was on it before. */
const curtain = { up: false, sync: null, frames: 0, words: 0 };
function raise() {
  curtain.sync ??= gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 0); gl.flush();
  if (gl.clientWaitSync(curtain.sync, 0, 0) === gl.TIMEOUT_EXPIRED || ++curtain.frames < 3) return;
  gl.deleteSync(curtain.sync); curtain.up = true; document.body.classList.add('drawn'); if (curtain.words) { clearTimeout(curtain.words); curtain.words = 0; showEnding(); }
}
function showEnding() { if (ending.classList.contains('shown')) return; ending.classList.add('shown'); ending.inert = false; document.body.classList.add('ended'); }
/** Lays a copy of what's just been drawn over the page, and fades it away. */
function dissolve() {
  const old = canvas.cloneNode(); old.id = 'old'; old.getContext('2d').drawImage(canvas, 0, 0); $('old')?.remove(); canvas.after(old);
  old.getBoundingClientRect(); old.classList.add('gone'); setTimeout(() => old.remove(), 900);
}
/** Goes straight to the ending: what's on the page now dissolves into it, and no camera moves. Skip does this, and so does a drop when less motion is wanted. */
function finish() {
  if (state.back || state.ended || ending.classList.contains('shown')) return;
  state.ended = true; clearInterval(state.timer); document.body.classList.remove('dragging', 'over'); hint.classList.remove('shown');
  if (state.phase !== 'sent') { state.dropAt = { ...state.file }; breakApart(); crumbs = []; }
  if (model) {
    // Drawn again first, since a picture on the page can only be copied right after it's drawn.
    drawView(state.view ?? toRoom(before()), state.view ? performance.now() / 1000 - state.dropped - state.late : -1, performance.now() / 1000);
    dissolve();
  } else { state.early = true; Object.assign(curtain, { up: false, sync: null, frames: 0 }); document.body.classList.remove('drawn'); }
  Object.assign(state, { phase: 'sent', shown: false, over: false, hover: 0, auto: undefined, late: 0, blink: 0, poured: false, quiet: 9, join: 0.375, dropped: performance.now() / 1000 - arrived - 2 }); state.from ??= toRoom(before()); dirty = true;
  document.body.classList.add('sent'); const wasHere = document.activeElement === skip;
  if (!gl && !model) { curtain.words = setTimeout(() => { curtain.words = 0; showEnding(); }, 900); return; }  // on a new visit, the words come in with the scene, unless that takes long
  showEnding(); if (wasHere) ending.querySelector('a').focus({ preventScroll: true });
}
skip.addEventListener('click', finish);
addEventListener('keydown', e => { if (e.key === 'Escape' && gl && state.phase !== 'dragging') finish(); });
/** Keeps the button and the hint over the file that's drawn on the desktop. */
function follow(c) {
  const f = state.file, p = toPage(c, f.x - sprite.x, f.y - sprite.y - 6), q = toPage(c, f.x + sprite.x, f.y - sprite.y + sprite.h);
  handle.style.transform = `translate(${p.x}px, ${p.y}px)`; handle.style.width = q.x - p.x + 'px'; handle.style.height = q.y - p.y + 'px';
  const x = clamp((p.x + q.x) / 2 - hint.offsetWidth / 2, 10, innerWidth - hint.offsetWidth - 10);
  hint.style.transform = `translate(${x}px, ${state.tall ? q.y + 10 : p.y - hint.offsetHeight - 12}px)`;
  if (state.phase === 'waiting') point(c);
}
/** Draws the arrow from the file to the window. */
function point(c) {
  const at = (x, y) => { const p = toPage(c, x, y); return [p.x, p.y]; }, f = state.file, k = clamp(Math.min(innerWidth / 900, innerHeight / 700), 0.72, 1.25);
  const [from, by, to] = state.tall ? [at(f.x, f.y - 84), at(f.x + 46, f.y - 230), at(icon.x + 60, icon.y + 300)] : [at(f.x + 128, f.y - 6), at(f.x + 440, f.y - 30), at(icon.x - 64, icon.y + 96)];
  const way = Math.atan2(to[1] - by[1], to[0] - by[0]) * 180 / Math.PI, round = v => v.map(n => n.toFixed(1));
  arrow.style.setProperty('--size', k); $('dots').setAttribute('d', `M${round(from)} Q${round(by)} ${round(to)}`);
  $('tip').setAttribute('transform', `translate(${round(to)}) rotate(${way.toFixed(1)}) scale(${k})`);
  const fade = $('fade'); [['x1', from[0]], ['y1', from[1]], ['x2', to[0]], ['y2', to[1]]].forEach(([key, v]) => fade.setAttribute(key, v.toFixed(1)));
}

// ---- Dragging ----
const pointer = { x: 0, y: 0 };
const isOver = p => p.x > win.x && p.x < win.x + win.w && p.y > win.y && p.y < win.y + win.h;
function setOver(over) {
  if (over && !state.over) state.hoverStart = performance.now() / 1000;
  if (over !== state.over) dirty = true;
  state.over = over; document.body.classList.toggle('over', over);
}
function hold(c) {
  const p = state.auto ?? toDesktop(c, pointer.x, pointer.y);
  state.file = { x: p.x + state.grip.x, y: p.y + state.grip.y }; setOver(isOver(p));
}
handle.addEventListener('pointerdown', e => {
  if (e.button || state.phase !== 'waiting') return;
  handle.setPointerCapture(e.pointerId); pointer.x = e.clientX; pointer.y = e.clientY;
  const p = toDesktop(before(), pointer.x, pointer.y);
  state.grip = { x: state.file.x - p.x, y: state.file.y - p.y }; state.phase = 'dragging'; state.auto = undefined; dirty = true;
  document.body.classList.add('dragging'); hint.classList.remove('shown');
});
addEventListener('pointermove', e => {
  state.swayTo = [(e.clientX / innerWidth - 0.5) * 0.9, (0.5 - e.clientY / innerHeight) * 0.6];
  if (state.phase === 'dragging' && !state.auto) { pointer.x = e.clientX; pointer.y = e.clientY; }
});
handle.addEventListener('pointerup', e => {
  if (state.phase !== 'dragging' || state.auto) return;
  pointer.x = e.clientX; pointer.y = e.clientY; hold(before()); release();
});
handle.addEventListener('pointercancel', () => { if (state.phase === 'dragging' && !state.auto) { setOver(false); release(); } });
function release() {
  document.body.classList.remove('dragging');
  if (state.over) return drop(state.file);
  state.phase = 'returning'; state.returning = { ...state.file, at: performance.now() / 1000 };
}
// Return, Space or a double-click drags it over by itself.
handle.addEventListener('click', e => { if (e.detail === 0) carry(); });
handle.addEventListener('dblclick', carry);
function carry() {
  if (state.phase !== 'waiting' && state.phase !== 'returning') return;
  hint.classList.remove('shown');
  const from = { ...state.file }, to = { x: win.x + 470, y: win.y + 800 }, began = performance.now();
  state.phase = 'dragging'; state.grip = { x: 0, y: 0 }; state.auto = from; dirty = true;
  const timer = state.timer = setInterval(() => {
    const k = clamp((performance.now() - began) / 900), e = k * k * k * (k * (k * 6 - 15) + 10), arc = Math.sin(e * Math.PI) * 120;
    state.auto = { x: mix(from.x, to.x, e), y: mix(from.y, to.y, e) - (state.tall ? 0 : arc) };
    if (k >= 1) { clearInterval(timer); setTimeout(() => { state.file = to; setOver(true); state.auto = undefined; release(); }, 250); }
  }, 8);
}
// A real file from the visitor's own computer works too. It's never opened.
addEventListener('dragover', e => {
  e.preventDefault(); if (!gl || state.phase !== 'waiting') return;
  setOver(isOver(toDesktop(before(), e.clientX, e.clientY))); e.dataTransfer.dropEffect = state.over ? 'copy' : 'none';
});
addEventListener('dragleave', e => { if (!e.relatedTarget && state.phase === 'waiting') setOver(false); });
addEventListener('drop', e => {
  e.preventDefault(); if (!gl || state.phase !== 'waiting' || !state.over) return;
  const p = toDesktop(before(), e.clientX, e.clientY);
  drop({ x: clamp(p.x, win.x, win.x + win.w), y: clamp(p.y, win.y, win.y + win.h) });
});

function drop(at) {
  try { localStorage.setItem('usb2frame', 'sent'); } catch {}  // so that the next visit starts at the end
  state.dropAt = { ...at }; state.dropped = performance.now() / 1000; state.phase = 'sent'; state.shown = false; state.from = null; state.late = 0; state.blink = 0; state.poured = false; state.quiet = 9; dirty = true;
  const bob = state.hover > 0 ? (1 - Math.cos(2 * Math.PI * (performance.now() / 1000 - state.hoverStart) / 0.8)) / 2 : 0; state.join = mix(0.375, 0.328, bob);  // how far along the loop its arrow is as high as this one
  breakApart(); if (calm.matches) crumbs = []; document.body.classList.add('sent');
}
// ---- Back to the start ----
$('again').addEventListener('click', () => {
  if (state.back || !ending.classList.contains('shown')) return; const now = performance.now() / 1000, t = now - state.dropped - state.late;
  ending.classList.remove('shown'); ending.inert = true; ride.wanted = false; Object.assign(pet, { at: null, held: false, on: false, rub: 0, joy: false, face: null }); canvas.style.cursor = '';
  if (!model || !state.view) return startOver();
  // With less motion, what's on the page dissolves into the start instead.
  if (calm.matches) { drawView(state.view, t, now, state.look); dissolve(); return startOver(); }
  const floats = space.on; if (floats) turnGravity(); space.landed = null;  // it's back on the desk first
  Object.assign(state, { near: 0, hover: 0, file: { ...state.home }, back: { at: now, wait: floats ? 0.25 : 0, from: Math.min(t, arrived), t: Math.min(t, arrived), idle: swaying(t), clear: 0, look: state.look } });
});
/** The camera goes back the way it came. The app's list is cleared as soon as the Mac is in view, so that the file is ready to be dragged by the time the camera gets there. */
function goBack(now, step) {
  const { back } = state; back.t = Math.max(leave, back.from - Math.max(0, now - back.at - back.wait) * homeward);
  if (back.clear < 1 && back.t < leave + 1.83) { back.clear += step; dirty = true; }
  if (back.t === leave && back.clear >= 1) startOver();
}
function startOver() {
  Object.assign(state, { phase: 'waiting', back: null, over: false, hover: 0, near: 0, shown: true, auto: undefined, from: null, view: null, ended: false, early: false, local: null }); Object.assign(ride, { p: 0, goal: 0, wanted: false }); gravityReset(); space.landed = null; arrange(); dirty = true;
  document.body.classList.remove('sent', 'over', 'dragging', 'ended'); setTimeout(() => { if (state.phase === 'waiting') hint.classList.add('shown'); }, 100); handle.focus({ preventScroll: true });
}

// ---- Start ----
/** Sharp, but never so many pixels that it stutters. */
function sharpen() {
  const k = Math.min(devicePixelRatio || 1, Math.sqrt((coarse() ? 1.7e6 : 3.2e6) / (innerWidth * innerHeight))) * sizes[pace.size];
  canvas.width = Math.round(innerWidth * k); canvas.height = Math.round(innerHeight * k);
}
function fit() {
  sharpen(); arrange(); document.body.classList.toggle('tall', innerWidth / innerHeight < 1.1); dirty = true;
}
async function picture(name) { const i = new Image(); i.src = `assets/${name}.webp`; await i.decode(); return i; }
async function setUp() {
  const [idle, hover, icons, file, transfer] = await Promise.all(['idle', 'hover', 'icon-motion', 'sprite-file', 'transfer'].map(picture));
  filePicture = file; idlePicture = idle; iconPicture = icons; transferPicture = transfer; [spillSheet, spillPen] = sheet(spill.w, spill.h);
  const build = () => {
    gl = canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false, powerPreference: 'high-performance' });
    if (!gl) throw new Error('No WebGL 2');
    gl.getExtension('EXT_color_buffer_float') ?? gl.getExtension('EXT_color_buffer_half_float'); gl.getExtension('OES_texture_float_linear');
    rideReset(); targets = model = null; programs = { piece: program(vertexPiece, fragmentPiece) }; for (const [name, [v, f]] of Object.entries(shaders)) programs[name] = program(v, f);
    const [shaped, pen] = sheet(win.w, win.h); pen.roundRect(0, 0, win.w, win.h, 32); pen.clip(); pen.drawImage(hover, 0, 0);
    textures = { base: texture(drawBase(idle)), hover: texture(shaped), icon: texture(icons), transfer: texture(transfer), file: texture(drawFile(file, false)), lifted: texture(drawFile(file, true)),
      spill: texture(spillSheet), desk: texture({}, W, H, 12), milky: drawMilky() };
    deskFrame = gl.createFramebuffer(); gl.bindFramebuffer(gl.FRAMEBUFFER, deskFrame);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, textures.desk, 0); resize(); dirty = true;
  };
  build();
  canvas.addEventListener('webglcontextlost', e => e.preventDefault()); canvas.addEventListener('webglcontextrestored', build);
  requestAnimationFrame(t => { last = t / 1000; tick(t); }); setTimeout(() => { if (state.phase === 'waiting') hint.classList.add('shown'); }, 700);
}
let been = false; try { been = localStorage.getItem('usb2frame') === 'sent'; } catch {}
fit(); addEventListener('resize', fit); if (been) finish();  // whoever has already sent the file goes straight to the desk; the restart button brings the start back
if (location.hash === '#test') window.test = { ride, putOn, takeOff, pace, state, drop, finish, pet, space, turnGravity, onHeadset, TALL, window: () => { const p = new Uint8Array(win.w * win.h * 4); gl.bindFramebuffer(gl.FRAMEBUFFER, deskFrame); gl.readPixels(win.x, win.y, win.w, win.h, gl.RGBA, gl.UNSIGNED_BYTE, p); gl.bindFramebuffer(gl.FRAMEBUFFER, null); let t = ''; for (let i = 0; i < p.length; i += 32768) t += String.fromCharCode(...p.subarray(i, i + 32768)); return btoa(t); }, shown: () => ({ model: !!model, scene: !!scene }) };
// With #speed at the end of the address, it shows how smoothly it runs. That's for phones, which have nothing else to show it.
if (location.hash === '#speed') {
  const box = document.body.appendChild(document.createElement('p')); box.id = 'speed'; let gaps = [], old = 0, worst = 0;
  const watch = ms => { requestAnimationFrame(watch); if (old) { gaps.push(ms - old); worst = Math.max(worst, ms - old); } old = ms; if (gaps.length < 60) return; const all = gaps.reduce((a, b) => a + b), late = gaps.filter(v => v > 25).length, t = ride.full && ride.targets || targets;
    box.textContent = `${Math.round(60000 / all)} per second · ${late} of 60 late · longest ${Math.round(worst)} ms · ${t?.w}×${t?.h}`; gaps = []; worst = 0; }; requestAnimationFrame(watch);
}
// If it can't be drawn here, the name and the links are still there.
const plain = error => { console.error(error); gl = null; clearTimeout(curtain.words); document.body.classList.add('basic', 'sent'); ending.classList.add('shown'); ending.inert = false; };
loadScene(newest('scene.bin.gz')).then(s => { scene = s; }).catch(plain); setUp().catch(plain);
