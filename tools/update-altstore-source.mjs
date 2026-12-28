import fs from 'node:fs';
import path from 'node:path';

function parseArgs(argv) {
  const args = {};
  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (!token.startsWith('--')) continue;
    const key = token.slice(2);
    const next = argv[i + 1];
    if (!next || next.startsWith('--')) {
      args[key] = 'true';
    } else {
      args[key] = next;
      i += 1;
    }
  }
  return args;
}

const args = parseArgs(process.argv.slice(2));
const version = (args.version || '').replace(/^v/, '').trim();
const ipaPath = args.ipa;
const downloadURL = args.url;
const notes = args.notes || `MG Takip iOS ${version} sürümü.`;
const sourcePath = path.resolve(args.source || 'docs/source.json');

if (!version || !ipaPath || !downloadURL) {
  console.error('Usage: node tools/update-altstore-source.mjs --version <x.y.z> --ipa <path> --url <downloadURL> [--notes <text>] [--source <path>]');
  process.exit(1);
}

const stat = fs.statSync(path.resolve(ipaPath));
const source = JSON.parse(fs.readFileSync(sourcePath, 'utf8'));

if (!Array.isArray(source.apps) || source.apps.length === 0) {
  console.error('Invalid source.json: missing apps array');
  process.exit(1);
}

const app = source.apps[0];
if (!Array.isArray(app.versions)) app.versions = [];

const today = new Date().toISOString().slice(0, 10);
const entry = {
  version,
  date: today,
  localizedDescription: notes,
  downloadURL,
  size: stat.size,
  minOSVersion: '17.0',
};

const existingIndex = app.versions.findIndex((item) => item.version === version);
if (existingIndex >= 0) {
  app.versions.splice(existingIndex, 1);
}
app.versions.unshift(entry);
app.version = version;
app.versionDate = today;
app.versionDescription = notes;
app.downloadURL = downloadURL;
app.size = stat.size;

fs.writeFileSync(sourcePath, `${JSON.stringify(source, null, 2)}\n`, 'utf8');
console.log(`Updated ${sourcePath} for version ${version} (${stat.size} bytes)`);
