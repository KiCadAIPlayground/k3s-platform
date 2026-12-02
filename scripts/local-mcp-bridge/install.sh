#!/usr/bin/env bash
# Mac side of the local MCP bridge (docs/runbooks/local-mcp-bridge.md): a launchd agent that runs a stdio MCP server
# behind supergateway (Streamable HTTP at /mcp), listening ONLY on this Mac's Tailscale IPv4 and requiring an API key.
# Dry run by default: prints the plist and the launchctl calls. --apply installs, --uninstall removes (key file kept).
#
#   scripts/local-mcp-bridge/install.sh                       # SolidCraft on 8811 (dry run)
#   scripts/local-mcp-bridge/install.sh --apply
#   scripts/local-mcp-bridge/install.sh --name foo --port 8812 --cmd "/path/to/foo-mcp --stdio"   # another local MCP
set -euo pipefail

name=solidcraft
port=8811
cmd="/Applications/SolidCraft.app/Contents/MacOS/solidcraft-cli mcp"
host=""
mode=dry
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) mode=apply ;;
    --uninstall) mode=uninstall ;;
    --name) name="$2"; shift ;;
    --port) port="$2"; shift ;;
    --cmd) cmd="$2"; shift ;;
    --host) host="$2"; shift ;; # default: `tailscale ip -4`
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

[[ "$name" =~ ^[a-z0-9-]+$ ]] || { echo "--name: lowercase letters, digits, dashes only" >&2; exit 2; }
[[ "$port" =~ ^[0-9]+$ ]] && [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || { echo "--port: 1024..65535" >&2; exit 2; }

label="dev.gedicke.local-mcp-bridge.$name"
plist="$HOME/Library/LaunchAgents/$label.plist"
keyfile="$HOME/.config/local-mcp-bridge/$name.key"
log="$HOME/Library/Logs/local-mcp-bridge-$name.log"
domain="gui/$(id -u)"

if [ "$mode" = uninstall ]; then
  echo "launchctl bootout $domain/$label; rm -f $plist   (key $keyfile stays)"
  launchctl bootout "$domain/$label" 2>/dev/null || true
  rm -f "$plist"
  exit 0
fi

if [ -z "$host" ]; then
  host=$(tailscale ip -4 2>/dev/null | head -n1) || true
fi
# only a Tailscale (CGNAT 100.64.0.0/10) address: never 0.0.0.0 or a LAN address
[[ "$host" =~ ^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]+\.[0-9]+$ ]] \
  || { echo "no Tailscale IPv4 (got '${host}'): is Tailscale running? or pass --host 100.x.y.z" >&2; exit 1; }
npx=$(command -v npx) || { echo "npx not found (brew install node)" >&2; exit 1; }

xml() { local s=$1; s=${s//&/&amp;}; s=${s//</&lt;}; s=${s//>/&gt;}; printf '%s' "$s"; }
args=("$npx" -y supergateway@4.3.0 --stdio "$cmd" --outputTransport streamableHttp
  --host "$host" --port "$port" --streamableHttpPath /mcp --apiKeyFile "$keyfile")

render() {
  cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array>
$(for a in "${args[@]}"; do printf '    <string>%s</string>\n' "$(xml "$a")"; done)
  </array>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>$(xml "$(dirname "$npx")"):/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>StandardOutPath</key><string>$(xml "$log")</string>
  <key>StandardErrorPath</key><string>$(xml "$log")</string>
</dict>
</plist>
EOF
}

# self-check: the rendered plist must be valid, in dry run too
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
render >"$tmp"
plutil -lint -s "$tmp" || { echo "rendered plist is invalid" >&2; exit 1; }

if [ "$mode" = dry ]; then
  echo "# DRY RUN (nothing changed). With --apply this would:"
  [ -f "$keyfile" ] && echo "#  - keep the existing API key $keyfile" \
    || echo "#  - create the API key $keyfile (mode 600, openssl rand -hex 32)"
  echo "#  - write $plist:"
  cat "$tmp"
  echo "#  - launchctl bootout $domain/$label (if loaded); launchctl bootstrap $domain $plist"
  echo "#  listens on http://$host:$port/mcp, log $log"
  exit 0
fi

if [ ! -f "$keyfile" ]; then
  mkdir -p "$(dirname "$keyfile")"; chmod 700 "$(dirname "$keyfile")"
  (umask 077; openssl rand -hex 32 >"$keyfile")
  echo "created API key $keyfile"
fi
mkdir -p "$(dirname "$plist")"
install -m 644 "$tmp" "$plist"
launchctl bootout "$domain/$label" 2>/dev/null || true
launchctl bootstrap "$domain" "$plist"
echo "loaded $label: http://$host:$port/mcp (log $log)"
echo "next: copy the key into OpenBao secret/cluster/mcp/local-$name, key token, in the UI: pbcopy < $keyfile"
