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
<style>html,body,canvas{margin:0;width:100%;height:100%;overflow:hidden;touch-action:none;background:black;user-select:none;-webkit-user-select:none}
/* Dissolve the studio floor into the surrounding OLED surface. */
body::after {
  content:"";position:fixed;inset:0;pointer-events:none;
  background:linear-gradient(90deg,black,transparent 5%,transparent 95%,black),
    linear-gradient(0deg,black,rgba(0,0,0,.89) 3%,rgba(0,0,0,.42) 8%,rgba(0,0,0,.08) 13%,transparent 17%,transparent 89%,black);
}
@media(max-aspect-ratio: 3/2){
  body::after {background:linear-gradient(90deg,black,transparent 4%,transparent 96%,black),
    linear-gradient(0deg,black,transparent 5%,transparent 95%,black)}
}
</style>
<body><script>/* Three.js — ${license} */\n${result.outputFiles[0].text}</script></body></html>`;
writeFileSync(new URL("index.html", root), shell);
