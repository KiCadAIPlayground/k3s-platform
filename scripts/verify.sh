#!/usr/bin/env bash
# Offline checks for the repo: YAML parses, every Helm chart renders with its values, every kustomize overlay builds,
# no secret-looking strings, shell syntax. Needs helm, kubectl, ruby. No cluster, no token.
set -o pipefail
cd "$(dirname "$0")/.."
fail=0
note() { echo "FAIL: $*" >&2; fail=1; }

echo "== YAML parse"
while IFS= read -r f; do
  ruby -ryaml -e 'YAML.load_stream(File.read(ARGV[0])); ' "$f" 2>/dev/null || note "yaml: $f"
done < <(find . -name '*.yaml' -not -path './.git/*' -not -path './docs/*')

all=$(mktemp)
echo "== helm template + kustomize overlay (Fleet renders the chart, then applies the overlay on top of the output)"
for f in apps/*/fleet.yaml; do
  d=$(dirname "$f")
  info=$(ruby -ryaml -e '
    y = YAML.load_file(ARGV[0]) || {}; h = y["helm"]
    puts [h && h["chart"], h && h["repo"], h && h["version"], h && h["releaseName"], y["defaultNamespace"], y.dig("kustomize", "dir")].map(&:to_s).join("|")' "$f")
  IFS='|' read -r chart repo ver rel ns ovl <<<"$info"
  tmp=$(mktemp -d)
  if [ -n "$chart" ]; then
    args=(); [ -n "$repo" ] && args+=(--repo "$repo")
    vf=()
    for v in $(ruby -ryaml -e '(YAML.load_file(ARGV[0])["helm"]["valuesFiles"] || []).each { |x| puts x }' "$f"); do vf+=(-f "$d/$v"); done
    ruby -ryaml -e 'v = YAML.load_file(ARGV[0])["helm"]["values"]; File.write(ARGV[1], v.to_yaml) if v' "$f" "$tmp/inline.yaml"
    [ -f "$tmp/inline.yaml" ] && vf+=(-f "$tmp/inline.yaml")
    helm template "${rel:-x}" "$chart" "${args[@]}" ${ver:+--version "$ver"} -n "${ns:-default}" "${vf[@]}" >"$tmp/helm.yaml" 2>"$tmp/err" || note "helm: $d: $(head -c 300 "$tmp/err")"
  fi
  if [ -n "$ovl" ]; then
    cp -R "$d/$ovl/." "$tmp/"; [ -f "$tmp/helm.yaml" ] && sed -i.bak 's|^resources:|resources:\n  - helm.yaml|' "$tmp/kustomization.yaml"
    kubectl kustomize "$tmp" >/dev/null 2>"$tmp/err2" || note "kustomize: $d: $(head -c 300 "$tmp/err2")"
  fi
  if [ -n "$ovl" ]; then kubectl kustomize "$tmp" >>"$all" 2>/dev/null; elif [ -f "$tmp/helm.yaml" ]; then cat "$tmp/helm.yaml" >>"$all"; else for y in "$d"/*.yaml; do [ "$(basename "$y")" = fleet.yaml ] || { cat "$y"; echo ---; }; done >>"$all"; fi
  echo --- >>"$all"
  rm -rf "$tmp"
done

# Rancher is a manual Helm release (no fleet.yaml), render it too
helm template rancher rancher --repo https://releases.rancher.com/server-charts/stable --version 2.15.3 --kube-version 1.36.0 -n cattle-system -f apps/rancher/values.yaml >>"$all" 2>/dev/null || note "helm: apps/rancher"
echo --- >>"$all"

echo "== every Ingress carries disable-dns-management (allow-list: scripts/ingress-cutover-done.txt, one namespace/name per line)"
ruby -ryaml -e '
  allow = File.exist?("scripts/ingress-cutover-done.txt") ? File.readlines("scripts/ingress-cutover-done.txt").map(&:strip).reject { |l| l.empty? || l.start_with?("#") } : []
  bad = []
  YAML.load_stream(File.read(ARGV[0])).compact.each do |d|
    next unless d.is_a?(Hash) && d["kind"] == "Ingress"
    id = "#{d.dig("metadata", "namespace") || "default"}/#{d.dig("metadata", "name")}"
    ann = d.dig("metadata", "annotations") || {}
    bad << id unless ann["cloudflare-tunnel-ingress-controller.strrl.dev/disable-dns-management"] == "true" || allow.include?(id)
  end
  bad.each { |b| warn "FAIL: Ingress #{b} lacks disable-dns-management" }
  exit(bad.empty? ? 0 : 1)' "$all" || fail=1
rm -f "$all"
echo "== kustomize overlays without helm (plain)"
for k in $(find apps -name kustomization.yaml); do
  d=$(dirname "$k"); b=$(dirname "$d")
  [ -n "$(ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["helm"]' "$b/fleet.yaml")" ] && continue
  kubectl kustomize "$d" >/dev/null 2>&1 || note "kustomize: $k"
done

echo "== secret-like strings"
if grep -rnIE '(BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY|tskey-[a-z]+-[A-Za-z0-9]{6,}|ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|hvs\.[A-Za-z0-9]{20,}|s\.[A-Za-z0-9]{24}\b|xox[bp]-|AKIA[0-9A-Z]{16}|eyJ[A-Za-z0-9_-]{30,}\.[A-Za-z0-9_-]{20,})' --exclude-dir=.git --exclude=verify.sh .; then note "secret-like string found"; fi

echo "== bash -n"
for s in scripts/*.sh scripts/tokens/*.sh; do bash -n "$s" || note "bash: $s"; done

[ $fail = 0 ] && echo "ALL OK" || { echo "FAILED" >&2; exit 1; }
