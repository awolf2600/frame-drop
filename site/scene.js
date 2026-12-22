// The last scene, drawn live: a Steam Frame on a desk, plugged into a Mac. Its light was worked out ahead of time, for four
// places along the camera's way, and is saved in scene.bin.gz. Only the display, the glass, the eyes and the glow are worked out here.
const decode = `vec3 light(vec3 c) { return c * c * 2.; }`;
export const project = `uniform vec3 at, r, u, f; uniform vec2 lens;
vec4 project(vec3 p) { vec3 d = p - at; float w = dot(d, f); return vec4(dot(d, r) / lens.x, dot(d, u) / lens.y, (w * 800.4 - 640.) / 799.6, w); }`;
// It leans into the hand that pets it, more at the top than at the desk, and the Mac and the cable on the desk stay put.
const lean = `uniform vec3 lean;
vec3 leaning(vec3 p) { float w = smoothstep(20.5, 18., p.z) * smoothstep(13., 11., abs(p.x)); return vec3(p.x + lean.x * p.y * w, p.y * (1. - lean.z * w), p.z + lean.y * p.y * w); }`;
export const head = `#version 300 es
precision highp float; precision highp int; precision highp sampler2DArray;
`;
// Without gravity, the headset and the Mac each drift by themselves, and the cable hangs loosely between them.
const afloat = `uniform vec3 body[8], space; uniform vec4 split; uniform vec2 apart;
vec3 carried(int i, vec3 p) { return body[i] * p.x + body[i + 1] * p.y + body[i + 2] * p.z + body[i + 3]; }
vec3 afloat(vec3 p, float far) {
  if (space.z == 0.) return p;
  float w = far > 0. ? smoothstep(.03, .47, far) : step(dot(p.xz - split.xy, split.zw), -12.); if (far > 0. && far < .500002) w *= 1. - apart.y; vec3 q = mix(carried(4, p), carried(0, p), w);
  if (far > 0. && far < .5) { float x = far * 2., e = 16. * x * x * (1. - x) * (1. - x), t = space.y; float a = 8.6 * x + 1.2 + .35 * sin(t * .5); q += e * space.z * (vec3(-2., 6.5, 0) + vec3(4.4 * cos(a), 4.4 * sin(a), 1.4 * sin(t * .6 + x * 6.))); }  // in a loose loop
  return q;
}`;
// The stars in a direction. `px` is about how wide a point looks. The Milky Way behind them would take most of the time, so it's drawn only once, onto the inside of a cube.
const band = `float across(vec3 d) { return dot(d, normalize(vec3(.50, .80, -.02))); }`;
const haze = `
float dice(vec3 p) { p = fract(p * vec3(.1031, .1030, .0973)); p += dot(p, p.yzx + 33.33); return fract((p.x + p.y) * p.z); }
float noise(vec3 p) {
  vec3 i = floor(p), f = fract(p); f = f * f * (3. - 2. * f); vec2 e = vec2(0, 1);
  return mix(mix(mix(dice(i), dice(i + e.yxx), f.x), mix(dice(i + e.xyx), dice(i + e.yyx), f.x), f.y), mix(mix(dice(i + e.xxy), dice(i + e.yxy), f.x), mix(dice(i + e.xyy), dice(i + e.yyy), f.x), f.y), f.z);
}
vec3 haze(vec3 d) {
  float b = across(d), band = exp(-b * b * 22.);
  vec3 m = d * 5. + 40.; float cloud = noise(m) * .5 + noise(m * 2.1) * .27 + noise(m * 4.3) * .15 + noise(m * 8.7) * .08, dust = smoothstep(.45, .62, noise(m * 1.7 + 9.) * .65 + noise(m * 4.9) * .35) * exp(-b * b * 90.);
  return mix(vec3(.030, .060, .165), vec3(.105, .050, .150), smoothstep(.3, .7, noise(m * .7 + 3.))) * band * smoothstep(.34, .8, cloud) * (1. - .85 * dust) * .16;
}`;
export const stars = `uniform samplerCube milky; ${band}
float dice(vec3 p) { p = fract(p * vec3(.1031, .1030, .0973)); p += dot(p, p.yzx + 33.33); return fract((p.x + p.y) * p.z); }
vec3 stars(vec3 d, float t, float px, int layers) {
  vec3 a = abs(d); vec2 uv; float side;
  if (a.z >= a.x && a.z >= a.y) { uv = d.xy / a.z; side = d.z > 0. ? 0. : 1.; } else if (a.x >= a.y) { uv = d.yz / a.x; side = d.x > 0. ? 2. : 3.; } else { uv = d.xz / a.y; side = d.y > 0. ? 4. : 5.; }
  float b = across(d), band = exp(-b * b * 22.); vec3 c = texture(milky, d).rgb; float n = 8.;
  for (int i = 0; i < layers; i++, n *= 1.85) {
    vec2 q = uv * n, cell = floor(q); vec3 key = vec3(cell + 131.7, side * 17. + float(i) * 5.3 + 2.); float h = dice(key);
    if (h > mix(.16, .46, band)) continue;
    float far = length(q - cell - .2 - .6 * vec2(dice(key + 3.1), dice(key + 7.7))) / n, size = dice(key + 12.9); size *= size; size *= size;
    float wide = px * (.55 + .75 * size), light = (.07 + .25 * size + 2.4 * size * size) * (1. + .3 * sin(t * (1. + 3. * h) + h * 90.));
    c += mix(vec3(.66, .81, 1.), vec3(1., .80, .52), step(.76, dice(key + 21.))) * light * exp(-far * far / (wide * wide));
  }
  return c;
}`;
export const shaders = {
  // One side of the cube with the Milky Way on it.
  milky: [`${head}void main() { vec2 p = vec2(gl_VertexID == 1 ? 3. : -1., gl_VertexID == 2 ? 3. : -1.); gl_Position = vec4(p, 0, 1); }`,
  `${head}${band}${haze} uniform float side, wide; out vec4 o;
void main() { vec2 q = gl_FragCoord.xy / wide * 2. - 1.; int i = int(side); vec3 d = i == 0 ? vec3(1, -q.y, -q.x) : i == 1 ? vec3(-1, -q.y, q.x) : i == 2 ? vec3(q.x, 1, q.y) : i == 3 ? vec3(q.x, -1, -q.y) : i == 4 ? vec3(q.x, -q.y, 1) : vec3(-q.x, -q.y, -1); o = vec4(haze(normalize(d)), 1); }`],

  solid: [`${head}${project}${decode}${lean}${afloat}
layout(location = 0) in vec4 place; layout(location = 1) in vec4 c0; layout(location = 2) in vec4 c1; layout(location = 3) in vec4 c2; layout(location = 4) in vec4 c3; layout(location = 5) in vec4 c4;
uniform vec3 low, span, glow, hinge[3]; uniform vec2 pulse; uniform vec4 share, shut; out vec3 color, near; out float far, reach;
void main() {
  vec3 p_ = low + place.xyz * span, l = p_ - hinge[0]; float u = dot(l, hinge[1]), v = dot(l, hinge[2]), dim = 1.;
  if (shut.w > 0. && place.w == 0. && dot(p_.xz - split.xy, split.zw) > -12.) {  // the Mac's lid turns around its hinge
    if (u > -.02 && v > -.56 && v < .1) p_ += hinge[1] * (u * shut.x - v * shut.y - u) + hinge[2] * (u * shut.y + v * shut.x - v) + vec3(0, shut.z, 0);
    else if (p_.y > 1.28) dim = 1. - .85 * smoothstep(.45, 1., shut.w);  // less light gets to the keys
  }
  vec3 p = afloat(leaning(p_), place.w); gl_Position = project(p); reach = gl_Position.w; far = place.w;
  color = light(c0.rgb) * share.x + light(c1.rgb) * share.y + light(c2.rgb) * share.z + light(c3.rgb) * share.w; color = mix(color, light(c4.rgb), space.x) * dim;
  vec3 d = glow - p; near = vec3(.25, .55, 1.) * pulse.y * .05 / (dot(d, d) + .5);
  if (apart.x > 0. && (far > .500002 || far == 0. && dot(p_.xz - split.xy, split.zw) <= -12.)) gl_Position = vec4(2, 2, 2, 1); }`,
  `${head}in vec3 color, near; in float far, reach; uniform float wake; uniform vec2 pulse; out vec4 o;
void main() { float d = (far - pulse.x); float glow = far > 0. ? exp(-d * d * (d > 0. ? 9000. : 420.)) * pulse.y : 0.;
  o = vec4(color * wake + near + vec3(.30, .62, 1.) * glow * 7. + vec3(1.) * glow * glow * 3., reach); }`],

  // The back of the Mac's lid, which only shows while it closes, so the model doesn't have it. It's a box, just inside the lid's edge.
  lid: [`${head}${project} uniform vec3 mac[4]; out vec3 n, p, at_; out float reach;
void main() {
  int side = gl_VertexID / 6, k = gl_VertexID % 6, i = side / 2; float end = float(side % 2); vec3 c = vec3(0), d = vec3(0); c[i] = end; c[(i + 1) % 3] = k == 1 || k > 3 ? 1. : 0.; c[(i + 2) % 3] = k == 2 || k == 3 || k == 5 ? 1. : 0.; d[i] = end * 2. - 1.;
  at_ = c; c = mix(vec3(-15.57, .03, -.5), vec3(15.57, 21.17, -.03), c); p = mac[0] + mac[1] * c.x + mac[2] * c.y + mac[3] * c.z; n = mac[1] * d.x + mac[2] * d.y + mac[3] * d.z; gl_Position = project(p); reach = gl_Position.w;
}`, `${head}uniform vec3 at; in vec3 n, p, at_; in float reach; out vec4 o;
void main() {
  vec3 m = normalize(n), v = normalize(at - p), l = normalize(vec3(-.45, .70, -.55)), r = reflect(-v, m);
  vec3 c = vec3(.0105, .0108, .0125) * (.4 + .9 * max(dot(m, l), 0.)) + vec3(.012, .006, .020) * max(dot(m, normalize(vec3(.9, .3, .3))), 0.) + vec3(.010, .011, .016) * smoothstep(.45, 1., dot(r, normalize(vec3(.35, .45, .82)))) * smoothstep(1.5, .1, length(at_.xy - vec2(1., .9)));  // the same dark gray as the rest
  o = vec4(c, reach);
}`],

  display: [`${head}${project} uniform vec3 mac[4]; uniform vec2 half_; uniform float more; out vec2 uv; out float reach;
void main() { vec2 q = vec2(gl_VertexID & 1, gl_VertexID >> 1); uv = vec2(q.x, 1. - q.y); q = (q * 2. - 1.) * more * half_; uv = (uv - .5) * more + .5;
  gl_Position = project(mac[0] + mac[1] * q.x + mac[2] * q.y); reach = gl_Position.w; }`,
  `${head}uniform sampler2D desk; uniform float bright; in vec2 uv; in float reach; out vec4 o;
void main() { o = vec4(texture(desk, uv).rgb * bright, reach); }`],

  sky: [`${head}uniform vec3 r, u, f; uniform vec2 lens; out vec3 d; out vec2 q;
void main() { q = (vec2(gl_VertexID & 1, gl_VertexID >> 1) * 2. - 1.) * lens; d = f + r * q.x + u * q.y; gl_Position = vec4(q / lens, 0, 1); }`,
  `${head}${stars} uniform vec3 space; uniform vec4 streak; uniform vec2 lens; uniform float px, focus, flash, tall; in vec3 d; in vec2 q; out vec4 o;
void main() {
  vec2 s = q / lens; vec3 c = stars(normalize(d), space.y, px, 5);
  c *= mix(1., .22, tall > .5 ? smoothstep(-.12, -.34, s.y) * smoothstep(-.98, -.80, s.y) : smoothstep(-.10, -.45, s.x) * smoothstep(-.05, -.30, s.y));  // behind the text
  if (flash > 0.) { vec2 a = q - streak.xy, b = streak.zw - streak.xy; float k = clamp(dot(a, b) / dot(b, b), 0., 1.), far = length(a - b * k) / px; c += vec3(.8, .9, 1.) * exp(-far * far * 1.4) * (1. - k) * (1. - k) * 2.2 * flash; }  // a shooting star
  o = vec4(c * space.x, focus);
}`],

  // A bead of sweat, always facing the camera.
  sweat: [`${head}${project} uniform vec3 spot; uniform float tall, stretch; out vec2 q;
void main() { q = (vec2(gl_VertexID & 1, gl_VertexID >> 1) * 2. - 1.) * 1.2; gl_Position = project(spot + (r * q.x / stretch + u * q.y * stretch) * tall); }`,
  `${head}uniform float clear; in vec2 q; out vec4 o;
void main() {
  vec2 p = vec2(abs(q.x), q.y), was = vec2(0, 1); float d = 9., soft = fwidth(q.y) * .75, inside = 0.;
  for (int i = 1; i <= 24; i++) {  // how far its edge is
    float a = float(i) / 24. * 3.14159, h = sin(a * .5); vec2 now = vec2(.80 * sin(a) * pow(h, 1.35), cos(a)), e = now - was; d = min(d, length(p - was - e * clamp(dot(p - was, e) / dot(e, e), 0., 1.)));
    if (p.y <= was.y && p.y > now.y && p.x < mix(was.x, now.x, (was.y - p.y) / (was.y - now.y))) inside = 1.;
    was = now;
  }
  float deep = inside > 0. ? d : -d, edge = 1. - smoothstep(0., .34, deep), low = smoothstep(.5, -.95, q.y);  // light gathers at the bottom and along the edge, like in water
  vec3 c = vec3(.035, .13, .30) + vec3(.16, .46, .80) * low * low + vec3(.22, .50, .78) * edge * (.35 + .65 * low);
  vec2 g = (q - vec2(-.24, -.08)) / vec2(.10, .17); c += vec3(1.5) * exp(-dot(g, g) * 1.2);  // its shine
  o = vec4(c, .86) * smoothstep(-soft, soft, deep) * clear;
}`],

  // The letters on the Mac's keys, lit from below.
  letters: [`${head}${project} uniform vec3 board[3]; uniform vec2 half_; out vec2 uv;
void main() { vec2 q = vec2(gl_VertexID & 1, gl_VertexID >> 1); uv = vec2(q.x, 1. - q.y); q = (q * 2. - 1.) * half_; gl_Position = project(board[0] + board[1] * q.x + board[2] * q.y); }`,
  `${head}uniform sampler2D ink; uniform float wake; in vec2 uv; out vec4 o;
void main() { o = vec4(vec3(.34, .42, .56) * texture(ink, uv).a * wake, 0); }`],

  desk: [`${head}${project} uniform float below; out vec3 p; out float reach;
void main() { vec2 q = vec2(gl_VertexID & 1, gl_VertexID >> 1) * 2. - 1.; p = vec3(q.x * 300., 0, q.y * 300.); gl_Position = project(p - vec3(0, below, 0)); reach = gl_Position.w; }`,
  `${head}${decode} uniform float below; uniform sampler2DArray floor_; uniform vec4 warp; uniform vec3 layer, at, glow; uniform float wake, eyes, tall, love, bare; uniform vec2 pulse; in vec3 p; in float reach; out vec4 o;
float shine(vec3 l, vec3 v, float a) { float n = normalize(l + v).y, d = n * n * (a * a - 1.) + 1.; return a * a / (3.14159 * d * d); }
void main() {
  vec2 q = asinh((p.xz - warp.xy) * sinh(warp.w) / warp.z) / warp.w * .5 + .5;
  vec3 c = mix(light(texture(floor_, vec3(q, layer.x)).rgb), light(texture(floor_, vec3(q, layer.y)).rgb), layer.z) * wake;
  if (bare > 0.) c = mix(c, light(texture(floor_, vec3(q, 5.)).rgb) * wake, bare);  // with everything off it, the shadows go too
  c *= mix(1., mix(.12, 1., smoothstep(-27., -9., p.z)), tall);  // behind the text on a phone
  vec3 v = normalize(at + vec3(0, below, 0) - p);
  for (float s = -1.; s < 2.; s += 2.) {  // the eyes, on the desk in front of them
    vec3 d = vec3(s * 5.28, 2.5, -4.6) - p; float far = dot(d, d); d /= sqrt(far);
    c += mix(vec3(.45, .75, 1.), vec3(.95, .10, .30), love) * eyes * smoothstep(-3.2, -5.6, p.z) * d.y * (shine(d, v, .10) * .34 + .16) / (far + 6.);
  }
  vec3 d = glow + vec3(0, .5, 0) - p; float far = dot(d, d);
  c += vec3(.25, .55, 1.) * pulse.y * .55 / (far * far * .02 + far + .8);
  o = vec4(c, reach);
}`],

  glass: [`${head}${project}${lean}${afloat} uniform vec3 low, span; layout(location = 0) in vec3 place; layout(location = 1) in vec3 normal; out vec3 p, n; out float reach;
void main() { p = low + place * span; n = normal; gl_Position = project(afloat(leaning(p), 0.)); reach = gl_Position.w; }`,
  `${head}${decode}${stars} uniform vec3 body[8], space, from; uniform float px; uniform sampler2DArray floor_; uniform vec4 warp, shape; uniform vec3 layer, la[5], lx[5], ly[5], lc[5]; uniform float wake, bright, height; uniform vec2 gaze; uniform vec3 mood; in vec3 p, n; in float reach; out vec4 o;
float heart(vec2 p) {  // from the edge of a heart about one high, with its tip at the bottom
  p.x = abs(p.x); if (p.y + p.x > 1.) return length(p - vec2(.25, .75)) - .35355;
  vec2 a = p - vec2(0, 1), b = p - .5 * max(p.x + p.y, 0.); return sqrt(min(dot(a, a), dot(b, b))) * sign(p.x - p.y);
}
float squeezed(vec2 p) {  // a > on the left and a < on the right
  p = vec2(p.x + .58, abs(p.y)); vec2 arm = vec2(1.12, .62); return length(p - arm * clamp(dot(p, arm) / dot(arm, arm), 0., 1.)) - .165;
}
void main() {
  vec3 v = normalize(from - p), m = normalize(n); if (dot(m, v) < 0.) m = -m; vec3 d = reflect(-v, m), c = vec3(.004, .006, .014) * (.35 + .65 * clamp(d.y * .6 + .4, 0., 1.));
  float first = 1e9;
  if (d.y < 0.) { first = -p.y / d.y; vec2 h = p.xz + d.xz * first; vec2 q = asinh((h - warp.xy) * sinh(warp.w) / warp.z) / warp.w * .5 + .5; c = light(texture(floor_, vec3(q, 4.)).rgb) * .10; }  // only a hint of the desk, whose shiny patches slant the same way
  if (space.x > 0.) {  // the stars, in the glass. The sun could only show in its thin rim, as a dashed line.
    vec3 w = body[0] * d.x + body[1] * d.y + body[2] * d.z; if (space.x > .5) first = 1e9;
    c = mix(c, stars(w, space.y, max(px, length(fwidth(w)) * .45), 2) * 14. * (1. - smoothstep(.012, .035, length(fwidth(w)))), space.x);
  }
  // The two lights at its sides glow softly along its edges. Their own shapes would slant down over the eyes, like an angry brow.
  vec3 turned = mix(d, body[0] * d.x + body[1] * d.y + body[2] * d.z, space.x); float strong = mix(.62, 1., space.x);
  c += strong * (vec3(.28, .88, 2.7) * smoothstep(.1, 1.1, dot(turned, vec3(-.89, -.43, -.13))) + vec3(.80, .32, 1.7) * smoothstep(.3, 1.1, dot(turned, vec3(.96, -.20, .20))));
  for (int i = 0; i < 5; i++) {
    if (i == 1 || i == 2) continue;
    vec3 k = cross(lx[i], ly[i]); float t = dot(la[i] - p, k) / dot(d, k); if (t <= 0. || t > first) continue;
    vec3 q = p + d * t - la[i]; float a = dot(q, lx[i]) / dot(lx[i], lx[i]), b = dot(q, ly[i]) / dot(ly[i], ly[i]);
    c += lc[i] * (5. - 5. * space.x) * smoothstep(1., .35, abs(a)) * smoothstep(1., .35, abs(b));
  }
  c *= (.048 + .952 * pow(1. - clamp(dot(m, v), 0., 1.), 5.)) * wake * .7 * smoothstep(-.12, -.5, m.z) * smoothstep(.5, .25, abs(m.y));  // its rim would only sparkle
  float side = gaze.x * sign(p.x);  // an eye has less room toward the edge
  vec2 e = vec2(abs(p.x) - 5.28 - (side > 0. ? side * .42 : side), p.y - height + 1.83 - gaze.y);
  float w = max(shape.x, 1e-3), x = clamp(e.x, -w, w); vec2 off;  // the nearest place on the line, in a few steps
  for (int i = 0; i < 4; i++) { off = e - vec2(x, shape.y * (.554 - (x / w) * (x / w))); float k = -2. * shape.y * x / (w * w); if (i < 3) x = clamp(x + (off.x + off.y * k) / (1. + k * k) * .8, -w, w); }
  off.y /= shape.w;
  float s = 1. + (length(off) - shape.z) / .155, big = 1.72 * mood.z;
  s = mix(s, 1. + squeezed(e - vec2(0, .1)) / .155, mood.x); s = mix(s, 1. + heart((e - vec2(0, .06)) / big + vec2(0, .54)) * big / .155, mood.y);
  float soft = max(.15, fwidth(s));
  if (p.z < 2.) c += (mix(vec3(4.05, 6.75, 9.), vec3(2.6, .13, .62), mood.y) * smoothstep(1. + soft, 1. - soft, s) + mix(vec3(.157, .262, .35), vec3(.34, .03, .11), mood.y) * exp(-max(s, 0.) * .55)) * bright;
  o = vec4(c, reach);
}`],

  shrink: [`${head}void main() { vec2 p = vec2(gl_VertexID == 1 ? 3. : -1., gl_VertexID == 2 ? 3. : -1.); gl_Position = vec4(p, 0, 1); }`,
  `${head}uniform sampler2D from; uniform vec2 px; out vec4 o;
void main() { vec2 uv = gl_FragCoord.xy * px; vec2 h = px * .5; vec3 c = texture(from, uv).rgb * 4.;
  c += texture(from, uv - h).rgb + texture(from, uv + h).rgb + texture(from, uv + vec2(h.x, -h.y)).rgb + texture(from, uv + vec2(-h.x, h.y)).rgb; o = vec4(min(c / 8., 60.), 1); }`],
  grow: [`${head}void main() { vec2 p = vec2(gl_VertexID == 1 ? 3. : -1., gl_VertexID == 2 ? 3. : -1.); gl_Position = vec4(p, 0, 1); }`,
  `${head}uniform sampler2D below, same; uniform vec2 px; out vec4 o;
void main() { vec2 uv = gl_FragCoord.xy * px; vec3 c = vec3(0);
  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) c += texture(below, uv + vec2(x, y) * px * 1.2).rgb * float((2 - abs(x)) * (2 - abs(y)));
  o = vec4(c / 16. * .62 + texture(same, uv).rgb * .38, 1); }`],
  finish: [`${head}void main() { vec2 p = vec2(gl_VertexID == 1 ? 3. : -1., gl_VertexID == 2 ? 3. : -1.); gl_Position = vec4(p, 0, 1); }`,
  `${head}uniform sampler2D scene, bloom; uniform vec2 size; uniform float seed, look, blur, focus, bend; uniform vec2 lensA, lensB; uniform vec4 lensA_, lensB_; out vec4 o;
float hash(vec2 p, float s) { vec3 q = fract(vec3(p.xyx) * .1031 + s * .0173); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
vec3 film(vec3 x) {
  vec3 own = clamp((x * (2.51 * x + .03)) / (x * (2.43 * x + .59) + .14), 0., 1.);
  x = mat3(.59719, .07600, .02840, .35458, .90834, .13383, .04823, .01566, .83777) * x;
  x = (x * (x + .0245786) - .000090537) / (x * (.983729 * x + .4329510) + .238081);
  x = clamp(mat3(1.60475, -.10208, -.00327, -.53108, 1.10813, -.07276, -.07367, -.00605, 1.07602) * x, 0., 1.);
  vec3 c = mix(own, x, .35); return clamp(mix(vec3(dot(c, vec3(.2126, .7152, .0722))), c, 1.14), 0., 1.);
}
float spread(float reach) { return blur * abs(1. / focus - 1. / max(abs(reach), .5)); }
void main() {
  vec2 uv = gl_FragCoord.xy / size, c = uv - .5; vec4 here = texture(scene, uv); vec3 x = here.rgb;
  // What shows through the headset's lenses has a negative distance. They magnify the middle and squeeze the edges, and split the colors a little there.
  if (bend > 0. && here.a < 0.) {
    vec2 a = uv - lensA, b = uv - lensB, p = vec2(dot(lensA_.xy, a), dot(lensA_.zw, a)), q = vec2(dot(lensB_.xy, b), dot(lensB_.zw, b)); bool left = dot(p, p) < dot(q, q); vec2 mid = left ? lensA : lensB, off = left ? a : b; float far = min(left ? dot(p, p) : dot(q, q), 1.);
    float k = 1. - bend * (1. - far), split = bend * .05 * far * (1. - far * .6); uv = mid + off * k; here = texture(scene, uv); vec4 red = texture(scene, mid + off * (k - split)), blue = texture(scene, mid + off * min(k + split, 1.)); x = vec3(red.r, here.g, blue.a < 0. ? blue.b : here.b);
  }
   float wide = spread(here.a);
  if (blur > 0. && wide > .6) {  // out of focus
    float total = 1.; float turn = hash(gl_FragCoord.xy, 1.) * 6.283;
    for (int i = 0; i < 20; i++) {
      float n = sqrt((float(i) + .5) / 20.) * wide, a = turn + float(i) * 2.39996; vec4 s = texture(scene, uv + vec2(cos(a), sin(a)) * n / size);
      float k = clamp(spread(s.a) - n + 1., 0., 1.); x += min(s.rgb, 4.) * k; total += k;
    }
    x /= total;
  }
  float z = mix(.03, .12, look); vec3 b = texture(bloom, uv).rgb; x = mix(x, b, z) + b * z * .8;
  x *= 1. - mix(.35, .55, look) * smoothstep(.12, .62, dot(c, c));
  x = mix(clamp(x, 0., 1.), film(x * 1.1), look);
  x = mix(1.055 * pow(x, vec3(1. / 2.4)) - .055, x * 12.92, lessThanEqual(x, vec3(.0031308)));
  float g = hash(gl_FragCoord.xy, seed) + hash(gl_FragCoord.yx, seed + 3.) - 1.; o = vec4(x + g * mix(.004, .012, look), 1);
}`],
};

/** The 3D files are packed with gzip, because GitHub Pages sends them as they are. */
export const unpacked = answer => new Response(answer.body.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer();

export async function loadScene(url) {
  const answer = await fetch(url); if (!answer.ok) throw new Error(url); const all = await unpacked(answer), bytes = new Uint8Array(all), end = bytes.indexOf(10) + 1;
  const about = JSON.parse(new TextDecoder().decode(bytes.subarray(0, end))); let at = end;
  const take = (Kind, count) => { const list = new Kind(all, at, count); at += list.byteLength; return list; };
  about.places = take(Uint16Array, about.corners * 4); about.colors = take(Uint32Array, about.corners * 5); about.order = take(Uint32Array, about.indices);
  about.glassPlaces = take(Uint16Array, about.glassCorners * 8); about.glassOrder = take(Uint32Array, about.glass); about.floor = take(Uint32Array, about.desk.size ** 2 * 6); return about;
}
