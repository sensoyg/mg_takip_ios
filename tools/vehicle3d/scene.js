import * as T from "three";
import { batchRigidParts, V, group, box, put, paint, flat, shadow, decode } from "./geometry.js";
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
renderer.setPixelRatio(Math.min(3, window.devicePixelRatio));
const stage = document.createElement("canvas");
stage.width = 1024;
stage.height = 512;
const ctx = stage.getContext("2d");
ctx.scale(2, 2);
const grad = ctx.createLinearGradient(0, 0, 0, 256);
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
  [8, 56, 132, 10],
  [170, 75, 34, 56],
  [266, 44, 195, 12],
  [338, 103, 120, 6],
  [6, 114, 92, 4],
]) {
  ctx.fillStyle = "#d7dfe5";
  ctx.fillRect(x, y, w, h);
}
const env = new T.CanvasTexture(stage);
env.mapping = T.EquirectangularReflectionMapping;
env.colorSpace = T.SRGBColorSpace;
scene.environment = env;
scene.environmentIntensity = 0.9;
scene.add(new T.HemisphereLight(0xecf5ff, 0x454966, 1.18));
for (const [x, y, z, i] of [
  [-4, 4, -3, 1.42],
  [4, 2, 2.1, 1.28],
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
fade.addColorStop(0, "#474b50");
fade.addColorStop(0.5, "#25282b");
fade.addColorStop(1, "#000");
fc.fillStyle = fade;
fc.fillRect(0, 0, 256, 256);
const floorTex = new T.CanvasTexture(floorCanvas);
floorTex.colorSpace = T.SRGBColorSpace;
const ground = put(
  scene,
  new T.PlaneGeometry(10, 11),
  new T.MeshBasicMaterial({ map: floorTex }),
  0,
  -0.005,
  0,
);
ground.rotation.x = -Math.PI / 2;
shadow(scene, 0, 0, 3.12, 6.8);
for (const x of [-0.79, 0.79])
  for (const z of [-1.27, 1.47]) shadow(scene, x, z, 0.74, 1.1);
// A small, softly filtered reflection pass for the parked hero only.
const stageMeshes = scene.children.filter((o) => o.isMesh);
const reflectedCamera = new T.OrthographicCamera();
const reflection = new T.WebGLRenderTarget(384, 192);
const sheen = new T.MeshBasicMaterial({
  map: reflection.texture,
  transparent: true,
  depthWrite: false,
});
sheen.onBeforeCompile = (shader) => {
  shader.fragmentShader = shader.fragmentShader.replace(
    "#include <map_fragment>",
    `
 vec2 uv = vec2(vMapUv.x,1.-vMapUv.y);
 vec2 delta = vec2(0.003,0.008);
 vec4 color = texture2D(map,uv)*.36;
 color += .16*(texture2D(map,uv+delta)+texture2D(map,uv-delta)+texture2D(map,uv+vec2(delta.x,-delta.y))+texture2D(map,uv+vec2(-delta.x,delta.y)));
 diffuseColor = vec4(color.rgb*.37,color.a*.23*smoothstep(.01,.24,vMapUv.y));
 `,
  );
  shader.vertexShader = shader.vertexShader.replace(
    "#include <project_vertex>",
    "gl_Position=vec4(position.xy,0.999,1.);",
  );
};
const mirror = put(scene, new T.PlaneGeometry(2, 2), sheen);
mirror.frustumCulled = false;
mirror.renderOrder = -4;
ground.material.depthWrite = false;
ground.renderOrder = -10;
let reflectionKey = "";
function drawReflection(angle, tilt, x, y, z) {
  mirror.visible = state.page === "home" && !state.plugged && tilt < 0.69;
  if (!mirror.visible) return;
  const key = [...pose, camera.right, state.color, state.wheels].join(",");
  if (key === reflectionKey) return;
  reflectionKey = key;
  reflectedCamera.copy(camera);
  reflectedCamera.position.y *= -1;
  reflectedCamera.up.set(
    Math.sin(angle) * Math.sin(tilt),
    Math.cos(tilt),
    Math.cos(angle) * Math.sin(tilt),
  );
  reflectedCamera.lookAt(x, -y, z);
  mirror.visible = false;
  for (const mesh of stageMeshes) mesh.visible = false;
  renderer.setRenderTarget(reflection);
  renderer.setClearColor(0, 0);
  renderer.render(scene, reflectedCamera);
  renderer.setRenderTarget(null);
  renderer.setClearColor(0, 1);
  for (const mesh of stageMeshes) mesh.visible = true;
  mirror.visible = true;
}
const body = paint(0x8798b3, 0.72, 0.225);
const materials = {
  body,
  glass: paint(0x11171e, 0.4, 0.114),
  window: paint(0x0e1725),
  roof: paint(0x0b1016, 0.52, 0.225),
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
  heat = [],
  wind = group(seats),
  flows = [];
const plastic = paint(0x14171d, 0.16, 0.54),
  leather = paint(0x343942, 0.1, 0.56),
  edge = paint(0x5d6370, 0.28, 0.45),
  darkMat = paint(0x080a10, 0.1, 0.79),
  metal = paint(0x939ca8, 0.68, 0.29),
  strip = flat(0x78cedd),
  belt = paint(0xae2017);
function pad(parent, m, x, y, z, w, h, d, r = 0.04) {
  return box(parent, m, [x, y, z], [w, h, d], r);
}
function circle(parent, m, x, y, z, r, h) {
  return put(parent, new T.CylinderGeometry(r, r, h, 32), m, x, y, z);
}
function pipe(parent, m, pts, r) {
  const path = new T.CatmullRomCurve3(pts.map((p) => V(...p)));
  return put(parent, new T.TubeGeometry(path, 24, r, 6), m);
}
function panelMat() {
  const c = document.createElement("canvas");
  c.width = 256;
  c.height = 384;
  const a = c.getContext("2d");
  a.fillStyle = "#444a54";
  a.fillRect(0, 0, 256, 384);
  for (let i = 0; i < 256; i += 7)
    for (let j = 0; j < 384; j += 7) {
      a.fillStyle = "#23252b";
      a.fillRect(i, j, 3, 3);
    }
  for (let i = 0; i < 384; i += 64) {
    a.strokeStyle = "#252935";
    a.lineWidth = 6;
    a.beginPath();
    a.moveTo(0, i);
    a.quadraticCurveTo(128, i + 20, 256, i);
    a.stroke();
    a.strokeStyle = "#808796";
    a.lineWidth = 2;
    a.stroke();
  }
  const tex = new T.CanvasTexture(c);
  tex.colorSpace = T.SRGBColorSpace;
  const m = paint(0xffffff, 0.06, 0.67);
  m.map = tex;
  const glow = a.createRadialGradient(128, 190, 10, 128, 190, 198);
  glow.addColorStop(0, "#fff1a2");
  glow.addColorStop(0.55, "#fc6011");
  glow.addColorStop(1, "#090000");
  const mask = document.createElement("canvas");
  mask.width = 256;
  mask.height = 384;
  const g = mask.getContext("2d");
  g.fillStyle = glow;
  g.fillRect(0, 0, 256, 384);
  for (let j = 0; j < 384; j += 64) {
    g.fillStyle = "#562415";
    g.fillRect(0, j + 6, 256, 5);
  }
  m.emissiveMap = new T.CanvasTexture(mask);
  return m;
}
pad(seats, darkMat, 0, 0.61, 0.23, 1.56, 0.13, 2.46, 0.065);
pad(seats, plastic, 0, 0.91, -0.878, 1.54, 0.29, 0.39, 0.09);
pad(seats, leather, 0, 1.048, -0.919, 1.53, 0.053, 0.25, 0.026);
pad(seats, metal, 0, 1.031, -0.78, 1.45, 0.012, 0.024);
pad(seats, strip, 0, 1.028, -0.756, 1.4, 0.009, 0.008);
for (const x of [-0.63, -0.18, 0.18, 0.63]) {
  pad(seats, darkMat, x, 1.06, -0.795, 0.141, 0.03, 0.06);
  for (let i = -1; i <= 1; i++)
    pad(seats, edge, x, 1.078, -0.795 + i * 0.013, 0.113, 0.007, 0.006);
}
function display(x, y, z, w, h) {
  const screen = group(seats, x, y, z);
  screen.rotation.x = -0.73;
  pad(screen, plastic, 0, 0, 0, w, h, 0.028, 0.012);
  pad(screen, darkMat, 0, 0, 0.016, w - 0.017, h - 0.017, 0.008);
  for (let i = 0; i < 3; i++)
    pad(
      screen,
      i ? edge : strip,
      -w * 0.22,
      h * (0.23 - i * 0.22),
      0.022,
      w * (0.29 - i * 0.047),
      0.008,
      0.003,
    );
  pad(screen, paint(0x376080), w * 0.19, 0, 0.022, w * 0.35, h * 0.62, 0.005);
}
display(0, 1.13, -0.806, 0.293, 0.157);
display(-0.398, 1.097, -0.757, 0.227, 0.092);
pad(seats, plastic, 0, 0.82, -0.058, 0.23, 0.286, 1.07, 0.065);
pad(seats, metal, 0, 0.977, -0.371, 0.231, 0.039, 0.427, 0.019);
pad(seats, darkMat, 0, 0.997, -0.371, 0.217, 0.024, 0.406);
circle(seats, metal, 0, 1.032, -0.377, 0.063, 0.051);
circle(seats, plastic, 0, 1.061, -0.377, 0.055, 0.009);
pad(seats, strip, 0, 1.067, -0.411, 0.008, 0.004, 0.019);
for (let x of [-0.06, 0.06]) {
  circle(seats, edge, x, 0.969, -0.075, 0.054, 0.012);
  circle(seats, darkMat, x, 0.978, -0.075, 0.048, 0.012);
}
pad(seats, leather, 0, 0.998, 0.232, 0.22, 0.12, 0.389, 0.055);
for (const sign of [-1, 1]) {
  const s = group(seats, sign * 0.408, 0, 0),
    p = panelMat();
  heat.push(p);
  pad(seats, plastic, 0.769 * sign, 0.862, 0.2, 0.102, 0.419, 2.05, 0.05);
  for (let z of [-0.196, 0.757]) {
    pad(seats, leather, 0.738 * sign, 1.05, z, 0.088, 0.073, 0.616);
    pad(seats, metal, 0.72 * sign, 1.084, z - 0.125, 0.036, 0.02, 0.146);
  }
  pad(s, plastic, 0, 0.786, 0.006, 0.518, 0.203, 0.55, 0.093);
  pad(s, p, 0, 0.889, -0.051, 0.343, 0.119, 0.427, 0.05).rotation.x = 0.095;
  const back = group(s, 0, 0.84, 0.173);
  back.rotation.x = 0.37;
  pad(back, plastic, 0, 0.21, 0, 0.496, 0.53, 0.131, 0.065);
  pad(back, p, 0, 0.212, -0.058, 0.329, 0.431, 0.09, 0.044);
  for (let d of [-1, 1]) {
    pad(
      s,
      leather,
      d * 0.203,
      0.919,
      -0.036,
      0.114,
      0.145,
      0.467,
      0.056,
    ).rotation.y = -0.065 * d;
    pad(
      back,
      leather,
      d * 0.192,
      0.215,
      -0.067,
      0.124,
      0.475,
      0.158,
      0.06,
    ).rotation.z = 0.085 * d;
    pipe(
      s,
      edge,
      [
        [d * 0.173, 0.96, -0.239],
        [d * 0.157, 0.984, -0.157],
        [d * 0.15, 0.98, 0.105],
      ],
      0.004,
    );
    pipe(
      back,
      edge,
      [
        [d * 0.14, 0.031, -0.122],
        [d * 0.152, 0.238, -0.132],
        [d * 0.126, 0.398, -0.119],
      ],
      0.004,
    );
    circle(back, metal, d * 0.071, 0.489, 0, 0.01, 0.114);
  }
  pad(back, leather, 0, 0.578, -0.019, 0.289, 0.183, 0.155, 0.067);
  pad(back, edge, 0, 0.578, -0.018, 0.291, 0.185, 0.009);
  pad(s, belt, -sign * 0.274, 0.909, 0.129, 0.034, 0.048, 0.066);
  pad(seats, plastic, sign * 0.323, 0.781, 0.902, 0.662, 0.21, 0.495, 0.083);
  pad(
    seats,
    leather,
    sign * 0.323,
    0.938,
    1.103,
    0.67,
    0.33,
    0.151,
    0.07,
  ).rotation.x = 0.31;
  pad(seats, panelMat(), sign * 0.436, 0.868, 0.851, 0.328, 0.077, 0.353);
  pad(seats, leather, sign * 0.451, 1.154, 1.17, 0.259, 0.138, 0.152, 0.066);
}
pad(seats, plastic, 0, 1.029, 1.397, 1.32, 0.084, 0.35);
pad(seats, leather, 0, 1.123, 1.158, 0.21, 0.121, 0.123);
const wheel = group(seats, -0.408, 1.094, -0.488);
wheel.rotation.x = -0.94;
const rim = paint(0x17191f);
heat.push(rim);
put(wheel, new T.TorusGeometry(0.173, 0.021, 10, 62), rim).scale.y = 0.915;
for (let d of [-1, 1]) {
  pad(wheel, metal, 0.108 * d, -0.009, 0, 0.124, 0.061, 0.024).rotation.z =
    d * 0.11;
  pad(wheel, plastic, 0.11 * d, -0.005, 0.012, 0.092, 0.047, 0.021);
  for (let i = -1; i <= 1; i++)
    pad(wheel, edge, 0.108 * d + 0.016 * i, 0, 0.026, 0.009, 0.012, 0.004);
}
pad(wheel, metal, 0, -0.1, 0, 0.045, 0.115, 0.019);
pad(wheel, plastic, 0, 0, 0.017, 0.144, 0.113, 0.053, 0.026);
put(wheel, new T.TorusGeometry(0.029, 0.004, 6, 8), metal, 0, 0, 0.046);
for (const x of [-0.63, -0.18, 0.18, 0.63]) {
  const ribbon = new T.PlaneGeometry(1, 1, 22, 44),
    pos = ribbon.attributes.position,
    uv = ribbon.attributes.uv;
  for (let i = 0; i < pos.count; i++) {
    const u = uv.getX(i) - 0.5,
      v = uv.getY(i);
    pos.setXYZ(
      i,
      x + (0.4 * Math.sign(x) - x) * v * 0.72 + u * (0.095 + 0.245 * v),
      1.116 + 0.175 * Math.sin(v * Math.PI) + 0.102 * v,
      -0.785 + 1.14 * v,
    );
  }
  const m = new T.ShaderMaterial({
    transparent: true,
    side: T.DoubleSide,
    depthWrite: false,
    uniforms: { clock: { value: 0 }, tint: { value: new T.Color() } },
    vertexShader:
      "varying vec2 st; void main(){st=uv;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}",
    fragmentShader: `varying vec2 st; uniform float clock; uniform vec3 tint;
 void main(){
 float x=st.x,y=st.y; float v=y*2.2-clock;
 float ray=pow(0.5+0.5*cos(31.416*x+.36*sin(5.*y+clock)),15.);
 float pulse=.6+.4*sin(6.283*v+x*2.);
 float fade=sin(3.14159*x)*smoothstep(0.,.1,y)*pow(1.-y,1.22);
 gl_FragColor=vec4(tint,fade*(.45+ray*.78)*pulse);
 }`,
  });
  put(wind, ribbon, m).renderOrder = 6;
  flows.push(m);
}
pad(seats, plastic, 0, 0.85, 1.66, 1.44, 0.26, 0.65, 0.095);
pad(seats, darkMat, 0, 0.988, 1.69, 1.28, 0.024, 0.47);
for (let i = -1; i <= 1; i++)
  pad(seats, leather, i * 0.35, 0.995, 1.72, 0.012, 0.017, 0.34);
pad(seats, leather, 0, 1.156, 1.163, 0.216, 0.144, 0.13);
for (let d of [-1, 1]) {
  const sh = group(seats, d * 0.402, 0.691, 0.06);
  shadow(sh, 0, 0, 0.85, 1.23);
  pad(seats, plastic, d * 0.64, 0.764, 1.035, 0.182, 0.29, 0.723, 0.079);
  pad(seats, leather, d * 0.633, 0.892, 0.896, 0.114, 0.118, 0.369, 0.052);
  pad(seats, leather, d * 0.247, 0.898, 0.889, 0.07, 0.088, 0.358, 0.034);
  pad(seats, belt, d * 0.215, 0.95, 0.958, 0.038, 0.025, 0.051);
  pipe(
    seats,
    edge,
    [
      [d * 0.07, 1.05, 0.106],
      [d * 0.077, 1.058, 0.198],
      [d * 0.07, 1.05, 0.35],
    ],
    0.003,
  );
  pad(seats, plastic, d * 0.394, 0.693, -0.468, 0.415, 0.04, 0.361);
}
batchRigidParts(seats);
batchRigidParts(wheels);
let state = {},
  loaded = false,
  active = false,
  last = 0,
  raf = 0,
  pose = null,
  startPose,
  to,
  startOnFrame = false,
  started = 0,
  until = 0;

function setMaterials() {
  const climate = state.page === "climate",
    pack = state.page === "battery";
  for (const [name, m] of Object.entries(materials)) {
    m.visible = name !== "cabin" && !(climate && name === "floor");
    const tire = ["rim", "spokes", "tire", "caliper", "disc"].includes(name);
    const ghost = pack && !tire;
    const glass = ["glass", "roof", "window"].includes(name);
    const opacity = ghost
      ? name === "body"
        ? 0.21
        : 0.095
      : climate && glass
        ? 0.052
        : name === "glass"
          ? 0.59
          : name === "window"
            ? 0.27
            : ["red", "lens"].includes(name)
              ? 0.44
              : 1;
    const clip =
      climate &&
      ["body", "pillar", "trim", "dark", "mirror", "grille"].includes(name)
        ? roofCut
        : null;
    if (m.transparent !== (opacity < 1) || m.clippingPlanes !== clip)
      m.needsUpdate = true;
    m.opacity = opacity;
    m.transparent = opacity < 1;
    m.depthWrite = opacity === 1;
    m.clippingPlanes = clip;
    m.side = ghost || (glass && name !== "roof") ? T.FrontSide : T.DoubleSide;
    if (ghost) m.forceSinglePass = true;
  }
  body.color.set(state.color);
  wheels.visible = state.wheels === 1;
  materials.spokes.color.set(state.wheels === 2 ? 0x39404c : 0xc6cbd1);
  seats.visible = !pack;
  wind.visible = climate && state.climate;
  battery(state);
}
function preset(page) {
  if (page === "climate") return [0, Math.PI / 2, 4.7, 0, 0.86, 0];
  if (page === "control") return [0, 1.565, 4.82, 0, 0.81, 0];
  if (page === "battery") return [-1.04, 1.01, 5.38, 0, 0.55, 0];
  if (state.plugged && state.kind)
    return [-1.13, 0.36, 6.85, -0.36, 0.68, 0.68];
  if (page === "charge") return [-0.87, 0.4, 5.37, 0, 0.74, 0];
  return [-2.31, 0.32, 5.58, 0, 0.69, 0];
}
function schedule() {
  if (active && loaded && !raf && !document.hidden)
    raf = requestAnimationFrame(frame);
}
function move(next, instant = false) {
  startPose = (pose || next).slice();
  // Use the shortest orbit after a manual spin, even after several turns.
  const delta = startPose[0] - next[0];
  startPose[0] = next[0] + Math.atan2(Math.sin(delta), Math.cos(delta));
  to = next;
  started = performance.now();
  until = started + (instant || state.reduce ? 0 : 710);
  startOnFrame = until !== started;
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
    // Reattaching a WKWebView may delay the first frame. Do not skip the
    // beginning of the camera move while the host is offscreen.
    if (startOnFrame) {
      started = now;
      until = started + 710;
      startOnFrame = false;
    }
    const f = Math.min(1, Math.max(0, (now - started) / (until - started))),
      k = f * f * (3 - 2 * f);
    pose = to.map((a, i) => startPose[i] + (a - startPose[i]) * k);
    if (state.page === "climate") {
      // Pull back as the camera rises, including when entering from the top view.
      pose[2] += 0.62 * Math.sin(Math.PI * k);
    }
    if (f === 1) {
      pose = to.slice();
      until = 0;
    }
  }
  const animated =
    !state.reduce &&
    (wind.visible ||
      heat.some((_, i) => state.page === "climate" && state.heat[i] > 0) ||
      (state.charging &&
        (state.page === "battery" ||
          (state.kind && ["home", "charge"].includes(state.page)))));
  if (animated || until) schedule();
  if (animated && !moving && !points.size && now - last < 32) return;
  last = now;
  const t = state.reduce ? 0 : now * 0.001;
  animatedCharge(state, t);
  heat.forEach((m, i) => {
    const level = state.page === "climate" ? state.heat[i] : 0;
    m.emissive.setHex(0xff7922);
    m.emissiveIntensity =
      level > 0 ? (0.17 + 0.244 * level) * (0.89 + 0.11 * Math.sin(t * 3)) : 0;
  });
  for (const m of flows) {
    m.uniforms.clock.value = t * 0.83;
    m.uniforms.tint.value.setRGB(
      ...(state.warm ? [1, 0.54, 0.21] : [0.36, 0.83, 1]),
    );
  }
  const [angle, tilt, size, x, y, z] = pose,
    aspect = canvas.clientWidth / Math.max(canvas.clientHeight, 1);
  const top = state.page === "control" || state.page === "climate";
  let h = top
    ? Math.max(size, (size * 0.49) / aspect)
    : Math.max(
        size / aspect,
        size * (state.page === "battery" ? 0.74 : state.plugged ? 0.54 : 0.56),
      );
  // Keep both lower and overhead poses in frame while changing aspect ratio.
  if (moving) {
    const overhead = Math.sin(tilt) ** 2;
    const fit = Math.max(
      size * (0.55 + 0.45 * overhead),
      (size * (1 - 0.51 * overhead)) / aspect,
    );
    const progress = until
      ? Math.min(1, Math.max(0, (now - started) / 710))
      : 1;
    h += (fit - h) * (1 - progress * progress * (3 - 2 * progress));
  }
  camera.left = (-h * aspect) / 2;
  camera.right = -camera.left;
  camera.top = h / 2;
  camera.bottom = -h / 2;
  camera.position.set(
    x + 10 * Math.sin(angle) * Math.cos(tilt),
    y + 10 * Math.sin(tilt),
    z + 10 * Math.cos(angle) * Math.cos(tilt),
  );
  // Orbit tangent stays continuous even at the exact overhead pose.
  camera.up.set(
    -Math.sin(angle) * Math.sin(tilt),
    Math.cos(tilt),
    -Math.cos(angle) * Math.sin(tilt),
  );
  camera.lookAt(x, y, z);
  camera.updateProjectionMatrix();
  drawReflection(angle, tilt, x, y, z);
  renderer.render(scene, camera);
  if (!window.mgRendered)
    window.webkit?.messageHandlers?.vehicleReady?.postMessage(true);
  window.mgRendered = true;
}
function resize() {
  const w=canvas.clientWidth,h=canvas.clientHeight,ratio=renderer.getPixelRatio();
  if(w && h && (canvas.width!==Math.floor(w*ratio)||canvas.height!==Math.floor(h*ratio)))
    renderer.setSize(w,h,false);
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
  const pageChanged = state.page !== value.page;
  const reset = pageChanged || (["charge","home"].includes(value.page) &&
    (state.plugged !== value.plugged || state.kind !== value.kind));
  const materialChange = pageChanged || state.color!==value.color || state.wheels!==value.wheels ||
    state.climate!==value.climate || (value.page==="battery" && state.soc!==value.soc);
  if (state.page !== value.page) {
    for (const id of points.keys())
      if (canvas.hasPointerCapture(id)) canvas.releasePointerCapture(id);
    points.clear();
    tap = 0;
    distance = 0;
    canvas.style.touchAction = value.page === "climate" ? "pan-y" : "none";
  }
  state = value;
  active = value.active;
  if(materialChange) setMaterials();
  if (reset || !pose || (until && state.reduce)) {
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
  if (state.page === "climate" || !pose) return;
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
  if (state.page === "climate" || !points.has(e.pointerId) || !pose) return;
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
