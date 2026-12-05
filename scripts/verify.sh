#!/usr/bin/env bash
# Offline checks for the repo: YAML parses, every Helm chart renders with its values, every kustomize overlay builds,
# no secret-looking strings, shell syntax. Needs helm, kubectl, ruby. No cluster, no token.
# Any failing command fails the run: `set -e` aborts on an unexpected error (ERR trap says where), checks that should
# collect several problems report through note() and the script exits 1 at the end.
set -eo pipefail
cd "$(dirname "$0")/.."
fail=0
note() { echo "FAIL: $*" >&2; fail=1; }
trap 'echo "FAILED: command error at line $LINENO" >&2' ERR

echo "== YAML parse"
files=$(mktemp)
find . -name '*.yaml' -not -path './.git/*' -not -path './docs/*' > "$files"
while IFS= read -r f; do
  ruby -ryaml -e 'YAML.load_stream(File.read(ARGV[0]))' "$f" 2>/dev/null || note "yaml: $f"
done < "$files"
rm -f "$files"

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
    vlist=$(ruby -ryaml -e '(YAML.load_file(ARGV[0])["helm"]["valuesFiles"] || []).each { |x| puts x }' "$f")
    for v in $vlist; do vf+=(-f "$d/$v"); done
    ruby -ryaml -e 'v = YAML.load_file(ARGV[0])["helm"]["values"]; File.write(ARGV[1], v.to_yaml) if v' "$f" "$tmp/inline.yaml"
    [ -f "$tmp/inline.yaml" ] && vf+=(-f "$tmp/inline.yaml")
    helm template "${rel:-x}" "$chart" "${args[@]}" ${ver:+--version "$ver"} -n "${ns:-default}" "${vf[@]}" >"$tmp/helm.yaml" 2>"$tmp/err" || note "helm: $d: $(head -c 300 "$tmp/err")"
  fi
  # what Fleet would deploy from this bundle: helm output (+ overlay), or the kustomization at the bundle root, or the plain manifests
  if [ -n "$ovl" ]; then
    cp -R "$d/$ovl/." "$tmp/"; [ -f "$tmp/helm.yaml" ] && sed -i.bak 's|^resources:|resources:\n  - helm.yaml|' "$tmp/kustomization.yaml"
    kubectl kustomize "$tmp" >"$tmp/out.yaml" 2>"$tmp/err2" || note "kustomize: $d: $(head -c 300 "$tmp/err2")"
  elif [ -f "$tmp/helm.yaml" ]; then cp "$tmp/helm.yaml" "$tmp/out.yaml"
  elif [ -f "$d/kustomization.yaml" ]; then
    kubectl kustomize "$d" >"$tmp/out.yaml" 2>"$tmp/err2" || note "kustomize: $d: $(head -c 300 "$tmp/err2")"
  else
    for y in "$d"/*.yaml; do [ "$(basename "$y")" = fleet.yaml ] || { cat "$y"; echo ---; }; done >"$tmp/out.yaml"
  fi
  [ -f "$tmp/out.yaml" ] && cat "$tmp/out.yaml" >>"$all"
  echo --- >>"$all"
  rm -rf "$tmp"
done

# Rancher is a manual Helm release (no fleet.yaml), render it too
helm template rancher rancher --repo https://releases.rancher.com/server-charts/stable --version 2.15.3 --kube-version 1.36.0 -n cattle-system -f apps/rancher/values.yaml >>"$all" || note "helm: apps/rancher"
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
  seen = []
  YAML.load_stream(File.read(ARGV[0])).compact.each { |d| seen << "#{d.dig("metadata", "namespace") || "default"}/#{d.dig("metadata", "name")}" if d.is_a?(Hash) && d["kind"] == "Ingress" }
  puts "  checked #{seen.size} Ingresses: #{seen.sort.join(" ")}"
  bad.each { |b| warn "FAIL: Ingress #{b} lacks disable-dns-management" }
  exit(bad.empty? ? 0 : 1)' "$all" || fail=1
rm -f "$all"
echo "== hetzner-k3s configs: command lists are plain strings without ': ' (hetzner-k3s writes them unquoted into cloud-init YAML)"
for c in cluster/*.yaml; do
  ruby -ryaml -e 'y = YAML.load_file(ARGV[0]); bad = []
    %w[additional_pre_k3s_commands additional_post_k3s_commands additional_packages].each { |k|
      ([y] + (y["worker_node_pools"] || []) + [y["masters_pool"] || {}]).each { |h| (h[k] || []).each { |v| bad << "#{k}: #{v.inspect}" unless v.is_a?(String) && !v.include?(": ") } } }
    bad.each { |b| warn "  #{ARGV[0]}: not a string: #{b}" }; exit(bad.empty? ? 0 : 1)' "$c" || note "hetzner-k3s config: $c"
done

echo "== secret-like strings"
if grep -rnIE '(BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY|tskey-[a-z]+-[A-Za-z0-9]{6,}|ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|hvs\.[A-Za-z0-9]{20,}|s\.[A-Za-z0-9]{24}\b|xox[bp]-|AKIA[0-9A-Z]{16}|eyJ[A-Za-z0-9_-]{30,}\.[A-Za-z0-9_-]{20,})' --exclude-dir=.git --exclude=verify.sh .; then note "secret-like string found"; fi

echo "== bash -n"
for s in scripts/*.sh scripts/tokens/*.sh; do bash -n "$s" || note "bash: $s"; done

echo "== MCP sets generated from gateway.yaml (scripts/mcp-sets.rb)"
ruby scripts/mcp-sets.rb --check || note "mcp-sets"

echo "== kroki lint self-check"
sh scripts/lint-wiki-kroki.sh --selftest || note "lint-wiki-kroki selftest"

[ $fail = 0 ] && echo "ALL OK" || { echo "FAILED" >&2; exit 1; }
