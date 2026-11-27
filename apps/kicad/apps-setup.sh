#!/bin/bash
# Curated desktop apps (proot-apps) for the shared KiCad desktop. Runs as the desktop user (uid 1000) in Job
# kicad-apps-<n> (apps/kicad/apps-job.yaml). Idempotent:
#  1. local repo /config/apps-repo: one tarball per app. The Selkies "Apps" panel and `proot-apps install` use only
#     this folder (PA_REPO_FOLDER), so it is both the catalog and the pin: apps change only when this Job fetches.
#  2. metadata.yml for the panel, filtered from proot-apps at a pinned commit to exactly these apps.
#  3. install every app for everyone (start menu entries in ~/.local/share/applications).
# Add an app or update all: edit APPS (or set UPDATE=1), bump the Job name suffix in apps-job.yaml, PR.
set -euo pipefail
APPS="chromium vscode drawio inkscape claude"
META_REF=61efbce2efd60cc6e07346b3314da294708cdd6e # linuxserver/proot-apps master, 2026-11-24
export HOME=/config PA_REPO_FOLDER=/config/apps-repo
PA=/config/.local/bin/proot-apps # copied into the home by the desktop's first start
[ -x "$PA" ] || { echo "proot-apps missing: start the KiCad desktop once first"; exit 1; }
mkdir -p "$PA_REPO_FOLDER/metadata/img"

for app in $APPS; do
  folder="ghcr.io_linuxserver_proot-apps_${app}"
  if [ ! -f "$PA_REPO_FOLDER/$folder/app.tar.gz" ]; then
    echo "== fetch $app"; "$PA" localrepo get "$app"
  elif [ "${UPDATE:-0}" = 1 ]; then
    echo "== update $app"; "$PA" localrepo update "$app"
  fi
done

base="https://raw.githubusercontent.com/linuxserver/proot-apps/${META_REF}/metadata"
curl -fsSL "$base/metadata.yml" -o /tmp/metadata.yml
APPS="$APPS" python3 - <<'EOF'
import os, yaml
apps = os.environ["APPS"].split()
meta = yaml.safe_load(open("/tmp/metadata.yml"))
key = next(k for k, v in meta.items() if isinstance(v, list))  # the app list
meta[key] = [a for a in meta[key] if a.get("name") in apps]
missing = set(apps) - {a["name"] for a in meta[key]}
assert not missing, f"not in upstream metadata: {missing}"
yaml.safe_dump(meta, open("/config/apps-repo/metadata/metadata.yml", "w"), sort_keys=False)
open("/tmp/icons", "w").write("".join(a["icon"] + "\n" for a in meta[key]))  # trailing newline: read skips a last line without one
EOF
while read -r icon; do
  curl -fsSL "$base/img/$icon" -o "$PA_REPO_FOLDER/metadata/img/$icon"
done < /tmp/icons

for app in $APPS; do
  if [ -d "$HOME/proot-apps/ghcr.io_linuxserver_proot-apps_${app}" ] && [ "${UPDATE:-0}" != 1 ]; then
    echo "== $app already installed"
  else
    echo "== install $app"; "$PA" install "$app"
  fi
done
# Chromium is the desktop's default browser: Claude Code's login and links open inside the desktop
mime="$HOME/.config/mimeapps.list"
[ -f "$mime" ] || printf '[Default Applications]\n' > "$mime"
grep -q '^\[Default Applications\]' "$mime" || printf '[Default Applications]\n' >> "$mime"
for t in x-scheme-handler/http x-scheme-handler/https text/html; do
  grep -q "^$t=" "$mime" || sed -i "/^\[Default Applications\]/a $t=chromium-pa.desktop;" "$mime"
done
# upstream names the menu entries "<App> PA" (to tell them from system apps); all our apps are proot-apps
sed -i 's/^\(Name=.*\) PA$/\1/' "$HOME"/.local/share/applications/*-pa.desktop
du -sh "$PA_REPO_FOLDER" "$HOME/proot-apps" || true
