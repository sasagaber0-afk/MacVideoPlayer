#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

SHORT_COMMIT="$(git rev-parse --short HEAD)"
FULL_COMMIT="$(git rev-parse HEAD)"
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
OUT_DIR="$ROOT_DIR/ReviewBundles"
mkdir -p "$OUT_DIR"
ZIP_PATH="$OUT_DIR/MacVideoPlayer-PERFORMANCE-RC4-${SHORT_COMMIT}.zip"
rm -f "$ZIP_PATH"

STAGE_DIR="$(mktemp -d /tmp/mvp_review_stage_XXXXXX)"
trap 'rm -rf "$STAGE_DIR"' EXIT

python3 - "$ROOT_DIR" "$STAGE_DIR" "$SHORT_COMMIT" "$FULL_COMMIT" "$BRANCH" <<'PY'
import datetime, os, re, shutil, subprocess, sys

root, stage, short_commit, full_commit, branch = sys.argv[1:6]

def copy_rel(rel_path):
    src = os.path.join(root, rel_path)
    if not os.path.isfile(src):
        return False
    dst = os.path.join(stage, rel_path)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copy2(src, dst)
    return True

# 1. Tracked source, tests, scripts, and docs allowlist
tracked = subprocess.check_output(["git", "-C", root, "ls-files"], text=True).splitlines()
allowed_prefixes = ("Sources/", "Tests/", "Scripts/", "docs/")
allowed_exact = {"AGENTS.md", "Package.swift", "Package.resolved", "THIRD_PARTY_NOTICES.md", ".gitignore"}
excluded_exts = {".mp4", ".mkv", ".mov", ".webm", ".ts", ".dylib", ".app", ".dmg", ".zip", ".sqlite", ".mvpbak", ".env"}

included_files = []
for rel in tracked:
    if any(rel.lower().endswith(ext) for ext in excluded_exts):
        continue
    if rel.startswith("docs/PHASE_REPORTS/artifacts/"):
        # Include Phase 7–12B screenshots for compact size (<15 MB)
        if not any(rel.startswith(f"docs/PHASE_REPORTS/artifacts/phase-{p}/") for p in ("07", "08", "09", "10", "11", "12a", "12b")):
            continue
    if rel in allowed_exact or rel.startswith(allowed_prefixes):
        if copy_rel(rel):
            included_files.append(rel)

# 2. Git evidence
git_dir = os.path.join(stage, "git_evidence")
os.makedirs(git_dir, exist_ok=True)

def write_git(name, args):
    out = subprocess.check_output(["git", "-C", root] + args, text=True, errors="replace")
    p = os.path.join(git_dir, name)
    with open(p, "w", encoding="utf-8") as f:
        f.write(out)
    included_files.append(f"git_evidence/{name}")

write_git("git-commit.txt", ["rev-parse", "HEAD"])
write_git("git-branch.txt", ["rev-parse", "--abbrev-ref", "HEAD"])
write_git("git-status.txt", ["status", "--short"])
write_git("git-log.txt", ["log", "--oneline", "-40"])
write_git("git-diff-stat-7a42f65-to-HEAD.txt", ["diff", "--stat", "7a42f65..HEAD"])
write_git("git-diff-7a42f65-to-HEAD.patch", ["diff", "--no-color", "7a42f65..HEAD", "--", ":!docs/PHASE_REPORTS/artifacts"])
write_git("git-tests-diff-7a42f65-to-HEAD.patch", ["diff", "--no-color", "7a42f65..HEAD", "--", "Tests/"])

remote_raw = subprocess.run(["git", "-C", root, "remote", "-v"], capture_output=True, text=True).stdout
remote_sanitized = re.sub(r"https://[^/@]+@", "https://REDACTED@", remote_raw)
with open(os.path.join(git_dir, "git-remote.txt"), "w", encoding="utf-8") as f:
    f.write(remote_sanitized if remote_sanitized.strip() else "No remote configured.\n")
included_files.append("git_evidence/git-remote.txt")

# 3. Verification evidence from /tmp/macvideoplayer-evidence/phase-07..12
ev_root = "/tmp/macvideoplayer-evidence"
missing_evidence = []
for phase in ("phase-07", "phase-08", "phase-09", "phase-10", "phase-11", "phase-12", "gate-12a", "gate-12b", "rc4-perf", "rc4-perf/baseline-rc3", "rc4-perf/after-rc4"):
    pdir = os.path.join(ev_root, phase)
    if not os.path.isdir(pdir):
        missing_evidence.append(pdir)
        continue
    for fn in sorted(os.listdir(pdir)):
        if fn.endswith((".txt", ".json", ".patch", ".log")):
            src = os.path.join(pdir, fn)
            if os.path.isfile(src) and os.path.getsize(src) < 2_000_000:
                dst = os.path.join(stage, "verification_evidence", phase, fn)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copy2(src, dst)
                included_files.append(f"verification_evidence/{phase}/{fn}")

# 4. Secret-pattern scan across staged text files
secret_re = re.compile(r"(AKIA[0-9A-Z]{16}|-----BEGIN (RSA|EC|OPENSSH|PRIVATE) KEY-----|sk-[A-Za-z0-9]{20,}|ghp_[A-Za-z0-9]{20,})")
secret_hits = []
for dirpath, _, filenames in os.walk(stage):
    for fn in filenames:
        if fn.endswith(".png"):
            continue
        fp = os.path.join(dirpath, fn)
        try:
            txt = open(fp, "r", encoding="utf-8", errors="ignore").read()
            if secret_re.search(txt):
                secret_hits.append(os.path.relpath(fp, stage))
        except Exception:
            pass

if secret_hits:
    sys.stderr.write(f"ERROR: Secret pattern detected in: {secret_hits}\n")
    sys.exit(2)

# 5. Mechanical REVIEW_MANIFEST.txt
manifest_lines = [
    "PROJECT: MacVideoPlayer",
    "FINAL_VERSION: v1.0.0-rc4 (Build 16)",
    f"BASELINE_RC3: 7a42f65",
    f"FINAL_COMMIT: {full_commit} ({short_commit})",
    f"BRANCH: {branch}",
    f"GENERATED_AT: {datetime.datetime.now(datetime.timezone.utc).isoformat()}",
    "COMPLETED_PHASES: Phase 0..12 + Gate 12A + Phase 12B (RC3) + RC4 Performance & UX Hardening (COMPLETE WITH CONDITIONS)",
    "DELIVERABLES: Dist/MacVideoPlayer.app, Dist/MacVideoPlayer-1.0.0-rc4-arm64.zip, Dist/MacVideoPlayer-1.0.0-rc4-arm64.dmg",
    "EXCLUDED: .git, .build, Dist/, .app, .dmg, dylibs, corpus/private media, real DBs/backups, credentials, .env, phase-01..06 PNGs",
    f"MISSING_EVIDENCE_DIRS: {missing_evidence if missing_evidence else 'None'}",
    f"SECRET_SCAN: CLEAN (0 hits)",
    "",
    f"INCLUDED_FILES ({len(included_files)}):",
] + sorted(included_files)

with open(os.path.join(stage, "REVIEW_MANIFEST.txt"), "w", encoding="utf-8") as f:
    f.write("\n".join(manifest_lines) + "\n")
PY

(cd "$STAGE_DIR" && zip -rq "$ZIP_PATH" .)
unzip -t "$ZIP_PATH" > /dev/null
echo "REVIEW_BUNDLE_CREATED=$ZIP_PATH"
du -h "$ZIP_PATH"
