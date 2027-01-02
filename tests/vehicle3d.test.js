import { afterEach, expect, test, vi } from "vitest";
import { Scene, Box3, BoxGeometry, Group, Mesh } from "three";
import { batteryLayer, chargingScene } from "../tools/vehicle3d/charging.js";
import { batchRigidParts, decode, paint } from "../tools/vehicle3d/geometry.js";

afterEach(() => vi.unstubAllGlobals());

function mockCanvas() {
  const context = {
    fillText: vi.fn(),
    clearRect() {},
    beginPath() {},
    roundRect() {},
    fill() {},
    fillRect() {},
    createRadialGradient: () => ({ addColorStop() {} }),
  };
  vi.stubGlobal("document", {
    createElement: () => ({ getContext: () => context }),
  });
  return context;
}

test("a plugged car keeps its open lid while idle and never guesses the station type", () => {
  mockCanvas();
  const scene = new Scene();
  const draw = chargingScene(scene, paint(0xffffff));
  const [port, ac, dc, feed] = scene.children;
  const idle = { page: "charge", plugged: true, kind: "", charging: false };
  draw(idle, 0);
  expect([port.visible, ac.visible, dc.visible]).toEqual([true, false, false]);
  draw({ ...idle, kind: "ac" }, 0);
  expect([ac.visible, dc.visible]).toEqual([true, false]);
  draw({ ...idle, kind: "dc", charging: true }, 1);
  expect([ac.visible, dc.visible]).toEqual([false, true]);
  draw({ ...idle, page: "battery", charging: true }, 2);
  expect([port.visible, dc.visible, feed.visible]).toEqual([true, false, true]);
  draw({ ...idle, page: "battery" }, 3);
  expect(feed.visible).toBe(false);
  draw({ ...idle, plugged: false, kind: "ac" }, 4);
  expect([port.visible, ac.visible, dc.visible]).toEqual([false, false, false]);
});

test("battery shows the rounded percentage without redrawing an unchanged label", () => {
  const context = mockCanvas();
  const scene = new Scene();
  const draw = batteryLayer(scene);
  for (const soc of [0, 72.8, 73, 100, null]) draw({ page: "battery", soc });
  expect(context.fillText.mock.calls.map(([value]) => value)).toEqual([
    "%0",
    "%73",
    "%100",
    "—",
  ]);
  draw({ page: "home", soc: 64 });
  expect(scene.children[0].visible).toBe(false);
});

test("local mesh decoding checks dimensions and vertex indices", () => {
  const buffer = new ArrayBuffer(48);
  const header = new DataView(buffer);
  header.setUint32(0, 0x4d473441);
  header.setUint32(16, 3, true);
  header.setUint32(20, 3, true);
  new Int16Array(buffer, 24, 9).set([0, 0, 0, 10000, 0, 0, 0, 10000, 0]);
  const indices = new Uint16Array(buffer, 42);
  indices.set([0, 1, 2]);
  expect(decode(buffer)[0].g.getAttribute("position").getX(1)).toBe(1);
  expect(() => decode(buffer.slice(0, -1))).toThrow("bounds");
  indices[2] = 3;
  expect(() => decode(buffer)).toThrow("index");
});

test("rigid batching preserves geometry and world bounds without merging glass", () => {
  const root = new Group(), paintwork = paint(0x303030);
  root.position.x = 3;
  for (const x of [-1, 1]) {
    const part = new Mesh(new BoxGeometry(), paintwork);
    part.position.x = x;
    root.add(part);
  }
  const glass = new Mesh(new BoxGeometry(), paint(0xffffff));
  glass.material.transparent = true;
  root.add(glass);
  const before = new Box3().setFromObject(root);
  batchRigidParts(root);
  expect(root.children).toHaveLength(2);
  expect(root.children).toContain(glass);
  expect(root.children.find(m => m.material === paintwork).geometry.attributes.position.count).toBe(48);
  expect(new Box3().setFromObject(root).equals(before)).toBe(true);
});
