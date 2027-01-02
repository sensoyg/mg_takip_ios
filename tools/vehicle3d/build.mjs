import { build } from "esbuild";
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";

const root = new URL("../../www/vehicle/", import.meta.url);
mkdirSync(root, { recursive: true });
const result = await build({
  entryPoints: ["tools/vehicle3d/scene.js"],
  bundle: true,
  write: false,
  minify: true,
  format: "iife",
  target: "safari17",
  legalComments: "inline",
});
const license = readFileSync("node_modules/three/LICENSE", "utf8");
const shell = `<!DOCTYPE html><html lang="tr"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,user-scalable=no">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:">
<style>html,body,canvas{margin:0;width:100%;height:100%;overflow:hidden;touch-action:none;background:black;user-select:none;-webkit-user-select:none}</style>
<body><script>/* Three.js — ${license} */\n${result.outputFiles[0].text}</script></body></html>`;
writeFileSync(new URL("index.html", root), shell);
