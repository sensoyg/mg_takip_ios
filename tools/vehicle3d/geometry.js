import { mergeGeometries } from "three/addons/utils/BufferGeometryUtils.js";
import * as T from "three";
import { RoundedBoxGeometry } from "three/addons/geometries/RoundedBoxGeometry.js";

export const V = (x, y, z) => new T.Vector3(x, y, z);
export const paint = (color, metalness = 0.24, roughness = 0.38) =>
  new T.MeshStandardMaterial({
    color,
    metalness,
    roughness,
    side: T.DoubleSide,
  });
export const flat = (color) =>
  new T.MeshBasicMaterial({ color, side: T.DoubleSide });
export function put(parent, g, m, x = 0, y = 0, z = 0) {
  const mesh = new T.Mesh(g, m);
  mesh.position.set(x, y, z);
  parent.add(mesh);
  return mesh;
}
export function box(parent, mat, pos, dims, r = 0.015) {
  return put(parent, new RoundedBoxGeometry(...dims, 3, r), mat, ...pos);
}
export function group(parent, x = 0, y = 0, z = 0) {
  const g = new T.Group();
  parent.add(g);
  g.position.set(x, y, z);
  return g;
}
export function tube(parent, mat, points, r = 0.019) {
  const path = new T.CatmullRomCurve3(points.map((p) => V(...p)));
  put(parent, new T.TubeGeometry(path, 52, r, 10, false), mat);
  return path;
}
export function shadow(parent, x, z, w, d) {
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = 128;
  const c = canvas.getContext("2d"),
    gr = c.createRadialGradient(64, 64, 3, 64, 64, 64);
  gr.addColorStop(0, "rgba(0,0,0,.98)");
  gr.addColorStop(0.58, "rgba(0,0,0,.8)");
  gr.addColorStop(1, "rgba(0,0,0,0)");
  c.fillStyle = gr;
  c.fillRect(0, 0, 128, 128);
  const mat = new T.MeshBasicMaterial({
    map: new T.CanvasTexture(canvas),
    transparent: true,
    depthWrite: false,
  });
  const mesh = put(parent, new T.PlaneGeometry(w, d), mat, x, 0.005, z);
  mesh.rotation.x = -Math.PI / 2;
  mesh.renderOrder = -3;
}
// Binary mesh groups. Vertices are in tenths of a millimetre, followed by local triangle indices.
export function decode(bytes) {
  if (bytes.byteLength < 24 || bytes.byteLength > 8000000) throw Error("size");
  const view = new DataView(bytes);
  if (view.getUint32(0) !== 0x4d473441) throw Error("header");
  const pieces = [];
  let at = 4;
  while (at < bytes.byteLength) {
    if (at + 20 > bytes.byteLength || pieces.length >= 160)
      throw Error("header");
    const tag = new TextDecoder()
      .decode(new Uint8Array(bytes, at, 12))
      .replace(/\0/g, "");
    const nv = view.getUint32(at + 12, true),
      ni = view.getUint32(at + 16, true);
    at += 20;
    if (
      !nv ||
      nv > 65535 ||
      !ni ||
      ni % 3 ||
      at + 6 * nv + 2 * ni > bytes.byteLength
    )
      throw Error("bounds");
    const xyz = Float32Array.from(
      new Int16Array(bytes, at, nv * 3),
      (n) => n / 10000,
    );
    at += 6 * nv;
    const idx = new Uint16Array(bytes, at, ni);
    at += 2 * ni;
    if (idx.some((n) => n >= nv)) throw Error("index");
    const g = new T.BufferGeometry();
    g.setAttribute("position", new T.BufferAttribute(xyz, 3));
    g.setIndex(new T.BufferAttribute(idx, 1));
    g.computeVertexNormals();
    pieces.push({ tag, g });
  }
  return pieces;
}

// Bake rigid parts into the group's coordinate system. Do not combine
// transparent parts, moving objects or meshes that use different materials.
export function batchRigidParts(root) {
  root.updateWorldMatrix(true,true);
  const inverse=root.matrixWorld.clone().invert();
  const groups=new Map();
  root.traverseVisible(mesh=>{
    if (!mesh.isMesh || mesh.material.transparent || Array.isArray(mesh.material)) return;
    const key=mesh.material.uuid+":"+Boolean(mesh.geometry.index);
    if (!groups.has(key)) groups.set(key,[]);
    groups.get(key).push(mesh);
  });
  for (const parts of groups.values()){
    if(parts.length<2) continue;
    const baked=parts.map(m=>m.geometry.clone().applyMatrix4(new T.Matrix4().multiplyMatrices(inverse,m.matrixWorld)));
    const merged=mergeGeometries(baked,false);
    if (!merged) continue;
    for(const m of parts) m.removeFromParent();
    put(root,merged,parts[0].material);
  }
}
