---
name: mg4-release-ops
description: >-
  Guides platform-signed MG4Control AAOS 9 APK releases via GitHub Actions and
  self-hosted MG Takip server deployment or troubleshooting on Oracle Linux 9
  Always Free VMs. Use when building/signing MG4Control_modified APKs, rotating
  platform keystore secrets, or deploying/updating/recovering the Docker Compose
  server on Oracle Cloud.
---

# MG4 Release & Self-Hosted Server Operations

## 1. MG4Control AAOS 9 Platform Signing & Fork OTA

1. Confirm `sensoyg/MG4Control_modified` OTA endpoints point to the fork (`UpdateChecker.kt`, `UpdateDialogManager.kt`) and upstream GitLab fallback is removed so upstream releases cannot overwrite `cloudsync`.
2. Download public AOSP `platform.x509.pem` and `platform.pk8` into a temporary directory outside git (`/tmp/aosp_sign`) and verify exact fingerprint match against upstream `SliDeeN/MG4Control`:
   - `SHA-256: C8:A2:E9:BC:CF:59:7C:2F:B6:DC:66:BE:E2:93:FC:13:F2:FC:47:EC:77:BC:6B:2B:0D:52:C1:1F:51:19:2A:B8`
   - `serial: B3998086D056CFFA`
3. Convert to PKCS#12 (`name=platform`, `pass=android`):
   - Verify first byte is `30` (required by workflow DER check) and `keytool -list -v` succeeds on JDK 17 (if OpenSSL 3 cipher fails, regenerate with `-certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1`).
4. Set GitHub Actions secrets (`MG4_KEYSTORE_BASE64`, `MG4_KEYSTORE_PASSWORD`, `MG4_KEY_ALIAS`, `MG4_KEY_PASSWORD`) and delete `/tmp/aosp_sign`.
5. After triggering `release.yml` via tag push, verify `Verify signature schemes` log shows `v1 (JAR) present : YES`, `v2/v3: true`, and exact `c8a2e9bccf...` digest, then confirm APK download URL returns `HTTP 200`.

## 2. Oracle Cloud Oracle Linux 9 (`VM.Standard.E2.1.Micro`) Deployment

- Always connect with keepalive to prevent idle drops during long builds:
  `ssh -o ServerAliveInterval=30 -i "$env:USERPROFILE\Downloads\mg.key" opc@<PUBLIC_IP>`
- Ensure 2 GB `/swapfile` exists before installing packages or building Docker images.
- Disable massive Oracle Linux metadata repos when running `dnf` on 1 GB RAM:
  `sudo dnf --disablerepo="*ksplice*,*oci_included*,*UEKR*" --setopt=install_weak_deps=False install -y git docker-ce docker-ce-cli containerd.io docker-compose-plugin`
- Oracle Linux 9 runs **SELinux Enforcing**: before `docker compose up -d --build`, run:
  `sudo chown -R 1000:1000 data && sudo chcon -Rt container_file_t data Caddyfile`
- After changing `firewalld` rules (`http`/`https`), run `sudo systemctl restart docker` so Docker recreates its iptables chains cleanly.
- To reset admin password after first bootstrap (`ensure_admin_user` only inserts when user does not exist), update `users.password_hash` inside `mgtakip-api` using `app.security.hash_password` (never ask for or log the password in chat).
