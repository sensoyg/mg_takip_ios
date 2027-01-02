import * as T from "three";
import { V, group, box, put, paint, flat, shadow, decode } from "./geometry.js";
import { chargingScene, batteryLayer } from "./charging.js";

const scene = new T.Scene(),
  camera = new T.OrthographicCamera(-3, 3, 2, -2, 0.02, 60);
const renderer = new T.WebGLRenderer({
  antialias: true,
  alpha: false,
  powerPreference: "low-power",
});
const canvas = renderer.domElement;
document.body.appendChild(canvas);
renderer.localClippingEnabled = true;
renderer.setPixelRatio(Math.min(2, window.devicePixelRatio));
const stage = document.createElement("canvas");
stage.width = 512;
stage.height = 256;
const ctx = stage.getContext("2d"),
  grad = ctx.createLinearGradient(0, 0, 0, 256);
for (const [at, color] of [
  [0, "#c9daf7"],
  [0.32, "#677488"],
  [0.48, "#202833"],
  [0.55, "#505968"],
  [1, "#101820"],
])
  grad.addColorStop(at, color);
ctx.fillStyle = grad;
ctx.fillRect(0, 0, 512, 256);
for (const [x, y, w, h] of [
  [8, 56, 132, 21],
  [170, 75, 34, 56],
  [266, 44, 195, 25],
  [338, 103, 120, 6],
  [6, 114, 92, 4],
]) {
  ctx.fillStyle = "#ffffff";
  ctx.fillRect(x, y, w, h);
}
const env = new T.CanvasTexture(stage);
env.mapping = T.EquirectangularReflectionMapping;
env.colorSpace = T.SRGBColorSpace;
scene.environment = env;
scene.environmentIntensity = 1.24;
scene.add(new T.HemisphereLight(0xecf5ff, 0x454966, 1.18));
for (const [x, y, z, i] of [
  [-4, 5, -3, 2],
  [4, 3, 3, 2.5],
  [-3, 2, 5, 0.82],
]) {
  const l = new T.DirectionalLight(0xf5f8ff, i);
  l.position.set(x, y, z);
  scene.add(l);
}
const floorCanvas = document.createElement("canvas");
floorCanvas.width = floorCanvas.height = 256;
const fc = floorCanvas.getContext("2d"),
  fade = fc.createRadialGradient(128, 128, 0, 128, 128, 126);
fade.addColorStop(0, "#434955");
fade.addColorStop(0.5, "#242830");
fade.addColorStop(1, "#000");
fc.fillStyle = fade;
fc.fillRect(0, 0, 256, 256);
const floorTex = new T.CanvasTexture(floorCanvas);
floorTex.colorSpace = T.SRGBColorSpace;
put(
  scene,
  new T.PlaneGeometry(10, 11),
  new T.MeshBasicMaterial({ map: floorTex }),
  0,
  -0.005,
  0,
).rotation.x = -Math.PI / 2;
shadow(scene, 0, 0, 3.12, 6.8);
for (const x of [-0.79, 0.79])
  for (const z of [-1.27, 1.47]) shadow(scene, x, z, 0.74, 1.1);
const body = paint(0x8798b3, 0.59, 0.238);
const materials = {
  body,
  glass: paint(0x172533, 0.54, 0.134),
  window: paint(0x0e1725),
  roof: paint(0x101623, 0.42, 0.14),
  light: paint(0x646f76),
  led: flat(0xecf9ff),
  lens: paint(0x232f3c, 0.5, 0.13),
  tail: paint(0xbc0617),
  red: paint(0x970321, 0.24, 0.18),
  chrome: paint(0xc7d5e2, 0.73, 0.22),
  spokes: paint(0xc6cbd1, 0.71, 0.27),
  tire: paint(0x17191c, 0.01, 0.87),
  rim: paint(0x191d24, 0.64, 0.33),
  disc: paint(0x545963, 0.5),
  caliper: paint(0x4f5357),
  cabin: paint(0x20252c, 0.06, 0.7),
  pillar: paint(0x131820),
  dark: paint(0x191d23, 0.18, 0.48),
  badge: paint(0xb6c6d8, 0.6),
  trim: paint(0x717984, 0.61),
  plate: paint(0x191d23),
  mirror: paint(0x171a20),
  grille: paint(0x0c1117),
  floor: paint(0x1a2026),
};
for (const key of ["lens", "red"]) {
  const m = materials[key];
  m.opacity = 0.44;
  m.transparent = true;
  m.depthWrite = false;
}
const animatedCharge = chargingScene(scene, body),
  battery = batteryLayer(scene);
const roofCut = [new T.Plane(V(0, -1, 0), 1.165)];
const wheels = group(scene);
for (const x of [-0.922, 0.922])
  for (const z of [-1.27, 1.467]) {
    const wheel = group(wheels, x, 0.365, z);
    wheel.rotation.y = x > 0 ? Math.PI / 2 : -Math.PI / 2;
    put(
      wheel,
      new T.CylinderGeometry(0.266, 0.266, 0.014, 48),
      materials.rim,
    ).rotation.x = Math.PI / 2;
    for (let j = 0; j < 10; j++) {
      const spoke = group(wheel);
      spoke.rotation.z = (j * Math.PI) / 5;
      box(
        spoke,
        materials.chrome,
        [0, 0.152, 0.017],
        [0.034, 0.21, 0.022],
        0.008,
      ).rotation.z = 0.17;
    }
    put(
      wheel,
      new T.TorusGeometry(0.261, 0.008, 6, 48),
      materials.spokes,
      0,
      0,
      0.015,
    );
    put(
      wheel,
      new T.CylinderGeometry(0.063, 0.063, 0.04, 32),
      materials.rim,
      0,
      0,
      0.03,
    ).rotation.x = Math.PI / 2;
  }
const seats = group(scene),
  heat = [];
for (const x of [-0.384, 0.384]) {
  const leather = paint(0x475264, 0.04, 0.72);
  box(seats, leather, [x, 0.86, 0.025], [0.503, 0.173, 0.516], 0.077);
  box(
    seats,
    leather,
    [x, 0.98, 0.315],
    [0.507, 0.492, 0.131],
    0.057,
  ).rotation.x = 0.21;
  box(seats, leather, [x, 1.211, 0.381], [0.277, 0.169, 0.12], 0.055);
  for (const side of [-1, 1])
    box(
      seats,
      leather,
      [x + side * 0.201, 0.915, 0.06],
      [0.08, 0.094, 0.431],
      0.038,
    );
  for (let i = 0; i < 5; i++)
    box(
      seats,
      materials.cabin,
      [x, 0.95, -0.081 + i * 0.067],
      [0.3, 0.011, 0.012],
      0.004,
    );
  heat.push(leather);
}
const steering = paint(0x16191d, 0.12, 0.55);
put(
  seats,
  new T.TorusGeometry(0.162, 0.023, 10, 40),
  steering,
  -0.384,
  1.075,
  -0.509,
).rotation.x = -1.27;
box(seats, steering, [-0.384, 1.078, -0.509], [0.285, 0.033, 0.051]);
heat.push(steering);
const wind = group(seats);
const flows = [];
for (const x of [-0.53, -0.32, 0.32, 0.53]) {
  const path = new T.CatmullRomCurve3([
    V(x * 0.68, 1.103, -0.81),
    V(x, 1.229, -0.415),
    V(x, 1.28, 0.085),
    V(x * 0.82, 1.234, 0.68),
  ]);
  for (let i = 0; i < 3; i++) {
    const m = flat(0x5ac8fa);
    m.transparent = true;
    m.depthWrite = false;
    const g = new T.TubeGeometry(path, 48, 0.011, 6, false);
    const mesh = put(wind, g, m);
    mesh.renderOrder = 5;
    flows.push({ m, g, offset: i / 3 });
  }
}
let state = {},
  loaded = false,
  active = false,
  last = 0,
  raf = 0,
  pose = null,
  startPose,
  to,
  started = 0,
  until = 0;

function setMaterials() {
  const climate = state.page === "climate",
    pack = state.page === "battery";
  for (const [name, m] of Object.entries(materials)) {
    const tire = ["rim", "spokes", "tire", "caliper", "disc"].includes(name);
    const ghost = pack && !tire;
    const glass = ["glass", "roof", "window"].includes(name);
    const opacity = ghost
      ? name === "body"
        ? 0.21
        : 0.095
      : climate && glass
        ? 0.052
        : ["red", "lens"].includes(name)
          ? 0.44
          : 1;
    const clip =
      climate &&
      ["body", "pillar", "trim", "dark", "mirror", "grille"].includes(name)
        ? roofCut
        : null;
    if (m.transparent !== opacity < 1 || m.clippingPlanes !== clip)
      m.needsUpdate = true;
    m.opacity = opacity;
    m.transparent = opacity < 1;
    m.depthWrite = opacity === 1;
    m.clippingPlanes = clip;
    m.side = ghost ? T.FrontSide : T.DoubleSide;
    if (ghost) m.forceSinglePass = true;
  }
  body.color.set(state.color);
  wheels.visible = state.wheels === 1;
  materials.spokes.color.set(state.wheels === 2 ? 0x39404c : 0xc6cbd1);
  seats.visible = climate;
  wind.visible = climate && state.climate;
  battery(state);
}
function preset(page) {
  if (page === "control" || page === "climate")
    return [0, 1.565, 4.82, 0, 0.81, 0];
  if (page === "battery") return [-1.04, 1.01, 5.38, 0, 0.55, 0];
  if (state.plugged && state.kind)
    return [-1.13, 0.36, 6.85, -0.36, 0.68, 0.68];
  if (page === "charge") return [-0.87, 0.4, 5.37, 0, 0.74, 0];
  return [-2.19, 0.3, 5.29, 0, 0.721, 0];
}
function schedule() {
  if (active && loaded && !raf && !document.hidden)
    raf = requestAnimationFrame(frame);
}
function move(next, instant = false) {
  startPose = pose || next;
  to = next;
  started = performance.now();
  until = started + (instant || state.reduce ? 0 : 710);
  if (until === started) {
    pose = next;
    until = 0;
  }
  schedule();
}
function frame(now) {
  raf = 0;
  if (
    !active ||
    document.hidden ||
    !loaded ||
    !canvas.clientWidth ||
    !canvas.clientHeight
  )
    return;
  const moving = until > 0;
  if (moving) {
    const f = Math.min(1, Math.max(0, (now - started) / (until - started))),
      k = f * f * (3 - 2 * f);
    pose = to.map((a, i) => startPose[i] + (a - startPose[i]) * k);
    if (f === 1) until = 0;
  }
  const animated =
    !state.reduce &&
    (wind.visible ||
      heat.some((_, i) => seats.visible && state.heat[i] > 0) ||
      (state.charging &&
        (state.page === "battery" ||
          (state.kind && ["home", "charge"].includes(state.page)))));
  if (animated || until) schedule();
  if (animated && !moving && now - last < 32) return;
  last = now;
  const t = state.reduce ? 0 : now * 0.001;
  animatedCharge(state, t);
  heat.forEach((m, i) => {
    const level = state.heat[i];
    m.emissive.setHex(0xff570a);
    m.emissiveIntensity =
      level > 0 ? (0.1 + 0.137 * level) * (0.89 + 0.11 * Math.sin(t * 3)) : 0;
  });
  if (wind.visible)
    for (const { m, g, offset } of flows) {
      const p = (offset + t * 0.39) % 1;
      m.opacity = 0.79 * Math.sin(Math.PI * p);
      m.color.set(state.warm ? 0xff925c : 0x78c6ef);
      g.setDrawRange(Math.floor(p * 38) * 36, 10 * 36);
    }
  const [angle, tilt, size, x, y, z] = pose,
    aspect = canvas.clientWidth / Math.max(canvas.clientHeight, 1);
  const top = state.page === "control" || state.page === "climate";
  const h = top
    ? Math.max(size, (size * 0.49) / aspect)
    : Math.max(
        size / aspect,
        size * (state.page === "battery" ? 0.74 : state.plugged ? 0.54 : 0.56),
      );
  camera.left = (-h * aspect) / 2;
  camera.right = -camera.left;
  camera.top = h / 2;
  camera.bottom = -h / 2;
  camera.position.set(
    x + 10 * Math.sin(angle) * Math.cos(tilt),
    y + 10 * Math.sin(tilt),
    z + 10 * Math.cos(angle) * Math.cos(tilt),
  );
  camera.lookAt(x, y, z);
  camera.updateProjectionMatrix();
  renderer.render(scene, camera);
  if (!window.mgRendered)
    window.webkit?.messageHandlers?.vehicleReady?.postMessage(true);
  window.mgRendered = true;
}
function resize() {
  if (canvas.clientWidth && canvas.clientHeight)
    renderer.setSize(canvas.clientWidth, canvas.clientHeight, false);
  schedule();
}
new ResizeObserver(resize).observe(canvas);
document.addEventListener("visibilitychange", schedule);
window.mgLoad = (encoded) => {
  const bytes = Uint8Array.from(atob(encoded), (ch) => ch.charCodeAt(0));
  for (const { tag, g } of decode(bytes.buffer))
    put(scene, g, materials[tag] || materials.dark);
  loaded = true;
  resize();
};
window.mgSet = (value, prev) => {
  const reset =
    state.page !== value.page ||
    state.plugged !== value.plugged ||
    state.kind !== value.kind;
  state = value;
  active = value.active;
  setMaterials();
  if (reset || !pose) {
    if (!pose && prev && prev !== state.page) pose = preset(prev);
    move(preset(state.page), !pose);
  }
  schedule();
};
window.mgPause = () => {
  active = false;
  cancelAnimationFrame(raf);
  raf = 0;
};
let points = new Map(),
  tap = 0,
  distance = 0;
function gap() {
  let [a, b] = points.values();
  return Math.hypot(a.x - b.x, a.y - b.y);
}
canvas.onpointerdown = (e) => {
  if (!pose) return;
  canvas.setPointerCapture(e.pointerId);
  points.set(e.pointerId, { x: e.clientX, y: e.clientY });
  if (points.size === 2) {
    distance = gap();
    tap = 0;
  } else {
    const t = performance.now();
    if (tap && t - tap < 320) {
      move(preset(state.page));
      tap = 0;
    } else tap = t;
  }
};
canvas.onpointermove = (e) => {
  if (!points.has(e.pointerId) || !pose) return;
  const old = points.get(e.pointerId),
    dx = e.clientX - old.x,
    dy = e.clientY - old.y;
  points.set(e.pointerId, { x: e.clientX, y: e.clientY });
  if (!dx && !dy) return;
  until = 0;
  tap = 0;
  if (points.size === 2) {
    const d = gap();
    pose[2] = T.MathUtils.clamp((pose[2] * distance) / Math.max(d, 1), 1.82, 8);
    distance = d;
  } else {
    pose[0] -= dx * 0.012;
    pose[1] = T.MathUtils.clamp(pose[1] + dy * 0.008, 0.058, 1.565);
  }
  schedule();
};
canvas.onpointerup = canvas.onpointercancel = (e) => points.delete(e.pointerId);
canvas.onwebglcontextlost = (e) => {
  e.preventDefault();
  window.webkit?.messageHandlers?.vehicleError?.postMessage("unavailable");
};
