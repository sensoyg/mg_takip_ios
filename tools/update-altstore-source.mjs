import crypto from 'node:crypto';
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
const buildVersion = (args.build || '').trim();
const ipaPath = args.ipa;
const downloadURL = args.url;
const notes = args.notes || `MG Takip iOS ${version} sürümü.`;
const sourcePath = path.resolve(args.source || 'docs/source.json');
const parsedMaxRolling = Number.parseInt(args['max-rolling'] || '3', 10);
const maxRolling = Number.isInteger(parsedMaxRolling) && parsedMaxRolling > 0 ? parsedMaxRolling : 3;

if (!version || !ipaPath || !downloadURL) {
  console.error(
    'Usage: node tools/update-altstore-source.mjs --version <x.y.z> [--build <n>] --ipa <path> --url <downloadURL> [--notes <text>] [--source <path>] [--max-rolling <n>]'
  );
  process.exit(1);
}

const resolvedIpa = path.resolve(ipaPath);
const stat = fs.statSync(resolvedIpa);
const sha256 = crypto.createHash('sha256').update(fs.readFileSync(resolvedIpa)).digest('hex');
const source = JSON.parse(fs.readFileSync(sourcePath, 'utf8'));

if (!Array.isArray(source.apps) || source.apps.length === 0) {
  console.error('Invalid source.json: missing apps array');
  process.exit(1);
}

const app = source.apps[0];
if (!Array.isArray(app.versions)) app.versions = [];

const nowIso = new Date().toISOString();
const entry = {
  version,
  ...(buildVersion ? { buildVersion } : {}),
  date: nowIso,
  localizedDescription: notes,
  downloadURL,
  size: stat.size,
  sha256,
  minOSVersion: '17.0',
};

const existingIndex = app.versions.findIndex(
  (item) => item.version === version && (item.buildVersion || '') === (buildVersion || '')
);
if (existingIndex >= 0) {
  app.versions.splice(existingIndex, 1);
}
app.versions.unshift(entry);

let rollingCount = 0;
app.versions = app.versions.filter((item) => {
  const isRolling = typeof item.downloadURL === 'string' && item.downloadURL.includes('/releases/download/latest/');
  if (!isRolling) return true;
  rollingCount += 1;
  return rollingCount <= maxRolling;
});

app.version = version;
if (buildVersion) {
  app.buildVersion = buildVersion;
} else {
  delete app.buildVersion;
}
app.versionDate = nowIso;
app.versionDescription = notes;
app.downloadURL = downloadURL;
app.size = stat.size;
app.sha256 = sha256;

fs.writeFileSync(sourcePath, `${JSON.stringify(source, null, 2)}\n`, 'utf8');
console.log(
  `Updated ${sourcePath} for version ${version}${buildVersion ? ` (build ${buildVersion})` : ''} (${stat.size} bytes, sha256=${sha256})`
);

