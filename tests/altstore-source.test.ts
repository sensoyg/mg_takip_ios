import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
// @ts-expect-error Untyped ESM build script
import { extractIpaPermissions, updateSourceJson } from '../tools/update-altstore-source.mjs';

const tempDirs: string[] = [];

function makeTempDir() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mgt-source-test-'));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop();
    if (dir) fs.rmSync(dir, { recursive: true, force: true });
  }
});

describe('AltStore/SideStore source.json permissions sync', () => {
  it('extracts UsageDescription keys (binary + XML plists) and filtered entitlements from an IPA', () => {
    const dir = makeTempDir();
    const ipaPath = path.join(dir, 'sample.ipa');
    const sourcePath = path.join(dir, 'source.json');

    const pyScript = `
import plistlib, struct, sys, zipfile

ipa_path = sys.argv[1]
app_info = {
    "CFBundleExecutable": "App",
    "CFBundleIdentifier": "com.mgtakip.app",
    "NSLocationWhenInUseUsageDescription": "Konum aciklamasi",
    "NSCameraUsageDescription": "Ana uygulama kamera aciklamasi",
    "NSBlankUsageDescription": "   ",
}
ext_info = {
    "CFBundleExecutable": "Ext",
    "CFBundleIdentifier": "com.mgtakip.app.ext",
    "NSCameraUsageDescription": "Eklenti kamera aciklamasi",
    "NSMicrophoneUsageDescription": "Mikrofon aciklamasi",
}
app_ent = plistlib.dumps({
    "com.apple.security.application-groups": ["group.com.mgtakip.app"],
    "application-identifier": "TEAM.com.mgtakip.app",
    "com.apple.developer.team-identifier": "TEAM",
    "get-task-allow": False,
    "keychain-access-groups": ["TEAM.com.mgtakip.app"],
}, fmt=plistlib.FMT_XML)
ext_ent = plistlib.dumps({
    "com.apple.developer.siri": True,
}, fmt=plistlib.FMT_XML)

def make_blob(ent_bytes):
    total = 8 + len(ent_bytes)
    return b"\\xfa\\xde\\x71\\x71" + struct.pack(">I", total) + ent_bytes

# Prefix with a bogus magic occurrence to verify the parser skips invalid chunks safely.
bogus = b"\\xfa\\xde\\x71\\x71" + struct.pack(">I", 999999) + b"noise"
app_bin = b"\\xcf\\xfa\\xed\\xfe" + bogus + b"\\x00" * 16 + make_blob(app_ent)
ext_bin = b"\\xcf\\xfa\\xed\\xfe" + make_blob(ext_ent)

with zipfile.ZipFile(ipa_path, "w") as zf:
    zf.writestr("Payload/App.app/Info.plist", plistlib.dumps(app_info, fmt=plistlib.FMT_BINARY))
    zf.writestr("Payload/App.app/App", app_bin)
    zf.writestr("Payload/App.app/PlugIns/Ext.appex/Info.plist", plistlib.dumps(ext_info, fmt=plistlib.FMT_XML))
    zf.writestr("Payload/App.app/PlugIns/Ext.appex/Ext", ext_bin)
`;
    execFileSync('python3', ['-c', pyScript, ipaPath]);

    expect(extractIpaPermissions(ipaPath)).toEqual({
      entitlements: ['com.apple.developer.siri', 'com.apple.security.application-groups'],
      privacy: {
        NSCameraUsageDescription: 'Ana uygulama kamera aciklamasi',
        NSLocationWhenInUseUsageDescription: 'Konum aciklamasi',
        NSMicrophoneUsageDescription: 'Mikrofon aciklamasi',
      },
    });

    fs.writeFileSync(
      sourcePath,
      JSON.stringify({
        apps: [
          {
            name: 'MG Takip',
            versions: [],
            appPermissions: { entitlements: [], privacy: {} },
          },
        ],
      }),
      'utf8'
    );

    updateSourceJson({
      version: '1.0.1',
      buildVersion: '11',
      ipaPath,
      downloadURL: 'https://example.com/MG-Takip-iOS-1.0.1-b11.ipa',
      notes: 'test',
      sourcePath,
    });

    const updated = JSON.parse(fs.readFileSync(sourcePath, 'utf8'));
    expect(updated.apps[0].appPermissions).toEqual({
      entitlements: ['com.apple.developer.siri', 'com.apple.security.application-groups'],
      privacy: {
        NSCameraUsageDescription: 'Ana uygulama kamera aciklamasi',
        NSLocationWhenInUseUsageDescription: 'Konum aciklamasi',
        NSMicrophoneUsageDescription: 'Mikrofon aciklamasi',
      },
    });
  });

  it('keeps docs/source.json appPermissions in sync with iOS target Info.plist and entitlements', () => {
    const repoRoot = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
    const source = JSON.parse(fs.readFileSync(path.join(repoRoot, 'docs/source.json'), 'utf8'));

    const pyScript = `
import json, plistlib, sys

info_paths = sys.argv[1:3]
ent_paths = sys.argv[3:5]
privacy = {}
entitlements = set()

for p in reversed(info_paths):
    with open(p, "rb") as f:
        d = plistlib.load(f)
    for k, v in d.items():
        if k.endswith("UsageDescription") and isinstance(v, str) and v.strip():
            privacy[k] = v.strip()

for p in ent_paths:
    with open(p, "rb") as f:
        d = plistlib.load(f)
    for k in d.keys():
        entitlements.add(k)

print(json.dumps({
    "entitlements": sorted(entitlements),
    "privacy": {k: privacy[k] for k in sorted(privacy.keys())},
}, ensure_ascii=False))
`;
    const stdout = execFileSync(
      'python3',
      [
        '-c',
        pyScript,
        path.join(repoRoot, 'ios/App/App/Info.plist'),
        path.join(repoRoot, 'ios/App/MgtWidgetExtension/Info.plist'),
        path.join(repoRoot, 'ios/App/App/App.entitlements'),
        path.join(repoRoot, 'ios/App/MgtWidgetExtension/MgtWidgetExtension.entitlements'),
      ],
      { encoding: 'utf8' }
    );
    const expected = JSON.parse(stdout);
    expect(source.apps[0].appPermissions).toEqual(expected);
  });
});
