import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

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

const EXTRACT_PERMISSIONS_PY = `
import json, plistlib, re, struct, sys, zipfile

SIGNING_ONLY = {
    "application-identifier",
    "com.apple.developer.team-identifier",
    "get-task-allow",
    "keychain-access-groups",
}

ipa_path = sys.argv[1]
privacy = {}
entitlements = set()

with zipfile.ZipFile(ipa_path, "r") as zf:
    names = set(zf.namelist())
    plists = [
        n for n in names
        if re.match(r"^Payload/[^/]+\\.app/(PlugIns/[^/]+\\.appex/)?Info\\.plist$", n)
    ]
    # Process extensions first so the main app's description wins if a key appears in both.
    plists.sort(key=lambda n: (0 if "/PlugIns/" in n else 1, n))

    for info_name in plists:
        info = plistlib.loads(zf.read(info_name))
        if not isinstance(info, dict):
            continue
        for key, value in info.items():
            if key.endswith("UsageDescription") and isinstance(value, str) and value.strip():
                privacy[key] = value.strip()

        exe_name = info.get("CFBundleExecutable")
        if not isinstance(exe_name, str) or not exe_name:
            continue
        exe_path = info_name[:-len("Info.plist")] + exe_name
        if exe_path not in names:
            continue
        raw = zf.read(exe_path)
        pos = 0
        magic = b"\\xfa\\xde\\x71\\x71"
        while True:
            idx = raw.find(magic, pos)
            if idx == -1 or idx + 8 > len(raw):
                break
            length = struct.unpack(">I", raw[idx + 4 : idx + 8])[0]
            if 8 < length <= len(raw) - idx:
                blob = raw[idx + 8 : idx + length]
                try:
                    ent = plistlib.loads(blob)
                    if isinstance(ent, dict):
                        for key in ent.keys():
                            if key not in SIGNING_ONLY:
                                entitlements.add(key)
                except Exception:
                    pass
            pos = idx + 4

out = {
    "entitlements": sorted(entitlements),
    "privacy": {k: privacy[k] for k in sorted(privacy.keys())},
}
print(json.dumps(out, ensure_ascii=False))
`;

export function extractIpaPermissions(ipaPath) {
  const resolved = path.resolve(ipaPath);
  const stdout = execFileSync('python3', ['-c', EXTRACT_PERMISSIONS_PY, resolved], {
    encoding: 'utf8',
    maxBuffer: 4 * 1024 * 1024,
  });
  const parsed = JSON.parse(stdout);
  return {
    entitlements: Array.isArray(parsed.entitlements) ? parsed.entitlements : [],
    privacy: parsed.privacy && typeof parsed.privacy === 'object' ? parsed.privacy : {},
  };
}

export function updateSourceJson({
  version,
  buildVersion = '',
  ipaPath,
  downloadURL,
  notes,
  sourcePath = 'docs/source.json',
  maxRolling = 3,
}) {
  const cleanVersion = String(version || '').replace(/^v/, '').trim();
  const cleanBuild = String(buildVersion || '').trim();
  const resolvedIpa = path.resolve(ipaPath);
  const resolvedSource = path.resolve(sourcePath);
  const finalNotes = notes || `MG Takip iOS ${cleanVersion} sürümü.`;

  const stat = fs.statSync(resolvedIpa);
  const sha256 = crypto.createHash('sha256').update(fs.readFileSync(resolvedIpa)).digest('hex');
  const source = JSON.parse(fs.readFileSync(resolvedSource, 'utf8'));

  if (!Array.isArray(source.apps) || source.apps.length === 0) {
    throw new Error('Invalid source.json: missing apps array');
  }

  const app = source.apps[0];
  if (!Array.isArray(app.versions)) app.versions = [];

  const extracted = extractIpaPermissions(resolvedIpa);
  const existingEntitlements = Array.isArray(app.appPermissions?.entitlements)
    ? app.appPermissions.entitlements
    : [];
  app.appPermissions = {
    entitlements: extracted.entitlements.length > 0 ? extracted.entitlements : existingEntitlements,
    privacy: extracted.privacy,
  };

  const nowIso = new Date().toISOString();
  const entry = {
    version: cleanVersion,
    ...(cleanBuild ? { buildVersion: cleanBuild } : {}),
    date: nowIso,
    localizedDescription: finalNotes,
    downloadURL,
    size: stat.size,
    sha256,
    minOSVersion: '17.0',
  };

  const existingIndex = app.versions.findIndex(
    (item) => item.version === cleanVersion && (item.buildVersion || '') === cleanBuild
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

  app.version = cleanVersion;
  if (cleanBuild) {
    app.buildVersion = cleanBuild;
  } else {
    delete app.buildVersion;
  }
  app.versionDate = nowIso;
  app.versionDescription = finalNotes;
  app.downloadURL = downloadURL;
  app.size = stat.size;
  app.sha256 = sha256;

  fs.writeFileSync(resolvedSource, `${JSON.stringify(source, null, 2)}\n`, 'utf8');
  return {
    sourcePath: resolvedSource,
    version: cleanVersion,
    buildVersion: cleanBuild,
    size: stat.size,
    sha256,
    appPermissions: app.appPermissions,
  };
}

const isCli = Boolean(process.argv[1]) && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href;

if (isCli) {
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

  const result = updateSourceJson({
    version,
    buildVersion,
    ipaPath,
    downloadURL,
    notes,
    sourcePath,
    maxRolling,
  });
  console.log(
    `Updated ${result.sourcePath} for version ${result.version}${result.buildVersion ? ` (build ${result.buildVersion})` : ''} (${result.size} bytes, sha256=${result.sha256}, privacyKeys=${Object.keys(result.appPermissions.privacy).join(',') || 'none'}, entitlements=${result.appPermissions.entitlements.join(',') || 'none'})`
  );
}
