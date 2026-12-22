// A little game for whoever puts the headset on: fly a file down a long trench, and fire it into a port at the end.
// It's only fetched once the headset floats. app.js moves the camera into the headset and out again, and calls step and draw.
import { head, project, stars, unpacked } from './scene.js';

const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)), mix = (a, b, t) => a + (b - a) * t, smooth = (a, b, x) => { const t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); };
const add = (a, b) => a.map((v, i) => v + b[i]), scale = (a, k) => a.map(v => v * k), dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2], minus = (a, b) => a.map((v, i) => v - b[i]), size = a => Math.hypot(...a);
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]], unit = a => scale(a, 1 / (size(a) || 1));
/** Numbers that look random, and are the same every time. */
const dice = seed => () => { seed = seed + 0x6d2b79f5 | 0; let t = Math.imul(seed ^ seed >>> 15, 1 | seed); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };

// ---- The trench, which runs along z. Its floor is at 0 and its rims are at `tall`. ----
const wide = 9, tall = 14, long = 48, ahead = 9, end = long * 61, port = { y: 6.8, w: 9.6, h: 3.7 };
const pace = 62, behind = 14, shields = 5, total = 1.5;  // `total` is in GB: what USB 2 moves during the flight, at the 39 MB/s that usb2frame reached in testing
const blue = [0.16, 0.42, 1], amber = [1, 0.50, 0.10], pale = [0.62, 0.82, 1];

// ---- Shaders ----
const light = `
uniform vec3 lamps[8]; uniform float clock, bright, focus, charge;
const vec3 sun = vec3(-.780, .330, -.532);
float open(vec3 p) { return p.y > 13.98 ? 1. : smoothstep(13.5, 14.6, p.y + (p.x + 9.) * .423); }  // out of the left wall's shadow
vec3 lit(vec3 p, vec3 n, vec3 color, float rough, float metal, float sunny) {
  vec3 v = normalize(at - p), h = normalize(v + sun); float nl = max(dot(n, sun), 0.), nh = max(dot(n, h), 0.), lh = max(dot(sun, h), .1), a = rough * rough, q = nh * nh * (a * a - 1.) + 1.;
  vec3 shine = mix(vec3(.04), color, metal), base = color * (1. - metal), key = vec3(2.2, 1.75, 1.25) * sunny * nl;
  float deep = mix(.30, 1., smoothstep(-2., 15., p.y));
  vec3 fill = (mix(vec3(.075, .07, .085), vec3(.20, .27, .46), n.y * .5 + .5) + vec3(.34, .24, .14) * max(n.x, 0.) * smoothstep(1., 12., p.y)) * deep;
  vec3 r = reflect(-v, n), seen = mix(vec3(.05, .055, .08), vec3(.16, .24, .46), smoothstep(-.2, .5, r.y)) + vec3(1.3, .95, .6) * pow(max(dot(r, sun), 0.), 14.) * sunny;
  float edge = pow(1. - max(dot(n, v), 0.), 5.);
  vec3 c = base * (key + fill) + shine * key * min(a * a / (12.57 * q * q * lh * lh * (rough * 4. + 2.)), 8.) + seen * (shine + edge * .25 * (1. - rough)) * mix(.5, 1., metal) * deep;
  for (int i = 0; i < 4; i++) { vec3 d = lamps[i * 2] - p; float k = dot(d, d); c += (base + shine * .3) * lamps[i * 2 + 1] * (max(dot(n, d) / sqrt(k + .01), 0.) * .8 + .2) / (1. + k * .06); }
  return c;
}
vec3 fog(vec3 c, vec3 p) { vec3 d = p - at; float k = length(d); return mix(vec3(.013, .021, .050) + vec3(.05, .11, .26) * pow(max(d.z / k, 0.), 90.) * (.5 + charge), c, exp(-pow(k / 215., 1.7))); }`;
const dust = `float dice(vec3 p) { p = fract(p * vec3(.1031, .1030, .0973)); p += dot(p, p.yzx + 33.33); return fract((p.x + p.y) * p.z); }`;

export const runShaders = {
  // Everything that's a box: walls, what's on them, and what's in the way.
  runBlocks: [`${head}${project}
layout(location = 0) in vec4 middle; layout(location = 1) in vec4 half_; layout(location = 2) in vec4 tint; out vec3 p, q; flat out vec3 n, reach; flat out vec4 paint; flat out vec2 kind;
const vec2 corner[6] = vec2[6](vec2(-1, -1), vec2(1, -1), vec2(1, 1), vec2(-1, -1), vec2(1, 1), vec2(-1, 1));
void main() {
  int face = gl_VertexID / 6, a = face >> 1; vec2 k = corner[gl_VertexID % 6]; n = vec3(0); n[a] = float(face & 1) * 2. - 1.; vec3 s = n; s[(a + 1) % 3] = k.x; s[(a + 2) % 3] = k.y;
  reach = half_.xyz; q = s * reach; p = middle.xyz + q; paint = tint; kind = vec2(half_.w, middle.w);
  gl_Position = dot(n, at - (middle.xyz + n * reach)) <= 0. ? vec4(0, 0, 2, 1) : project(p);  // faces that look away
}`, `${head}uniform vec3 at;${light}${dust}
in vec3 p, q; flat in vec3 n, reach; flat in vec4 paint; flat in vec2 kind; out vec4 o;
float seam(float f, float wide, float px) { return (1. - smoothstep(wide, wide + px, min(f, 1. - f))) * min(1., wide * 2. / px); }
void main() {
  vec3 c; float k = kind.x;
  if (k > 1.5 && k < 2.5) {  // a light, with pulses that run ahead to the port
    float run = fract(p.z / 96. - clock * mix(1.1, -1.6, step(.01, charge)) + kind.y * .0); c = paint.rgb * paint.a * (.55 + 3.2 * pow(run, 14.) + charge * 1.5);
  } else {
    vec2 uv = abs(n.x) > .5 ? p.zy : abs(n.y) > .5 ? p.xz : p.xy; uv += floor(kind.y * 7.) * 3.7; vec2 cell = mix(vec2(3.4, 2.1), vec2(2.1, 3.0), step(.5, fract(kind.y * 13.)));
    vec2 g = uv / cell; float row = floor(g.y); g.x += dice(vec3(row, 3., 1.)) * 5.; vec2 id = floor(g), f = fract(g), px = fwidth(uv) / cell; float one = dice(vec3(id, 7.));
    float line = max(seam(f.x, .0055, px.x), seam(f.y, .008, px.y)), tone = mix(.80, 1.12, one), near = 1. - smoothstep(.10, .5, max(px.x, px.y));
    if (one > .45) { vec2 h = f * floor(vec2(2. + one * 4., 1. + fract(one * 17.) * 4.)); vec2 id2 = floor(h), w = px * vec2(5., 4.); tone *= mix(1., mix(.86, 1.08, dice(vec3(id2, one * 91.))), near); line = max(line, max(seam(fract(h.x), .018, w.x), seam(fract(h.y), .022, w.y)) * .6 * near); }
    vec3 base = mix(vec3(.205, .225, .265), vec3(.085, .095, .115), step(.5, k) * step(k, 1.5)) * paint.rgb * tone * (1. - .55 * line);
    c = lit(p, n, base, mix(.62, .42, one), .0, open(p));
    if (one > .90 && k < .5 && abs(n.y) < .5) { vec2 h = f * vec2(9., 3.) ; float on = step(.35, dice(vec3(floor(h), one * 37.))) * step(1., floor(h).y) * step(floor(h).y, 1.); vec2 e = abs(fract(h) - .5); c += mix(vec3(1., .62, .26), vec3(.55, .75, 1.), step(.95, one)) * on * mix(.10, smoothstep(.34, .24, max(e.x, e.y)), near) * 1.5; }  // windows
    if (k > 2.5) {  // in the way: a bright edge, and stripes behind it
      vec3 far = reach - abs(q); float e = n.z < 0. ? min(reach.x > 8.5 ? 9. : far.x, far.y) : 9.; vec3 mark = k > 3.5 ? vec3(.16, .42, 1.) : vec3(1., .50, .10);
      float stripe = smoothstep(.44, .5, abs(fract((q.x + q.y) * .42) - .5) * 2.) ; c = mix(c, c * .35 + mark * .16 * stripe, n.z < 0. ? .75 : 0.);
      c += mark * (smoothstep(.34, .26, e) * 2.4 + .10 / (.15 + e * e) * .5 * step(e, 8.));
    }
  }
  o = vec4(fog(c, p) * bright, focus);
}`],

  // Things with rounder shapes: the ship, the turrets and the port.
  runCraft: [`${head}${project} uniform vec3 body[4]; layout(location = 0) in vec3 place; layout(location = 1) in vec3 normal; layout(location = 2) in vec3 color; layout(location = 3) in vec2 more; out vec3 p, n, paint; out vec2 kind;
void main() { p = body[3] + body[0] * place.x + body[1] * place.y + body[2] * place.z; n = body[0] * normal.x + body[1] * normal.y + body[2] * normal.z; paint = color; kind = more; gl_Position = project(p); }`,
  `${head}uniform vec3 at;${light} uniform float sunny, power, hurt, haze; in vec3 p, n, paint; in vec2 kind; out vec4 o;
void main() {
  vec3 m = normalize(n); if (dot(m, at - p) < 0.) m = -m;
  vec3 c = lit(p, m, paint, mix(.42, .24, kind.x), kind.x, max(open(p), sunny)) * (1. - .5 * step(.001, kind.y)) + paint * kind.y * power; c = mix(c, vec3(1., .5, .12) * (.35 + dot(c, vec3(.5))), hurt);
  o = vec4(fog(c, mix(at, p, haze)) * bright, focus);
}`],

  // What glows: shots, sparks and engines. Each is a soft line from one place to another.
  runGlow: [`${head}${project} layout(location = 0) in vec4 from; layout(location = 1) in vec4 to; layout(location = 2) in vec4 tint; out vec2 q; out float tail; flat out vec3 paint;
void main() {
  vec2 k = vec2(gl_VertexID & 1, gl_VertexID >> 1) * 2. - 1.; float w = from.w; vec3 d = to.xyz - from.xyz, eye = (from.xyz + to.xyz) * .5 - at; float l = length(d); vec3 along = l > .001 ? d / l : r, side = cross(along, normalize(eye)); float s = length(side);
  // Seen from its end, it's round.
  vec3 x = s > .001 ? side / s : u, y = normalize(cross(normalize(eye), x)); float half_ = l * .5 * s; q = vec2(k.x, k.y * (half_ + w) / w); tail = half_ / w; paint = tint.rgb;
  gl_Position = project((from.xyz + to.xyz) * .5 + x * k.x * w + y * k.y * (half_ + w));
}`, `${head}uniform float bright; in vec2 q; in float tail; flat in vec3 paint; out vec4 o;
void main() { float y = max(abs(q.y) - tail, 0.), d = q.x * q.x + y * y, k = max(0., 1. - d); o = vec4(paint * (k * k * .55 + pow(k, 14.) * 2.6) * bright, 0); }`],

  runCard: [`${head}${project} uniform vec3 body[4]; uniform vec4 crop; out vec2 uv; void main() { vec2 k = vec2(gl_VertexID & 1, gl_VertexID >> 1); uv = mix(crop.xy, crop.zw, vec2(k.x, 1. - k.y)); k = k * 2. - 1.; gl_Position = project(body[3] + body[0] * k.x + body[1] * k.y); }`,
  `${head}uniform sampler2D file; uniform float bright, focus; in vec2 uv; out vec4 o; void main() { vec4 c = texture(file, uv); o = vec4(c.rgb * bright * 1.5, c.a * bright); }`],

  runSky: [`${head}uniform vec3 r, u, f; uniform vec2 lens; out vec3 d; void main() { vec2 q = (vec2(gl_VertexID & 1, gl_VertexID >> 1) * 2. - 1.); gl_Position = vec4(q, 0, 1); q *= lens; d = f + r * q.x + u * q.y; }`,
  `${head}${stars} uniform float px, bright, focus, charge; in vec3 d; out vec4 o;
void main() { vec3 v = normalize(d); float up = max(v.y, 0.); vec3 c = stars(v, 40., px, 5) + vec3(.020, .045, .115) * exp(-up * 7.) * (1. + charge) + vec3(.10, .06, .03) * pow(max(dot(v, normalize(vec3(-.9, .25, .5))), 0.), 6.); o = vec4(c * bright, focus); }`],

  // The headset from behind, lit for that side as it turns, and its lenses.
  inside: [`${head}${project} uniform vec3 body[8], low, span, eyes; uniform float turn, sag; layout(location = 0) in vec4 place; layout(location = 1) in vec4 c0; layout(location = 2) in vec4 c1; out vec3 color; out float reach;
vec3 light(vec3 c) { return c * c * 2.; }
void main() {
  vec3 p = low + place.xyz * span; vec2 e = vec2(abs(p.x) - 3.54, p.y - 4.08); float in_ = p.z + .77; color = mix(light(c0.rgb), light(c1.rgb), turn) + eyes * .9 * step(-.2, in_) / (1.5 + dot(e, e) * .5 + in_ * in_ * 2.);
  p.y -= sag * smoothstep(2., 15., p.z);  // the straps let the battery down, out of the way
  p = body[0] * p.x + body[1] * p.y + body[2] * p.z + body[3]; gl_Position = project(p); reach = gl_Position.w;
}`, `${head}uniform float dark; in vec3 color; in float reach; out vec4 o; void main() { o = vec4(color * dark, reach); }`],
  lens: [`${head}${project} uniform vec3 body[8], low, span; uniform vec4 plate; uniform float merge; layout(location = 0) in vec4 place;
void main() { vec3 p = low + place.xyz * span; float s = sign(p.x), m = s * 3.54; p.xy = vec2(m * (1. - merge), 4.08) + (p.xy - vec2(m, 4.08)) * (1. + .75 * merge * merge + plate.x) + vec2(s, 1.) * plate.zw; p.z += .06 - plate.y; gl_Position = project(body[0] * p.x + body[1] * p.y + body[2] * p.z + body[3]); }`,
  `${head}uniform float focus; out vec4 o; void main() { o = vec4(.0012, .0018, .004, focus); }`],
};

// ---- Shapes ----
/** Collects triangles. A loft joins rounded rectangles, one after another. */
function shape(corners = 5) {
  const out = [];
  const ring = s => { const list = [], r = Math.min(s.r, s.w / 2, s.h / 2); for (let c = 0; c < 4; c++) for (let i = 0; i <= corners; i++) { const a = (c + i / corners) * Math.PI / 2, sx = c === 0 || c === 3 ? 1 : -1, sy = c < 2 ? 1 : -1; list.push([(s.x ?? 0) + sx * (s.w / 2 - r) + r * Math.cos(a), (s.y ?? 0) + sy * (s.h / 2 - r) + r * Math.sin(a), Math.cos(a), Math.sin(a)]); } return list; };
  const loft = (sections, color, { metal = 0, glow = 0, ends = [1, 1], turn = v => v, move = [0, 0, 0], inward = 1 } = {}) => {
    const put = (p, n) => out.push(...add(turn(p), move), ...turn(n), ...color, metal, glow), rings = sections.map(ring), count = rings[0].length;
    for (let i = 0; i + 1 < sections.length; i++) {
      const a = sections[i], b = sections[i + 1], dz = b.z - a.z;
      const at = (n, k) => { const [x, y, nx, ny] = rings[n][k % count], fall = Math.abs(dz) < 1e-6 ? null : -((b.w - a.w) / 2 * Math.abs(nx) + (b.h - a.h) / 2 * Math.abs(ny)) / dz; return [[x, y, sections[n].z], fall === null ? [0, 0, -1] : scale(unit([nx, ny, fall]), inward)]; };
      for (let k = 0; k < count; k++) { const [p, q, r, s] = [at(i, k), at(i, k + 1), at(i + 1, k + 1), at(i + 1, k)]; for (const v of [p, q, r, p, r, s]) put(...v); }
    }
    for (const [on, n, dir] of [[ends[0], 0, -1], [ends[1], sections.length - 1, 1]]) if (on) for (let k = 1; k + 1 < count; k++) for (const j of [0, k, k + 1]) put([rings[n][j][0], rings[n][j][1], sections[n].z], [0, 0, dir]);
  };
  const box = (x, y, z, w, h, d, color, more = {}) => loft([{ z: z - d / 2, w, h, r: 0.02, x, y }, { z: z + d / 2, w, h, r: 0.02, x, y }], color, more);
  return { out, loft, box };
}
/** The ship: a plug with wings. */
function ship(corners) {
  const { out, loft, box } = shape(corners), body = [0.33, 0.35, 0.40], dark = [0.055, 0.06, 0.072], trim = [0.05, 0.20, 0.72];
  loft([{ z: 1.15, w: 1.02, h: 0.40, r: 0.2 }, { z: 2.25, w: 1.02, h: 0.40, r: 0.2 }], [0.75, 0.77, 0.8], { metal: 1, ends: [0, 0] });  // the plug
  loft([{ z: 1.2, w: 0.92, h: 0.30, r: 0.15 }, { z: 2.25, w: 0.92, h: 0.30, r: 0.15 }], [0.03, 0.03, 0.035], { ends: [1, 0], inward: -1 }); box(0, 0, 1.75, 0.66, 0.07, 0.8, [0.9, 0.62, 0.22], { metal: 1 });
  loft([{ z: -1.25, w: 1.10, h: 0.56, r: 0.26 }, { z: -0.95, w: 1.42, h: 0.74, r: 0.30 }, { z: 0.5, w: 1.46, h: 0.76, r: 0.30 }, { z: 1.05, w: 1.26, h: 0.60, r: 0.26 }, { z: 1.2, w: 1.10, h: 0.48, r: 0.22 }], body);
  loft([{ z: -0.6, w: 0.52, h: 0.22, r: 0.1, y: 0.40 }, { z: 0.2, w: 0.50, h: 0.30, r: 0.1, y: 0.42 }, { z: 0.75, w: 0.30, h: 0.06, r: 0.03, y: 0.36 }], [0.02, 0.03, 0.05], { metal: 0.5 });
  loft([{ z: -1.5, w: 0.62, h: 0.40, r: 0.18 }, { z: -1.2, w: 0.80, h: 0.46, r: 0.2 }], dark); box(0, 0, -1.515, 0.40, 0.09, 0.03, amber, { glow: 1.1 });
  for (const s of [-1, 1]) {
    const across = v => [s * v[2], v[1], v[0]];  // along the wing instead of along the ship
    loft([{ z: 0.62, w: 1.75, h: 0.17, r: 0.08, x: -0.28, y: 0.02 }, { z: 1.5, w: 1.18, h: 0.12, r: 0.06, x: -0.52, y: -0.06 }, { z: 2.35, w: 0.62, h: 0.07, r: 0.035, x: -0.82, y: -0.16 }], body, { turn: across });
    loft([{ z: 1.62, w: 1.13, h: 0.135, r: 0.06, x: -0.555, y: -0.075 }, { z: 1.92, w: 0.93, h: 0.115, r: 0.055, x: -0.665, y: -0.108 }], trim, { turn: across });
    loft([{ z: -1.35, w: 0.50, h: 0.50, r: 0.25, x: s * 0.98 }, { z: -1.1, w: 0.62, h: 0.62, r: 0.31, x: s * 0.98 }, { z: 0.1, w: 0.60, h: 0.60, r: 0.30, x: s * 0.98 }, { z: 0.55, w: 0.42, h: 0.42, r: 0.21, x: s * 0.98 }], dark, { metal: 0.4 });  // engines
    loft([{ z: -1.36, w: 0.38, h: 0.38, r: 0.19, x: s * 0.98 }, { z: -1.355, w: 0.38, h: 0.38, r: 0.19, x: s * 0.98 }], [0.45, 0.72, 1], { glow: 5 });
    loft([{ z: -1.0, w: 0.09, h: 0.09, r: 0.045, x: s * 2.36, y: -0.16 }, { z: 0.85, w: 0.07, h: 0.07, r: 0.035, x: s * 2.36, y: -0.16 }], [0.6, 0.62, 0.66], { metal: 1 });
    loft([{ z: 0.0, w: 0.9, h: 0.06, r: 0.03, x: -0.62 }, { z: 0.62, w: 0.42, h: 0.05, r: 0.02, x: -0.98 }], trim, { turn: v => [s * (v[2] * 0.35) + v[1], v[2], v[0]], move: [s * 0.98, 0.28, 0] });  // fins
  }
  return out;
}
/** A turret's head, which looks along z. */
function turret() {
  const { out, loft } = shape(), gray = [0.34, 0.36, 0.41];
  loft([{ z: -0.9, w: 1.2, h: 0.9, r: 0.4 }, { z: -0.5, w: 1.7, h: 1.3, r: 0.5 }, { z: 0.4, w: 1.7, h: 1.3, r: 0.5 }, { z: 0.8, w: 1.1, h: 0.8, r: 0.35 }], gray);
  for (const s of [-1, 1]) loft([{ z: 0.3, w: 0.26, h: 0.26, r: 0.13, x: s * 0.42 }, { z: 2.3, w: 0.2, h: 0.2, r: 0.1, x: s * 0.42 }], [0.12, 0.12, 0.14], { metal: 0.6 });
  loft([{ z: 0.79, w: 0.46, h: 0.34, r: 0.17 }, { z: 0.86, w: 0.38, h: 0.26, r: 0.13 }], amber, { glow: 3 }); return out;
}
/** The other side's fighter: a mains plug, with its two prongs ahead and its wings hanging down. */
function prongs() {
  const { out, loft, box } = shape(1), body = [0.17, 0.15, 0.15], metal = [0.62, 0.58, 0.5];
  loft([{ z: -1.5, w: 1.3, h: 0.7, r: 0.2 }, { z: -0.9, w: 2.1, h: 1.05, r: 0.3 }, { z: 0.5, w: 1.9, h: 0.95, r: 0.3 }, { z: 0.95, w: 1.5, h: 0.7, r: 0.2 }], body); box(0, 0.5, -0.2, 0.5, 0.16, 1.1, amber, { glow: 0.9 }); box(0, 0, -1.52, 1.0, 0.26, 0.05, [1, 0.62, 0.25], { glow: 4 });
  for (const s of [-1, 1]) {
    box(s * 0.52, 0, 1.75, 0.16, 0.6, 1.7, metal, { metal: 1 }); const hang = v => [s * (0.9 + v[2] * 0.86), v[1] - v[2] * 0.52, v[0]];
    loft([{ z: 0, w: 1.5, h: 0.24, r: 0.08, x: -0.2 }, { z: 1.9, w: 0.7, h: 0.1, r: 0.04, x: 0.5 }], body, { turn: hang }); loft([{ z: 1.75, w: 0.78, h: 0.13, r: 0.05, x: 0.46 }, { z: 2.0, w: 0.9, h: 0.11, r: 0.05, x: 0.6 }], [0.8, 0.36, 0.06], { turn: hang });
  }
  return out;
}
/** A big ship, about 120 long: a hub with a row of ports for one side, a stack of power bricks for the other. */
function cruiser(side) {
  const { out, box } = shape(1), roll = dice(41 + side), hull = side ? [0.20, 0.18, 0.18] : [0.30, 0.33, 0.39], deep = scale(hull, 0.45), mark = side ? amber : blue, warm = side ? [1, 0.6, 0.25] : [0.6, 0.78, 1];
  if (side) { box(0, 0, -34, 26, 17, 40, hull); box(0, 1, 8, 20, 21, 38, hull); box(0, -1, 40, 15, 12, 30, hull); for (const x of [-4.2, 4.2]) box(x, -1, 62, 1.6, 7, 18, [0.6, 0.56, 0.48], { metal: 1 }); box(0, 14, 2, 9, 7, 14, deep); box(0, 19, -2, 4, 5, 6, hull); for (const z of [-13, 28]) box(0, 0, z, 18, 14, 3, deep); }
  else { box(0, 0, 0, 24, 9, 116, hull); box(0, 6.5, -14, 17, 5, 74, deep); box(0, 11, -30, 9, 6, 20, hull); box(0, 16, -34, 13, 3, 7, hull); box(0, -6, 6, 15, 4, 88, deep); box(0, 0, 62, 13, 5, 10, [0.7, 0.72, 0.76], { metal: 1 }); }
  for (const s of [-1, 1]) {
    const x = side ? [13.05, 10.05, 7.55] : [12.05, 12.05, 12.05];
    if (!side) for (let i = 0; i < 6; i++) { box(s * 12, 0, -44 + i * 17, 0.5, 4.4, 11, deep); box(s * 12.2, 0, -44 + i * 17, 0.4, 1.6, 7.5, blue, { glow: 1.3 }); }
    for (let i = 0; i < 26; i++) { const z = mix(-50, 50, roll()), out_ = side ? z < -14 ? x[0] : z < 27 ? x[1] : x[2] : x[0]; box(s * out_, mix(-3.4, 3.6, roll()) + (side && z < 27 ? mix(-3, 3, roll()) : 0), z, 0.14, 0.5, mix(0.6, 2.6, roll()), warm, { glow: 1.6 }); }
    box(s * (side ? 13 : 8), side ? 6 : -1, side ? -34 : -58.4, side ? 0.3 : 5.4, side ? 1 : 5.4, side ? 38 : 0.8, mark, { glow: side ? 1.1 : 4 });
  }
  if (side) for (const x of [-7, 0, 7]) box(x, 0, -54.3, 5, 5, 0.8, [1, 0.62, 0.25], { glow: 4 });
  for (let i = 0; i < 34; i++) box(mix(-8, 8, roll()), side ? 8.6 : 9.1, mix(-48, side ? -16 : 20, roll()), mix(0.8, 4, roll()), mix(0.5, 2.4, roll()), mix(1, 6, roll()), roll() < 0.5 ? hull : deep);
  return out;
}
/** The end of the trench: a wall with a port in it. */
function socket() {
  const { out, loft, box } = shape(), y = port.y, hole = { w: port.w, h: port.h, r: port.h / 2, y }, grow = (k, z) => ({ w: port.w + k * 2, h: port.h + k * 2, r: port.h / 2 + k, y, z });
  loft([grow(1.0, 0), { z: 0, w: wide * 2 + 0.4, h: tall + 0.4, r: 0.02, y: tall / 2 }], [0.26, 0.285, 0.33], { ends: [0, 0] });
  loft([grow(1.0, 0), grow(1.0, -0.7), grow(0.5, -0.9)], [0.5, 0.53, 0.58], { ends: [0, 0], metal: 0.9 }); loft([grow(0.5, -0.9), grow(0.28, -0.8)], blue, { ends: [0, 0], glow: 3.4 }); loft([grow(0.28, -0.8), { ...hole, z: 0 }], [0.6, 0.62, 0.68], { ends: [0, 0], metal: 1 });
  loft([{ ...hole, z: 0 }, { ...hole, z: 9 }], [0.10, 0.11, 0.13], { ends: [0, 1], inward: -1, metal: 0.4 }); loft([{ ...hole, w: port.w - 0.1, h: port.h - 0.1, z: 8.8 }, { ...hole, w: port.w - 0.1, h: port.h - 0.1, z: 8.9 }], blue, { glow: 0.55 });
  loft([{ z: 1.6, w: 6.6, h: 0.75, r: 0.3, y }, { z: 8.8, w: 6.9, h: 0.95, r: 0.3, y }], [0.05, 0.055, 0.065], {}); for (let i = 0; i < 12; i++) for (const s of [-1, 1]) box((i - 5.5) * 0.5, y + s * 0.43, 4.6, 0.26, 0.06, 5.4, [1, 0.66, 0.24], { metal: 1, glow: 0.12 });
  return out;
}

// ---- What's in the way, planned ahead ----
const gaps = {
  low: [[-wide, wide, 0, 5.2]], high: [[-wide, wide, 8.4, tall]], middle: [[-wide, wide, 5.5, 8.6]], left: [[-wide, -0.6, 0, tall]], right: [[0.6, wide, 0, tall]], pillar: [[-1.9, 1.9, 0, tall]],
  frame: [[-wide, wide, 0, 3.2], [-wide, wide, 10.2, tall], [-wide, -5, 3.2, 10.2], [5, wide, 3.2, 10.2]],
};
/** Whether no beam stands between two places. */
function open(beams, a, b) {
  const way = minus(b, a), room = 0.3;
  return !beams.some(({ z, r: [x0, x1, y0, y1] }) => {
    if (z + 1.7 < Math.min(a[2], b[2]) || z - 1.7 > Math.max(a[2], b[2])) return false; const low = [x0 - room, y0 - room, z - 1.7], high = [x1 + room, y1 + room, z + 1.7]; let from = 0, to = 1;
    for (let i = 0; i < 3; i++) { if (Math.abs(way[i]) < 1e-6) { if (a[i] < low[i] || a[i] > high[i]) return false; continue; } const m = (low[i] - a[i]) / way[i], n = (high[i] - a[i]) / way[i]; from = Math.max(from, Math.min(m, n)); to = Math.min(to, Math.max(m, n)); }
    return from < to;
  });
}
/** Where the camera is when the ship is somewhere. */
const watching = ([x, y, z], climb = 0) => [x * 0.62, y * 0.68 + 4.3 + climb * 1.5, z - behind];
/** Where a ship is likely to go through each kind of beam. */
const ways = { low: [[0, 7]], high: [[0, 6]], middle: [[0, 4], [0, 9.8]], left: [[2.2, 6.4]], right: [[-2.2, 6.4]], pillar: [[-4.3, 6.4], [4.3, 6.4]], frame: [[0, 6.6]] };
const nearest = 46, farthest = 185;  // how far ahead a turret is when it fires
/** How much of the way to a turret it can be seen, from the worst side to come from. */
function sight(beams, p) {
  const near = beams.filter(b => b.z > p[2] - farthest - behind && b.z < p[2]);
  return Math.min(...[0, 1].map(side => {
    let seen = 0; for (let far = 174; far >= nearest; far -= 4) { const z = p[2] - far, next = beams.find(b => b.z > z - 2 && b.z < z + 130), list = next ? ways[next.kind] : [[0, 6.4]], ship = [...list[side % list.length], z]; if (open(near, ship, p) && open(near, watching(ship), p)) seen += 4; }
    return seen;
  }));
}
function plan(roll) {
  const beams = [], turrets = [], late = end - 560, pick = list => list[Math.floor(roll() * list.length)]; let z = 520, old = '';
  while (z < late) {
    const k = z / late, kinds = k < 0.35 ? ['low', 'high', 'pillar'] : k < 0.65 ? ['low', 'high', 'left', 'right', 'middle', 'pillar'] : ['low', 'high', 'left', 'right', 'middle', 'frame', 'frame']; let kind; do kind = pick(kinds); while (kind === old); old = kind;
    for (const r of gaps[kind]) beams.push({ z, r, kind, hit: false }); z += mix(165, 105, k) + roll() * 40;
  }
  // Turrets only go where they can be seen for a while first, not right behind a beam.
  for (z = 330; z < late + 90; z += mix(92, 52, z / late) + roll() * 30) for (let n = 0; n < 48; n++) {
    const at = z + Math.floor(n / 8) * 9, side = Math.floor(roll() * 3), mount = [[0, 1, 0], [1, 0, 0], [-1, 0, 0]][side], p = [side ? -mount[0] * (wide - 2.1) : (roll() - 0.5) * 11, side ? 3.6 + roll() * 7 : 2.1, at];
    if (beams.some(b => Math.abs(b.z - at) < 13) || sight(beams, p) < 76) continue;
    turrets.push({ p, mount, alive: true, wait: 0.8 + roll() * 0.9, warn: 0, look: [0, 0, -1] }); z = at; break;
  }
  return { beams, turrets };
}

// ---- The battle overhead ----
/** A quiet battle above the trench. A few pairs chase each other in long, gentle turns, and now and then there's a shot. It only fills the sky, so it mustn't draw the eye: nothing up there can hit the ship, or be hit by it. */
function createBattle(many) {
  const ships = [], shots = [], sparks = [], big = 1.6, rand = (a, b) => a + Math.random() * (b - a), tints = [blue, amber], hot = [pale, [1, 0.66, 0.28]];
  // Pairs of cruisers, on both sides of the trench. The last pair hangs over the port.
  const cruisers = [760, 1850, 3120].flatMap((z, i) => [0, 1].map(side => { const s = (side ? 1 : -1) * (i % 2 ? -1 : 1), a = s * -0.62 + (side ? Math.PI * 0.94 : 0); return { side, p: [s * rand(118, 150), rand(112, 134), z + side * 90], f: [Math.sin(a), 0, Math.cos(a)], shot: rand(1, 4), left: 0, foe: null }; }));
  cruisers.forEach((c, i) => { c.foe = cruisers[i ^ 1]; });
  let me = [0, 6, 0], lens = [0.67, 0.42];
  /** Somewhere to fly to that can be seen from the trench, a good way ahead of whoever's in it. */
  function goal() {
    for (let n = 0; ; n++) { const d = rand(110, 225), x = rand(-0.72, 0.72) * lens[0] * d, low = 30 + Math.abs(x) * 0.64, high = 9 + lens[1] * 0.74 * d; if (high > low || n > 12) return { p: [x, rand(low, Math.max(low, high)), d], left: rand(3.8, 6.5) }; }
  }
  /** New ones come down from above, out of sight. */
  const arrive = s => { const to = goal(); return Object.assign(s, { p: [to.p[0] + rand(-40, 40), rand(105, 130), me[2] + to.p[2] - rand(20, 60)], f: unit([0, -0.25, 1]), u: [0, 1, 0], w: [0, 0, 0], health: 8, gone: 0, goal: to, wait: rand(1.5, 4), left: 0, shot: 0 }); };
  function boom(p, side, k = 1) {
    sparks.push({ p, v: [0, 0, 0], w: 5 * k, color: scale(hot[side], 0.6), life: 0, long: 0.9, big: true });
    for (let i = 0; i < 6 * k && sparks.length < 40; i++) sparks.push({ p, v: scale(unit([rand(-1, 1), rand(-1, 1), rand(-1, 1)]), rand(8, 24) * k), w: rand(0.25, 0.45), color: scale(hot[side], 0.9), life: 0, long: rand(0.8, 1.5) });
  }
  return {
    ships, shots,
    /** Puts everyone in the air around a new place to start from. */
    start(at) {
      me = at; ships.length = shots.length = sparks.length = 0;
      for (let i = 0; i < many; i++) { const hunts = i % 2 === 0, side = hunts ? i / 2 % 2 : 1 - (i - 1) / 2 % 2, s = arrive({ side, hunts, foe: i ^ 1 }), g = hunts ? null : goal(); if (g) { s.p = add(g.p, [0, 0, me[2]]); s.f = [0, 0, 1]; } ships.push(s); }
      for (const s of ships) if (s.hunts) { const foe = ships[s.foe]; s.p = add(foe.p, [rand(-12, 12), rand(-4, 8), -rand(45, 65)]); s.f = [...foe.f]; }
    },
    step(dt, at, view) {
      me = at; lens = view;
      for (const s of ships) {
        if (s.gone > 0) { if ((s.gone -= dt) <= 0) arrive(s); continue; }
        const foe = ships[s.foe], ahead = s.p[2] - me[2]; if (ahead > 480 || ahead < -60) { arrive(s); continue; }
        // Both fly the way the trench runs, and sweep from side to side over it. One picks where to, and the other hangs on behind.
        if ((s.goal.left -= dt) <= 0) s.goal = goal(); const chase = s.hunts && !foe.gone, to = chase ? [foe.p[0] - foe.f[0] * 45, foe.p[1] - foe.f[1] * 45 + 2, foe.p[2] - me[2] - 55] : s.goal.p;
        const floor = 24 + 12 * smooth(6, 14, Math.abs(s.p[0])), want = unit([to[0] - s.p[0], Math.max(to[1], floor + 6) - s.p[1], 95]); s.w = add(s.w, scale(minus(scale(minus(want, s.f), 1.5), scale(s.w, 2.4)), dt)); s.f = unit(add(s.f, scale(s.w, dt)));  // no turn starts or ends at once
        s.u = unit(add(s.u, scale(minus(unit([s.w[0] * 2.6, 1, 0]), s.u), Math.min(1, dt * 1.4)))); s.p = add(s.p, scale(s.f, clamp(pace + (to[2] - ahead) * 0.35, 40, 112) / Math.max(0.6, s.f[2]) * dt));
        if (!chase) continue; s.wait -= dt; s.shot -= dt; const gap = size(minus(foe.p, s.p)); if (s.wait <= 0) { s.wait = rand(3.5, 7); if (gap < 120) s.left = 3; }
        if (s.left > 0 && s.shot <= 0) { s.left--; s.shot = 0.2; const x = unit(cross(s.u, s.f)); s.odd = !s.odd; const from = add(s.p, scale(x, s.odd ? 2.2 : -2.2)), lead = add(foe.p, scale(foe.f, 70 * gap / 210)); shots.push({ side: s.side, p: from, v: scale(unit(add(minus(lead, from), [rand(-3, 3), rand(-3, 3), 0])), 210 + pace), life: 0.8, w: 0.26, long: 5, foe }); }
      }
      for (const c of cruisers) {
        if (c.p[2] < me[2] - 60 || c.p[2] > me[2] + 720 || (c.shot -= dt) > 0) continue; if (c.left <= 0) c.left = 3; c.shot = --c.left ? 0.35 : rand(3.5, 6);  // three at a time
        const x = [c.f[2], 0, -c.f[0]], y = c.foe.p, on = scale(c.f, rand(-45, 45)), from = add(add(c.p, on), [0, 8, 0]), to = add(add(y, scale(c.foe.f, rand(-40, 40))), scale(x, rand(-4, 4))), way = minus(to, from); shots.push({ side: c.side, p: from, v: scale(unit(way), 150), life: (size(way) - 9) / 150, w: 0.7, long: 12, heavy: true });
      }
      for (const s of shots) {
        s.life -= dt; s.p = add(s.p, scale(s.v, dt)); if (s.heavy) { if (s.life <= 0) sparks.push({ p: s.p, v: [0, 0, 0], w: rand(3, 5), color: scale(hot[s.side], 0.6), life: 0, long: 0.5, big: true }); continue; }
        if (s.p[1] < 17) s.life = 0; if (!s.foe.gone && size(minus(s.p, s.foe.p)) < 4.6) { s.life = 0; sparks.push({ p: s.p, v: [0, 0, 0], w: 1.4, color: scale(hot[s.side], 0.6), life: 0, long: 0.25, big: true }); if (--s.foe.health <= 0) { boom(s.foe.p, s.foe.side); s.foe.gone = rand(3, 6); } }
      }
      for (const k of sparks) { k.life += dt / k.long; k.p = add(k.p, scale(k.v, dt)); }
      for (const list of [shots, sparks]) for (let i = list.length; i--;) if (list === shots ? list[i].life <= 0 : list[i].life >= 1) list.splice(i, 1);
    },
    /** Calls `place(model, axes and place)` for each ship that can be seen. */
    draw(place) {
      const seen = (p, r) => { const d = p[2] - me[2] + behind; return d > -r && Math.abs(p[0] - me[0] * 0.62) < d * lens[0] * 1.15 + r * 2; };
      for (const s of ships) if (!s.gone && seen(s.p, 5)) { const x = unit(cross(s.u, s.f)); place(s.side, [...scale(x, big), ...scale(cross(s.f, x), big), ...scale(s.f, big), ...s.p]); }
      for (const c of cruisers) if (seen(c.p, 60) && c.p[2] < me[2] + 740) place(2 + c.side, [c.f[2], 0, -c.f[0], 0, 1, 0, ...c.f, ...c.p]);
    },
    glow(put) {
      for (const s of ships) if (!s.gone) { const back = add(s.p, scale(s.f, -1.5 * big)); put(back, add(back, scale(s.f, -2.4)), 0.5, scale(tints[s.side], 0.8)); }
      for (const s of shots) put(s.p, add(s.p, scale(unit(s.v), -s.long)), s.w, scale(hot[s.side], 0.95));
      for (const k of sparks) { const fade = (1 - k.life) ** 1.5; put(k.p, k.big ? k.p : add(k.p, scale(k.v, 0.05)), k.big ? k.w * (0.45 + 0.75 * k.life) : k.w, scale(k.color, fade)); }
    },
  };
}

// ---- The game ----
export function createRun({ gl, programs, file, crop, calm, leave, sound }) {
  const box = document.createElement('section'); box.id = 'run'; box.setAttribute('aria-label', 'Trench run'); box.tabIndex = -1; box.hidden = true;
  box.innerHTML = `<div class="hud"><div class="shield" role="img"></div><div class="sent"><p><b></b> of ${total} GB</p><i><u></u></i></div><div class="tools"><button class="mute" type="button" aria-label="Sound" title="Sound (M)"><svg viewBox="0 0 24 24" aria-hidden="true"><path class="horn" d="M4 9.5H7.5L12 5.5V18.5L7.5 14.5H4Z"/><path class="waves" d="M15.5 9.2A4 4 0 0 1 15.5 14.8M18.2 6.6A7.6 7.6 0 0 1 18.2 17.4"/><path class="none" d="M16 9.5L21 14.5M21 9.5L16 14.5"/></svg></button><button class="off" type="button" aria-label="Exit" title="Exit (Esc)"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6L18 18M18 6L6 18"/></svg></button></div></div>
<svg class="aim" viewBox="-40 -40 80 80" aria-hidden="true"><path class="free" d="M-22 -12V-22H-12M12 -22H22V-12M22 12V22H12M-12 22H-22V12"/><circle r="2.2"/></svg><svg class="lock" viewBox="-40 -40 80 80" aria-hidden="true"><path d="M0 -26L26 0L0 26L-26 0Z"/></svg>
<p class="say" role="status"></p><div class="over" hidden><h2></h2><p></p><div class="buttons"><button class="main" type="button">Fly again</button><button class="out" type="button">Exit</button></div></div>`;
  document.body.append(box); const $ = s => box.querySelector(s), aimMark = $('.aim'), lockMark = $('.lock'), say = $('.say'), over = $('.over');
  $('.shield').innerHTML = '<i></i>'.repeat(shields);

  const buffers = [], vao = (data, layout, each, usage = gl.STATIC_DRAW) => {
    const v = gl.createVertexArray(), b = gl.createBuffer(); buffers.push(b); gl.bindVertexArray(v); gl.bindBuffer(gl.ARRAY_BUFFER, b); gl.bufferData(gl.ARRAY_BUFFER, data, usage); const stride = layout.reduce((a, n) => a + n, 0) * 4; let at = 0;
    layout.forEach((n, i) => { gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, n, gl.FLOAT, false, stride, at); if (each) gl.vertexAttribDivisor(i, 1); at += n * 4; }); gl.bindVertexArray(null); return { v, b, count: 0, i: -1 };
  };
  const most = 420, solid = list => { const v = vao(new Float32Array(list), [3, 3, 3, 2]); v.count = list.length / 11; return v; };
  const models = { ship: solid(ship()), turret: solid(turret()), port: solid(socket()), fleet: [ship(1), prongs(), cruiser(0), cruiser(1)].map(solid) }, pieces = Array.from({ length: ahead }, () => vao(most * 48, [4, 4, 4], true, gl.DYNAMIC_DRAW)), glowing = new Float32Array(12 * most), glows = Array.from({ length: 3 }, () => vao(glowing.byteLength, [4, 4, 4], true, gl.DYNAMIC_DRAW));  // one to fill while the others may still be in use

  const battle = createBattle(calm.matches ? 2 : innerWidth < 700 ? 4 : 6);
  let level, g, seed = 1; const pointer = { x: 0, y: 0.1, held: false, keys: new Set(), touch: false, last: null };
  function build(i) {
    const roll = dice(i * 7919 + seed * 131), list = [], z = i * long, mid = z + long / 2, put = (x, y, w, hx, hy, hz, kind = 0, tint = [1, 1, 1], power = 0) => list.push(x, y, w, roll(), hx, hy, hz, kind, ...tint, power), between = (a, b) => a + roll() * (b - a);
    const top = (x, w, low) => { const h = low ? between(0.2, 1.1) : roll() < 0.12 ? between(3, 8) : between(0.3, 2.2); put(x, tall + h, w, between(0.8, 5), h, between(0.8, 5), roll() < 0.3 ? 1 : 0); };
    if (z >= end) {  // past the wall, there's only the surface
      const from = z === end ? 10 : 0; put(0, tall / 2 - 1, mid + from / 2, 130, tall / 2 + 1, (long - from) / 2); if (from) { put(0, tall - 0.4, end + 5, wide + 1, 0.4, 5); for (const s of [-1, 1]) put(s * (wide + 60), tall / 2 - 1, end + 5, 60, tall / 2 + 1, 5); }
      for (let n = 0; n < 46; n++) top(between(-75, 75), z + between(from, long), true); return list;
    }
    put(0, -1, mid, wide + 0.2, 1, long / 2); for (let n = 0; n < 24; n++) { const h = between(0.08, 0.5); put(between(-8, 8), h, z + between(0, long), between(0.4, 2.4), h, between(0.5, 3.4), roll() < 0.3 ? 1 : 0); }
    for (const s of [-1, 1]) {
      put(s * (wide + 60), tall / 2 - 1, mid, 60, tall / 2 + 1, long / 2); for (let n = 0; n < 9; n++) top(s * between(wide + 4, wide + 60), z + between(0, long));
      for (let n = 0; n < 26; n++) put(s * wide, between(0.6, tall - 1.2), z + between(0, long), between(0.12, 0.8), between(0.3, 1.5), between(0.6, 4.2), roll() < 0.35 ? 1 : 0);
      for (let n = 0; n < 11; n++) {  // rows of small parts
        const y = between(0.8, tall - 1.6), w = z + between(1, long - 8), hz = between(0.12, 0.45), hy = between(0.15, 0.7), hx = between(0.4, 1.0), kind = roll() < 0.6 ? 1 : 0, many = 3 + Math.floor(roll() * 5); for (let j = 0; j < many; j++) put(s * wide, y, w + j * hz * 2.9, hx, hy, hz, kind);
      }
      put(s * (wide - 0.1), tall - 0.35, mid, 0.55, 0.35, long / 2, 1); for (const k of [12, 36]) put(s * wide, tall / 2, z + k, 0.85, tall / 2, 0.7, 1);
      put(s * (wide - 0.2), 4.1, mid, 1.0, 0.13, long / 2, 1); put(s * (wide - 0.2), 4.1, mid, 1.04, 0.035, long / 2, 2, blue, 1.5); put(s * between(2, 5), 0.52, mid, 0.05, 0.03, long / 2, 2, blue, 0.5);
      for (const y of [between(6, 8), between(9, 11)]) put(s * (wide - 0.35), y, mid, 0.17, 0.17, long / 2, 1);
    }
    for (const b of level.beams) if (b.z >= z && b.z < z + long) { const [x0, x1, y0, y1] = b.r; put((x0 + x1) / 2, (y0 + y1) / 2, b.z, (x1 - x0) / 2, (y1 - y0) / 2, 1.7, 3); }
    for (const t of level.turrets) if (t.p[2] >= z && t.p[2] < z + long) { const m = t.mount, q = minus(t.p, scale(m, m[1] ? 1.25 : 1.35)); put(...q, m[0] ? 0.75 : 1.15, m[1] ? 0.85 : 1.15, 1.25, 1); }
    if (z + long === end) for (let n = 0; n < 26; n++) { const x = between(-8.6, 8.6), y = between(0.5, 13.5), hx = between(0.3, 1.5), hy = between(0.25, 1); if (Math.abs(x) - hx > port.w / 2 + 1.3 || Math.abs(y - port.y) - hy > port.h / 2 + 1.3) put(x, y, end, hx, hy, between(0.1, 0.6), roll() < 0.4 ? 1 : 0); }
    return list;
  }
  /** Keeps the pieces of the trench around the ship ready. */
  function lay(limit = 1) {
    const first = Math.floor((g.z - behind - 4) / long); for (let i = first; i < first + ahead && limit; i++) { const p = pieces[(i % ahead + ahead) % ahead]; if (p.i === i) continue; const data = new Float32Array(build(i)).subarray(0, most * 12); gl.bindBuffer(gl.ARRAY_BUFFER, p.b); gl.bufferSubData(gl.ARRAY_BUFFER, 0, data); Object.assign(p, { i, count: data.length / 12 }); limit--; }
  }
  function start(z = 0) {
    if (!z) { seed = 1 + Math.floor(Math.random() * 1e6); level = plan(dice(seed)); } for (const p of pieces) p.i = -1;
    for (const b of level.beams) b.hit = false; for (const t of level.turrets) Object.assign(t, { alive: true, wait: 0.8 + Math.random() * 0.9, warn: 0 });
    g = { z, x: g?.x ?? 0, y: g?.y ?? 6.5, vx: 0, vy: 0, lean: 0, clock: g?.clock ?? 0, fast: pace, mode: 'fly', shield: shields, safe: 0, hurt: 0, shot: 0, side: 1, shots: [], bolts: [], sparks: [], lamps: [], downed: 0, taken: 0, began: 0, lock: null, charge: 0, climb: 0, bright: z ? 0 : 1, tip: 0, last: z, over: 0, time: 0, aiming: 0 };
    battle.start([g.x, g.y, g.z]); lay(99); over.hidden = true; box.classList.remove('done');
  }
  const mark = [0, 1000, 1850];  // where it goes on from after a crash
  function again() { const from = g.mode === 'won' ? 0 : g.mode === 'missed' ? end - 700 : mark.filter(m => m <= g.z).pop(), time = g.mode === 'won' ? 0 : g.time; start(from); g.time = time; g.safe = 2; sound.wake(); sound.fly(from / pace); box.focus({ preventScroll: true }); }

  // The camera hangs behind the ship and stays level. It follows a little less than the ship moves.
  function camera() {
    const aspect = innerWidth / innerHeight, up = Math.max(0.42, 0.36 / aspect), at = watching([g.x, g.y, g.z], g.climb), f = unit(minus([g.x * 0.72, g.y * 0.74 + 2.2 - g.climb * 5, g.z + 60], at)), r = unit(cross([0, 1, 0], f));
    return { at, f, r, u: cross(f, r), lens: [up * aspect, up] };
  }
  const onPage = (c, p) => { const d = minus(p, c.at), w = dot(d, c.f); return [dot(d, c.r) / w / c.lens[0], dot(d, c.u) / w / c.lens[1], w]; };
  const spark = (p, n, color, wild = 14) => { for (let i = 0; i < n && g.sparks.length < 150; i++) { const a = Math.random() * 6.283, z = Math.random() * 2 - 1, s = Math.sqrt(1 - z * z), k = wild * (0.3 + Math.random()); g.sparks.push({ p: [...p], v: [Math.cos(a) * s * k, Math.sin(a) * s * k, z * k + g.fast * 0.45], life: 0, long: 0.35 + Math.random() * 0.5, w: 0.10 + Math.random() * 0.16, color }); } };
  const flare = (p, color, w = 4) => { g.sparks.push({ p: [...p], v: [0, 0, 0], life: 0, long: 0.42, w, color: scale(color, 0.7), big: true }); g.lamps.push({ p: [...p], color: scale(color, 9), life: 0.45, long: 0.45 }); };
  function hit(p) {
    if (!g.on || g.safe > 0 || g.mode !== 'fly' && g.mode !== 'aim') return; g.shield--; g.taken++; g.safe = 1.5; g.hurt = 1; spark(p, 14, amber); g.lamps.push({ p: [...p], color: scale(amber, 6), life: 0.4, long: 0.4 });
    sound.play(g.shield > 0 ? 'hit' : 'down', { pan: (p[0] - g.x) / 6 }); if (g.shield <= 0) sound.lose(0.35);
    box.classList.remove('hit'); void box.offsetWidth; box.classList.add('hit'); if (g.shield <= 0) { g.mode = 'down'; g.over = 1.3; flare(p, amber, 5); spark(p, 40, amber, 20); }
  }
  /** Whether the ship, banked as it is, overlaps a beam. It's 3.4 wide and 0.84 thick. */
  function scraped([x0, x1, y0, y1]) {
    const k = Math.abs(Math.cos(g.lean)), s = Math.abs(Math.sin(g.lean)), x = (x0 + x1) / 2 - g.x, y = (y0 + y1) / 2 - g.y, w = (x1 - x0) / 2, h = (y1 - y0) / 2;
    return Math.abs(x) < w + 1.7 * k + 0.42 * s && Math.abs(y) < h + 1.7 * s + 0.42 * k && Math.abs(x * Math.cos(g.lean) + y * Math.sin(g.lean)) < 1.7 + w * k + h * s && Math.abs(y * Math.cos(g.lean) - x * Math.sin(g.lean)) < 0.42 + w * s + h * k;
  }
  /** Whether something small touches the ship. */
  const touched = p => { const x = p[0] - g.x, y = p[1] - g.y, k = Math.cos(g.lean), s = Math.sin(g.lean); return Math.hypot((x * k + y * s) / 1.45, (y * k - x * s) / 0.8) < 1; };
  /** Something far away is heard more softly, and from where it is. */
  const heard = (name, p, gain = 1, rate = 1) => { const far = Math.max(1, p[2] - g.z + behind); sound.play(name, { gain: gain / (1 + far / 110), pan: (p[0] - g.x) / (6 + far * 0.25), rate: rate * (0.95 + Math.random() * 0.1) }); };
  function fire(c) {
    sound.play('laser', { pan: g.side * -0.22, rate: 0.97 + Math.random() * 0.06, gain: 0.85 + Math.random() * 0.15 });
    g.shot = 0.135; g.side = -g.side; const [k, s] = [Math.cos(g.lean), Math.sin(g.lean)], p = [g.x + g.side * 2.1 * k + 0.2 * s, g.y + g.side * 2.1 * s - 0.2 * k, g.z + 1], d = add(c.f, add(scale(c.r, pointer.x * c.lens[0]), scale(c.u, pointer.y * c.lens[1]))), far = add(c.at, scale(d, 130)), to = g.lock ? g.lock.p : [clamp(far[0], 1.6 - wide, wide - 1.6), clamp(far[1], 1.5, tall - 1), far[2]];  // down the trench, not into its walls
    g.shots.push({ p, v: add(scale(unit(minus(to, p)), 270), [0, 0, g.fast]), target: g.lock, life: 0.75 });
  }
  function launch() { g.mode = 'sending'; const p = [g.x, g.y - 0.5, g.z + 2]; g.parcel = { from: p, p, t: 0, long: (end + 6 - p[2]) / 215 }; sound.launch(g.parcel.long / (calm.matches ? 0.62 : 1)); tell(''); }
  let told = ''; const tell = text => { if (text === told) return; told = text; if (text) say.textContent = text; say.classList.toggle('shown', !!text); };
  function finish(title, text, button) { $('.over h2').textContent = title; $('.over p').textContent = text; $('.over .main').textContent = button; over.hidden = false; box.classList.add('done'); if (!pointer.touch) $('.over .main').focus({ preventScroll: true }); }

  /** Moves everything on by `dt` seconds. Before it's `on`, the ship flies by itself. */
  function step(dt, on) {
    g.on = on;
    const slow = calm.matches ? 0.62 : 1; dt *= slow; g.clock += dt; const flying = g.mode === 'fly' || g.mode === 'aim', c = camera(), left = end - g.z; g.bright = Math.min(1, g.bright + dt * 2.2);
    if (on && flying) { g.began += dt; g.time += dt / slow; }
    const keys = pointer.keys, kx = keys.has('right') - keys.has('left'), ky = keys.has('up') - keys.has('down'); if (kx || ky) { pointer.x = clamp(pointer.x + kx * dt * 2.1 * Math.min(1, 1.2 / c.lens[0] * c.lens[1]), -0.96, 0.96); pointer.y = clamp(pointer.y + ky * dt * 2.1, -0.9, 0.9); }
    // It flies to where it's pointed.
    let to = on && flying ? [clamp(pointer.x * 9.5, -5.9, 5.9), clamp(6.4 + pointer.y * 7.2, 1.9 + 0.5 * Math.abs(Math.sin(g.lean)), 11.4)] : g.mode === 'down' ? [g.x, Math.max(1.5, g.y - 3)] : [Math.sin(g.clock * 0.7) * 1.4, 6.6 + Math.sin(g.clock * 0.9) * 0.6];
    if (!flying && g.mode !== 'down') to[0] *= 0.4; const lift = g.mode === 'sending' || g.mode === 'won' || g.mode === 'missed' ? smooth(175, 15, left) : 0; g.climb = lift; if (lift) to[1] = mix(to[1], tall + 9, lift);
    for (const [k, v, t, most] of [['x', 'vx', to[0], 24], ['y', 'vy', to[1], lift ? 16 : 19]]) { g[v] += ((t - g[k]) * 30 - g[v] * 9.5) * dt; g[v] = clamp(g[v], -most, most); g[k] += g[v] * dt; }
    // It banks for as long as it's steered to a side, which makes it narrow enough for the gaps there. Where a beam goes all the way across, it stays flatter.
    const next = level.beams.find(b => b.z + 3 > g.z), across = next && next.z < g.z + 70 && ['low', 'high', 'middle'].includes(next.kind), turn = on && flying ? clamp(to[0] / 1.1 + (to[0] - g.x) * 0.25, -1, 1) * (across ? 0.04 : 1.3) : clamp(g.vx * 0.030, -0.62, 0.62);
    g.lean += (-turn - g.lean) * (1 - Math.exp(-dt * 12));
    const speed = g.mode === 'down' ? 0 : g.mode === 'aim' || g.mode === 'sending' ? 50 : g.mode === 'won' ? 74 : pace; g.fast += (speed - g.fast) * (1 - Math.exp(-dt * (g.mode === 'down' ? 1.7 : 1.1))); g.last = g.z; g.z += g.fast * dt; lay();
    g.safe -= dt; g.hurt = Math.max(0, g.hurt - dt * 2.4); g.shot -= dt; if (g.charge) g.charge = Math.min(1, g.charge + dt * 1.4);
    if (on && flying && mark.some(m => m > g.last && m <= g.z) && g.shield < shields) { g.shield++; g.patched = g.clock; sound.play('mend'); }  // each checkpoint mends the shield a little
    if (on && g.mode === 'fly' && !g.near && left < 440 + 0.5 * g.fast) { g.near = true; sound.near((left - 440) / g.fast / slow); }  // the music gets ready for it
    if (g.mode === 'fly' && left < 440) g.mode = 'aim';

    battle.step(dt, [g.x, g.y, g.z], c.lens);

    // What the pointer is on.
    g.lock = null; let best = pointer.touch ? 0.30 : 0.17; const mouth = { p: [0, port.y, end], port: true };
    if (on && g.mode === 'fly') for (const t of level.turrets) { const far = t.p[2] - g.z; if (!t.alive || far < 12 || far > 210 || !open(level.beams, c.at, t.p)) continue; const [x, y] = onPage(c, t.p), d = Math.hypot((x - pointer.x) * c.lens[0], (y - pointer.y) * c.lens[1]) / c.lens[1] + far * 0.0002; if (d < best) { best = d; g.lock = t; } }
    if (on && g.mode === 'aim') { const [x, y] = onPage(c, mouth.p); if (Math.hypot((x - pointer.x) * c.lens[0], (y - pointer.y) * c.lens[1]) / c.lens[1] < (pointer.touch ? 0.34 : 0.22)) g.lock = mouth; }
    const wants = pointer.held || keys.has('fire') || pointer.once; pointer.once = false;
    if (on && wants && g.shot <= 0 && flying) { if (g.mode === 'aim' && left < 360) { if (g.lock && g.aiming > 0.25) launch(); } else fire(c); } g.aiming = g.lock?.port ? g.aiming + dt : 0;
    const sure = on && g.mode === 'aim' && left < 360 && g.aiming > 0.25; if (sure && !g.sure && !(g.clock - g.told < 1)) { g.told = g.clock; sound.play('locked'); } g.sure = sure;
    if (g.mode === 'aim' && left < 172) { g.mode = 'missed'; g.over = 2.2; if (on) sound.lose(0.2); }

    for (const s of g.shots) {
      s.life -= dt; if (s.target?.alive) s.v = add(scale(unit(minus(s.target.p, s.p)), 270), [0, 0, g.fast]); s.p = add(s.p, scale(s.v, dt)); const near = level.turrets.find(t => t.alive && Math.abs(t.p[2] - s.p[2]) < 7 && Math.hypot(t.p[0] - s.p[0], t.p[1] - s.p[1]) < 1.9);
      if (near) { s.life = 0; near.alive = false; g.downed++; heard('boom', near.p); flare(near.p, amber, 4.5); spark(near.p, 22, amber, 16); spark(near.p, 8, pale, 10); } else if (Math.abs(s.p[0]) > wide - 0.6 || s.p[1] < 0.4) { s.life = 0; spark(s.p, 4, blue, 7); }
    }
    for (const t of level.turrets) {
      const far = t.p[2] - g.z; if (!t.alive || far < 0 || far > 240) continue; t.look = unit(add(scale(t.look, 1 - Math.min(1, dt * 6)), scale(unit(minus([g.x, g.y, g.z + far * 0.35], t.p)), Math.min(1, dt * 6)))); t.warn = 0;
      if (!on || g.mode !== 'fly' || far < nearest || far > farthest) continue;
      if (!open(level.beams, [g.x, g.y, g.z], t.p) || !open(level.beams, c.at, t.p)) { t.wait = Math.max(t.wait, 0.8); continue; }  // it has to be in plain sight, and to stay there, before it fires
      t.wait -= dt; t.warn = smooth(0.4, 0, t.wait);
      if (t.wait <= 0) {
        const time = far / 92, p = add(t.p, scale(t.look, 2.3)), to = [g.x + g.vx * time * 0.3, g.y + g.vy * time * 0.3, g.z + g.fast * time]; if (!open(level.beams, p, to)) { t.wait = 0.1; continue; }
        t.wait = mix(3.0, 2.0, g.z / end) + Math.random() * 0.6; g.bolts.push({ p, v: scale(minus(to, p), 1 / time) }); heard('turret', p, 1.6);
      }
    }
    for (const b of g.bolts) { b.p = add(b.p, scale(b.v, dt)); if (Math.abs(b.p[2] - g.z) < 2 && touched(b.p)) { b.gone = true; hit(b.p); } }
    for (const b of level.beams) if (!b.hit && b.z - 1.7 < g.z + 1.6 && b.z + 1.7 > g.last - 1.2) { const [, , y0, y1] = b.r; if (scraped(b.r)) { b.hit = true; hit([g.x, clamp(g.y, y0, y1), b.z - 2]); } }
    for (const s of g.sparks) { s.life += dt / s.long; s.p = add(s.p, scale(s.v, dt)); s.v = scale(s.v, 1 - dt * 1.2); } for (const l of g.lamps) l.life -= dt;
    g.shots = g.shots.filter(s => s.life > 0); g.bolts = g.bolts.filter(b => !b.gone && b.p[2] > g.z - 3); g.sparks = g.sparks.filter(s => s.life < 1); g.lamps = g.lamps.filter(l => l.life > 0);

    if (g.parcel && !g.charge) { const q = g.parcel; q.t += dt / q.long; const k = clamp(q.t), e = k * k * (3 - 2 * k); q.p = [mix(q.from[0], 0, e), mix(q.from[1], port.y, e), mix(q.from[2], end + 6, k)]; if (k >= 1) { g.mode = 'won'; g.charge = 0.01; g.over = 2.6; g.lamps.push({ p: [0, port.y, end - 6], color: scale(blue, 26), life: 2.4, long: 2.4 }); spark([0, port.y, end - 1], 46, pale, 26); } }
    if (on && g.over > 0 && (g.mode === 'down' ? (g.over -= dt) <= 0 : g.z > end - 8)) {
      g.over = 0;
      const time = `${Math.floor(g.time / 60)}:${String(Math.floor(g.time % 60)).padStart(2, '0')}`, turrets = `${g.downed} turret${g.downed === 1 ? '' : 's'}`;
      if (g.mode === 'won') finish('Sent!', `${total} GB in ${time}, ${turrets} down`, 'Fly again'); else if (g.mode === 'missed') finish('Missed the port', pointer.touch ? 'Keep the marker on it until the file goes' : 'Keep the marker on it, and fire when it turns solid', 'Try again'); else finish('Connection lost', 'Pick up from the last checkpoint', 'Try again');
    }
    if (on) tell(g.mode === 'aim' ? g.lock ? left < 360 ? pointer.touch ? 'Stay on target' : 'Fire!' : 'Stay on target' : 'Line up the port' : g.patched && g.clock - g.patched < 1.6 ? 'Checkpoint: shield up' : g.mode === 'fly' && g.z < 900 && g.began < 5 ? pointer.touch ? 'Drag to steer. It fires while you touch.' : 'Move to steer, hold the button to fire' : '');
    hud(c, on);
  }
  const old = {}, set = (key, value, change) => { if (old[key] !== value) { old[key] = value; change(value); } };
  function hud(c, on) {
    const amount = g.mode === 'won' ? total : Math.min(0.96, g.z / end * 0.96) * total; set('sent', amount.toFixed(2), v => { $('.sent b').textContent = v; $('.sent u').style.transform = `scaleX(${v / total})`; });
    set('shield', g.shield, v => { [...$('.shield').children].forEach((e, i) => e.classList.toggle('on', i < v)); $('.shield').ariaLabel = `Shield: ${v} of ${shields}`; });
    const place = (e, x, y, k) => { e.style.transform = `translate(${((x + 1) / 2 * innerWidth).toFixed(1)}px, ${((1 - y) / 2 * innerHeight).toFixed(1)}px) scale(${k.toFixed(3)})`; }, live = on && (g.mode === 'fly' || g.mode === 'aim');
    set('aim', live, v => box.classList.toggle('live', v)); if (!live) { set('lock', false, () => lockMark.classList.remove('shown')); return; } place(aimMark, pointer.x, pointer.y, 1); set('lock', !!g.lock, v => lockMark.classList.toggle('shown', v)); set('sure', g.lock?.port && end - g.z < 360, v => lockMark.classList.toggle('sure', !!v));
    if (g.lock) { const [x, y, w] = onPage(c, g.lock.p); place(lockMark, x, y, g.lock.port ? clamp(innerHeight * 5.4 / w / c.lens[1] / 52, 0.7, 4) : clamp(innerHeight * 1.5 / w / c.lens[1] / 52, 0.55, 2)); }
  }

  /** The ship leans into its turns. */
  function pose() {
    const roll = g.lean, yaw = clamp(g.vx * 0.012, -0.25, 0.25), nose = clamp(g.vy * 0.016, -0.3, 0.3), z = unit([yaw, nose, 1]), x0 = unit(cross([0, 1, 0], z)), y0 = cross(z, x0), k = Math.cos(roll), s = Math.sin(roll), x = add(scale(x0, k), scale(y0, s));
    return [x, cross(z, x), z, [g.x, g.y, g.z]];
  }
  /** Works out what glows and hands it over. That's before anything is drawn, because a phone would have to stop in the middle for it. */
  function ready() {
    const own = pose(), far = p => p[2] - g.z, down = g.mode === 'down' ? Math.max(0.25, g.fast / pace) : 1;
    let n = 0; const glow = (a, b, w, color) => { if (n < most) glowing.set([...a, w, ...b, 0, ...color, 0], 12 * n++); }, spot = (x, y, z) => add(own[3], add(scale(own[0], x), add(scale(own[1], y), scale(own[2], z))));
    for (const s of [-1, 1]) { const k = down * (1 + 0.10 * Math.sin(g.clock * 47 + s)); glow(spot(s * 0.98, 0, -1.4), spot(s * 0.98, 0, -1.4 - 0.9 * k), 0.30, scale(blue, 1.3 * k)); }
    for (const s of g.shots) glow(s.p, add(s.p, scale(unit(s.v), 7)), 0.15, scale(pale, 2.2)); for (const b of g.bolts) glow(b.p, add(b.p, scale(unit(b.v), -2.6)), 0.40, scale(amber, 2.2 * smooth(-3, 6, far(b.p))));
    for (const s of g.sparks) { const k = (1 - s.life) ** 1.5; glow(s.p, s.big ? s.p : add(s.p, scale(s.v, 0.03)), s.big ? s.w * (0.5 + 0.8 * s.life) : s.w, scale(s.color, k * (s.big ? 0.8 : 1.6))); }
    for (const t of level.turrets) if (t.alive && t.warn > 0) { const p = add(t.p, scale(t.look, 1)); glow(p, p, 0.6 + t.warn * 0.7, scale(amber, t.warn)); }
    if (g.parcel && g.parcel.t < 1) glow(g.parcel.p, add(g.parcel.p, [0, 0, -5]), 1.1, scale(blue, 0.8)); if (g.charge) { const p = [0, port.y, end - 1]; glow(add(p, [-3, 0, 0]), add(p, [3, 0, 0]), 7 * g.charge, scale(blue, 0.8)); }
    battle.glow(glow);
    glows.push(glows.shift()); glows[0].count = n; gl.bindBuffer(gl.ARRAY_BUFFER, glows[0].b); gl.bufferSubData(gl.ARRAY_BUFFER, 0, glowing, 0, n * 12);
  }
  /** Draws it all into what's bound now, where the stencil lets it. */
  function draw(use, bind, { bright = 1, focus = 30, px }) {
    const c = camera(), own = pose(), far = p => p[2] - g.z, lamps = [{ p: [g.x, g.y, g.z - 2.4], color: scale(blue, 1.6) }, ...g.lamps.map(l => ({ p: l.p, color: scale(l.color, l.life / l.long) })), ...g.bolts.map(b => ({ p: b.p, color: scale(amber, 2.6) })), ...g.shots.slice(-1).map(s => ({ p: s.p, color: scale(blue, 3) }))].slice(0, 4);
    while (lamps.length < 4) lamps.push({ p: [0, 0, -99], color: [0, 0, 0] }); const down = g.mode === 'down' ? Math.max(0.25, g.fast / pace) : 1;
    const every = { ...c, bright: bright * smooth(0, 1, g.bright) * mix(0.5, 1, down), focus, haze: 1, clock: g.clock, charge: g.charge, lamps: lamps.flatMap(l => [...l.p, ...l.color]) };
    gl.disable(gl.DEPTH_TEST); gl.bindVertexArray(null); use('runSky', { ...every, milky: 3, px: c.lens[1] * 2 / px * 0.72 }); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4); gl.enable(gl.DEPTH_TEST);
    use('runCraft', { ...every, body: own.flat(), sunny: 0.42, power: down * (1 + 0.12 * Math.sin(g.clock * 40)), hurt: g.safe > 0 && g.taken && g.mode !== 'down' ? 0.45 * (0.5 - 0.5 * Math.cos(g.safe * 21)) : 0 }); gl.bindVertexArray(models.ship.v); gl.drawArrays(gl.TRIANGLES, 0, models.ship.count);
    const at = programs.runCraft.at; gl.uniform1f(at.sunny, 0); gl.uniform1f(at.hurt, 0); gl.bindVertexArray(models.turret.v);
    for (const t of level.turrets) if (t.alive && far(t.p) > -14 && far(t.p) < 330) { const z = t.look, x = unit(cross(t.mount[1] ? [0, 1, 0] : [0, 1, 0.01], z)); gl.uniform1f(at.power, 0.35 + 1.6 * t.warn); gl.uniform3fv(at['body[0]'], [...x, ...cross(z, x), ...z, ...t.p]); gl.drawArrays(gl.TRIANGLES, 0, models.turret.count); }
    if (end - g.z < 520 && end - g.z > -30) { gl.uniform1f(at.power, 0.8 + 0.2 * Math.sin(g.clock * 3) + g.charge * 1.6); gl.uniform3fv(at['body[0]'], [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, end]); gl.bindVertexArray(models.port.v); gl.drawArrays(gl.TRIANGLES, 0, models.port.count); }
    gl.uniform1f(at.haze, 0.42); gl.uniform1f(at.sunny, 0.8); gl.uniform1f(at.power, 1); battle.draw((i, body) => { gl.uniform3fv(at['body[0]'], body); gl.bindVertexArray(models.fleet[i].v); gl.drawArrays(gl.TRIANGLES, 0, models.fleet[i].count); });
    use('runBlocks', every); for (const p of pieces) if (p.count && (p.i + 1) * long > c.at[2]) { gl.bindVertexArray(p.v); gl.drawArraysInstanced(gl.TRIANGLES, 0, 36, p.count); }

    gl.enable(gl.BLEND); gl.depthMask(false);
    if (g.parcel && g.parcel.t < 1) { const p = g.parcel.p, w = 1.25 * smooth(0, 0.12, g.parcel.t), a = 0.25 * Math.sin(g.parcel.t * 5); gl.blendFuncSeparate(gl.ONE, gl.ONE_MINUS_SRC_ALPHA, gl.ZERO, gl.ONE); gl.bindVertexArray(null); use('runCard', { ...every, crop, body: [...scale(add(scale(c.r, Math.cos(a)), scale(c.u, Math.sin(a))), w), ...scale(add(scale(c.u, Math.cos(a)), scale(c.r, -Math.sin(a))), w), ...c.f, ...p] }); bind(0, gl.TEXTURE_2D, file(), 'runCard', 'file'); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4); }
    gl.blendFuncSeparate(gl.ONE, gl.ONE, gl.ZERO, gl.ONE); use('runGlow', every); gl.bindVertexArray(glows[0].v); gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, glows[0].count);
    gl.depthMask(true); gl.disable(gl.BLEND); gl.bindVertexArray(null);
  }

  // ---- Steering ----
  const aimAt = e => { pointer.x = e.clientX / innerWidth * 2 - 1; pointer.y = 1 - e.clientY / innerHeight * 2; };
  box.addEventListener('pointermove', e => {
    if (e.pointerType !== 'touch') { pointer.touch = false; aimAt(e); return; }
    // A finger moves it from wherever it's put down, so that it doesn't cover the ship.
    if (!pointer.last || pointer.last.id !== e.pointerId) return; const k = 2.7; pointer.x = clamp(pointer.x + (e.clientX - pointer.last.x) / innerWidth * k, -0.94, 0.94); pointer.y = clamp(pointer.y - (e.clientY - pointer.last.y) / innerHeight * k * Math.max(1, innerHeight / innerWidth * 0.8), -0.8, 0.8); pointer.last = { id: e.pointerId, x: e.clientX, y: e.clientY };
  });
  box.addEventListener('pointerdown', e => { sound.wake(); if (e.target.closest('button') || e.button) return; if (over.hidden) e.preventDefault(); pointer.held = pointer.once = true; pointer.touch = e.pointerType === 'touch'; if (pointer.touch) pointer.last = { id: e.pointerId, x: e.clientX, y: e.clientY }; else aimAt(e); box.setPointerCapture(e.pointerId); });
  for (const kind of ['pointerup', 'pointercancel', 'lostpointercapture']) box.addEventListener(kind, () => { pointer.held = false; pointer.last = null; });
  const names = { ArrowLeft: 'left', ArrowRight: 'right', ArrowUp: 'up', ArrowDown: 'down', KeyA: 'left', KeyD: 'right', KeyW: 'up', KeyS: 'down', Space: 'fire' };
  const key = e => {
    if (box.hidden || e.metaKey || e.ctrlKey || e.altKey) return; if (e.type === 'keydown' && e.key === 'Escape') { e.stopPropagation(); leave(); return; }
    if (e.type === 'keydown' && e.code === 'KeyM' && !e.repeat) { mute(); return; }
    const name = names[e.code]; if (!name || !over.hidden || name === 'fire' && e.target.closest?.('button')) return; e.preventDefault(); if (e.type === 'keydown') { if (name === 'fire' && !e.repeat) pointer.once = true; pointer.keys.add(name); pointer.touch = false; } else pointer.keys.delete(name);
  };
  addEventListener('keydown', key, true); addEventListener('keyup', key, true); addEventListener('blur', () => { pointer.keys.clear(); pointer.held = false; });
  const showSound = () => { box.classList.toggle('quiet', !sound.on); $('.mute').ariaPressed = String(sound.on); }, mute = () => { sound.turn(!sound.on); showSound(); }, away = () => sound.pause(document.hidden);
  showSound(); $('.mute').addEventListener('click', mute); document.addEventListener('visibilitychange', away);
  $('.off').addEventListener('click', leave); $('.out').addEventListener('click', leave); $('.over .main').addEventListener('click', again);

  start();
  return {
    begin() { start(); g.x = 0; g.y = 6.5; pointer.keys.clear(); Object.assign(pointer, { x: 0, y: 0.05, held: false, once: false }); tell(''); }, step, ready, draw,
    /** Puts one of everything in view, so that it's all been drawn before it's needed. */
    rehearse() { start(end - 400); const p = [g.x, g.y, g.z + 30]; g.parcel = { from: p, p, t: 0.5, long: 1 }; g.bolts.push({ p, v: [0, 0, -9] }); spark(p, 3, amber); ready(); },
    get state() { return g; }, get level() { return level; }, battle, pointer, end,
    show(on) { box.hidden = !on; if (on) { box.getBoundingClientRect(); box.focus({ preventScroll: true }); } box.classList.toggle('shown', on); if (!on) { sound.end(); over.hidden = true; box.classList.remove('done', 'live', 'hit'); old.aim = false; } },
    remove() { box.remove(); removeEventListener('keydown', key, true); removeEventListener('keyup', key, true); document.removeEventListener('visibilitychange', away); sound.remove(); },
  };
}
/** The headset from behind. */
export async function loadInside(url) {
  const answer = await fetch(url); if (!answer.ok) throw new Error(url); const all = await unpacked(answer), bytes = new Uint8Array(all), from = bytes.indexOf(10) + 1, about = JSON.parse(new TextDecoder().decode(bytes.subarray(0, from))); let at = from;
  const take = (Kind, count) => { const list = new Kind(all, at, count); at += list.byteLength; return list; };
  about.places = take(Uint16Array, about.corners * 4); about.colors = take(Uint32Array, about.corners * 2); about.order = take(Uint32Array, about.indices); about.faces = take(Uint16Array, about.lens * 4); return about;
}
