import * as T from "three";
import { V, group, box, put, paint, flat, tube, shadow } from "./geometry.js";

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
      const enamel = paint(0x345466, 0.54, 0.24),
        panel = paint(0x0c151f, 0.36, 0.18);
      tower.rotation.y = -0.59;
      const block = (mat, x, y, z, w, h, d, r = 0.012) =>
        box(tower, mat, [x, y, z], [w, h, d], r);
      block(rubber, 0, 0.14, 0, 0.64, 0.16, 0.41, 0.032);
      block(enamel, 0, 1.02, 0, 0.754, 1.748, 0.493, 0.074);
      block(silver, 0, 1.09, 0.032, 0.724, 1.657, 0.472, 0.056);
      block(panel, 0, 1.403, 0.26, 0.626, 0.925, 0.059, 0.028);
      block(light, 0, 1.817, 0.294, 0.487, 0.025, 0.01);
      badge(tower, "DC", 1.7, 0.299, 0.34);
      block(graphite, 0, 1.376, 0.296, 0.457, 0.404, 0.024);
      block(black, 0, 1.377, 0.312, 0.425, 0.373, 0.014);
      put(
        tower,
        new T.TorusGeometry(0.112, 0.013, 8, 52, 4.9),
        light,
        0,
        1.391,
        0.323,
      ).rotation.z = -0.88;
      put(
        tower,
        new T.ShapeGeometry(
          new T.Shape([
            V(0.022, 0.076, 0),
            V(-0.045, -0.006, 0),
            V(-0.01, -0.006, 0),
            V(-0.022, -0.076, 0),
            V(0.047, 0.01, 0),
            V(0.012, 0.01, 0),
          ]),
        ),
        silver,
        0,
        1.392,
        0.327,
      );
      block(graphite, -0.096, 1.051, 0.301, 0.144, 0.098, 0.027);
      block(light, 0.103, 1.054, 0.301, 0.092, 0.014, 0.019);
      block(enamel, 0, 0.436, 0.264, 0.61, 0.315, 0.026);
      for (let i = 0; i < 7; i++)
        block(black, 0, 0.324 + i * 0.038, 0.28, 0.538, 0.017, 0.013);
      for (let side of [-1, 1]) {
        block(rubber, side * 0.377, 1.344, 0, 0.059, 0.323, 0.157, 0.021);
        block(graphite, side * 0.39, 1.4, 0, 0.084, 0.135, 0.119, 0.029);
      }
      tube(
        tower,
        rubber,
        [
          [0.395, 1.42, 0],
          [0.529, 1.27, 0.056],
          [0.519, 0.431, 0.16],
          [0.431, 0.365, 0.259],
          [0.395, 0.86, 0.255],
        ],
        0.023,
      );
      block(black, 0.385, 0.928, 0.257, 0.069, 0.218, 0.084, 0.027).rotation.z =
        0.28;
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
      dc ? V(-0.407, 1.4, 0) : V(-0.126, 1.05, 0.073),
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
