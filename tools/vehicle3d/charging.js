import * as T from "three";
import { V, group, box, put, paint, flat, tube, shadow } from "./geometry.js";

function ring(w, h, r) {
  const path = new T.Shape(),
    x = w / 2,
    y = h / 2;
  path.moveTo(-x + r, -y);
  path.lineTo(x - r, -y);
  path.quadraticCurveTo(x, -y, x, -y + r);
  path.lineTo(x, y - r);
  path.quadraticCurveTo(x, y, x - r, y);
  path.lineTo(-x + r, y);
  path.quadraticCurveTo(-x, y, -x, y - r);
  path.lineTo(-x, -y + r);
  path.quadraticCurveTo(-x, -y, -x + r, -y);
  return path;
}
function frame(parent, mat, outer, inner, y, z, depth) {
  const s = ring(...outer);
  s.holes.push(ring(...inner));
  const geo = new T.ExtrudeGeometry(s, {
    depth,
    steps: 1,
    curveSegments: 12,
    bevelSegments: 4,
    bevelSize: 0.012,
    bevelThickness: 0.012,
  });
  put(parent, geo, mat, 0, y, z - depth / 2);
}
function badge(parent, text, y, z, w) {
  const c = document.createElement("canvas");
  c.width = 384;
  c.height = 104;
  const ctx = c.getContext("2d");
  ctx.font = "bold 76px sans-serif";
  ctx.textAlign = "center";
  ctx.fillStyle = "#f7f8ff";
  ctx.fillText(text, 192, 80);
  const t = new T.CanvasTexture(c);
  t.colorSpace = T.SRGBColorSpace;
  put(
    parent,
    new T.PlaneGeometry(w, (w * 104) / 384),
    new T.MeshBasicMaterial({ map: t, transparent: true }),
    0,
    y,
    z,
  );
}

export function chargingScene(scene, bodyPaint) {
  const silver = paint(0xe6e9ed, 0.21, 0.24),
    rubber = paint(0x171b22, 0.05, 0.54),
    graphite = paint(0x363b44, 0.52, 0.29);
  const red = paint(0xc21631, 0.28, 0.3),
    black = paint(0x06090c),
    light = flat(0x4ce593);
  const connector = group(scene, -0.88, 0.936, 1.62);
  // Hinge on the forward side. The panel is either present in its open pose or hidden.
  box(connector, rubber, [0, 0, 0], [0.1, 0.235, 0.285], 0.048);
  box(connector, black, [-0.057, 0, 0], [0.018, 0.176, 0.217], 0.009);
  box(
    connector,
    bodyPaint,
    [-0.143, 0.004, -0.174],
    [0.246, 0.225, 0.03],
    0.014,
  ).rotation.y = 0.24;
  box(
    connector,
    rubber,
    [-0.139, 0.004, -0.155],
    [0.223, 0.197, 0.016],
    0.008,
  ).rotation.y = 0.24;
  box(connector, graphite, [-0.135, 0, 0], [0.18, 0.12, 0.126], 0.04);
  box(connector, light, [-0.097, 0.001, 0], [0.015, 0.123, 0.13], 0.007);
  box(
    connector,
    rubber,
    [-0.254, -0.06, 0],
    [0.13, 0.245, 0.1],
    0.043,
  ).rotation.z = -0.52;
  box(
    connector,
    silver,
    [-0.252, -0.014, 0],
    [0.137, 0.16, 0.106],
    0.038,
  ).rotation.z = -0.52;
  const stations = [];
  for (const dc of [false, true]) {
    const root = group(scene),
      tower = group(root, -0.93, 0, 3.62);
    tower.rotation.y = -0.8;
    box(
      tower,
      graphite,
      [0, 0.04, 0],
      [dc ? 0.82 : 0.52, 0.08, dc ? 0.54 : 0.43],
      0.033,
    );
    shadow(root, -0.93, 3.62, 1.36, 1.45);
    if (dc) {
      box(tower, rubber, [0, 0.146, 0], [0.69, 0.16, 0.38], 0.047);
      frame(
        tower,
        silver,
        [0.81, 1.79, 0.165],
        [0.52, 1.27, 0.145],
        1.08,
        0,
        0.358,
      );
      frame(
        tower,
        red,
        [0.537, 1.293, 0.145],
        [0.408, 1.163, 0.117],
        1.08,
        0,
        0.374,
      );
      box(tower, graphite, [0, 1.838, 0.185], [0.45, 0.119, 0.021], 0.01);
      badge(tower, "DC", 1.84, 0.2, 0.32);
      box(tower, light, [0, 0.315, 0.187], [0.27, 0.018, 0.014], 0.006);
      for (let i = -4; i <= 4; i++)
        box(
          tower,
          graphite,
          [0.411, 0.32 + i * 0.016, 0],
          [0.006, 0.007, 0.22],
          0.002,
        );
    } else {
      box(tower, graphite, [0, 0.68, 0], [0.147, 1.26, 0.114], 0.032);
      box(tower, rubber, [0, 1.294, 0.012], [0.405, 0.69, 0.224], 0.106);
      box(tower, silver, [0, 1.3, 0.082], [0.384, 0.671, 0.179], 0.089);
      box(tower, black, [0, 1.34, 0.154], [0.282, 0.425, 0.06], 0.03);
      box(tower, light, [0, 1.48, 0.187], [0.168, 0.016, 0.009], 0.004);
      badge(tower, "AC", 1.328, 0.187, 0.235);
      for (const r of [0.211, 0.24]) {
        const loop = put(
          tower,
          new T.TorusGeometry(r, 0.017, 8, 52),
          rubber,
          0,
          0.89,
          -0.034,
        );
        loop.scale.y = 1.44;
      }
    }
    tower.updateMatrixWorld(true);
    const end = tower.localToWorld(
      dc ? V(-0.378, 1.61, 0.08) : V(-0.126, 1.05, 0.073),
    );
    const path = tube(
      root,
      rubber,
      [
        [-1.18, 0.795, 1.62],
        [-1.29, 0.515, 1.62],
        [-1.57, 0.175, 1.88],
        [-1.84, 0.128, 2.42],
        [-1.78, dc ? 1.42 : 0.91, 3.19],
        [end.x - 0.21, end.y + 0.02, end.z],
        end.toArray(),
      ],
      dc ? 0.035 : 0.024,
    );
    const dots = Array.from({ length: 5 }, () =>
      put(root, new T.SphereGeometry(dc ? 0.04 : 0.03, 10, 8), light),
    );
    stations.push({ root, path, dots });
  }
  // Schematic internal run, visible only through the transparent body.
  const feed = group(scene);
  const route = tube(
    feed,
    flat(0x268468),
    [
      [-0.88, 0.94, 1.62],
      [-0.67, 0.72, 1.67],
      [-0.38, 0.5, 1.51],
      [0, 0.43, 1.28],
    ],
    0.021,
  );
  const pulses = Array.from({ length: 3 }, () =>
    put(feed, new T.SphereGeometry(0.042, 12, 8), flat(0x9dffdc)),
  );
  return (state, t) => {
    feed.visible = state.page === "battery" && state.charging;
    if (feed.visible)
      pulses.forEach((dot, i) =>
        dot.position.copy(route.getPointAt((t * 0.65 + i / 3) % 1)),
      );
    connector.visible = state.plugged;
    light.color.set(state.charging ? 0x4be39e : 0xb3c2d1);
    stations.forEach(({ root, path, dots }, i) => {
      root.visible =
        state.plugged &&
        state.kind === (i ? "dc" : "ac") &&
        ["home", "charge"].includes(state.page);
      if (root.visible)
        dots.forEach((m, j) => {
          m.visible = state.charging;
          if (m.visible)
            m.position.copy(
              path.getPointAt(1 - ((t * 0.23 + j / dots.length) % 1)),
            );
        });
    });
  };
}

export function batteryLayer(scene) {
  const base = group(scene);
  box(base, paint(0x5c6673, 0.74), [0, 0.29, 0.11], [1.53, 0.143, 2.49], 0.061);
  box(base, paint(0x141d24), [0, 0.356, 0.11], [1.47, 0.06, 2.43], 0.032);
  const fill = flat(0x48d89a),
    empty = paint(0x334150);
  const cells = [];
  for (let i = 0; i < 20; i++) {
    const pos = [0, 0.402, 1.235 - i * 0.118];
    box(base, empty, pos, [1.35, 0.04, 0.098]);
    cells.push(
      box(base, fill, [0, 0.424, pos[2]], [1.35, 0.018, 0.095], 0.008),
    );
  }
  const label = document.createElement("canvas");
  label.width = 320;
  label.height = 128;
  const ctx = label.getContext("2d");
  const texture = new T.CanvasTexture(label);
  texture.colorSpace = T.SRGBColorSpace;
  const tag = new T.Sprite(
    new T.SpriteMaterial({ map: texture, depthTest: false, depthWrite: false }),
  );
  tag.scale.set(1.05, 0.42, 1);
  tag.position.set(0, 0.52, 0.11);
  tag.renderOrder = 100;
  base.add(tag);
  let previous;
  return (state) => {
    base.visible = state.page === "battery";
    if (!base.visible) return;
    const percent = state.soc == null ? "—" : "%" + Math.round(state.soc);
    if (previous !== percent) {
      previous = percent;
      ctx.clearRect(0, 0, 320, 128);
      ctx.fillStyle = "rgba(5,17,23,.91)";
      ctx.beginPath();
      ctx.roundRect(0, 0, 320, 128, 60);
      ctx.fill();
      ctx.fillStyle = "#effff9";
      ctx.textAlign = "center";
      ctx.font = "bold 87px sans-serif";
      ctx.fillText(percent, 160, 94);
      texture.needsUpdate = true;
    }
    cells.forEach((cell, i) => {
      const f = Math.max(0, Math.min(1, (state.soc ?? 0) / 5 - i));
      cell.visible = f > 0;
      cell.scale.x = f;
      cell.position.x = (1 - f) * 0.675;
    });
  };
}
