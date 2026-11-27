#!/bin/sh
# Render the cluster diagram (k8sdd -> D2 -> SVG) and commit it into the wiki repo under assets/diagrams/cluster/.
# Env: WIKI_REPO (https), BRANCH (main), TOKEN_FILE (/secrets/token: narrowly scoped, contents:write on the wiki repo only),
#      DRY_RUN=1 (render, do not push), WORK (/work)
set -eu
WIKI_REPO="${WIKI_REPO:-https://github.com/KiCadAIPlayground/wiki.git}"; BRANCH="${BRANCH:-main}"
TOKEN_FILE="${TOKEN_FILE:-/secrets/token}"; WORK="${WORK:-/work}"
SA=/var/run/secrets/kubernetes.io/serviceaccount
mkdir -p "$WORK"; cd "$WORK"
# k8sdd only reads a kubeconfig file: build one from the pod's service account (token is referenced by path, not copied)
cat > kubeconfig <<KC
apiVersion: v1
kind: Config
clusters: [{name: in-cluster, cluster: {server: "https://${KUBERNETES_SERVICE_HOST}:${KUBERNETES_SERVICE_PORT}", certificate-authority: $SA/ca.crt}}]
users: [{name: sa, user: {tokenFile: $SA/token}}]
contexts: [{name: default, context: {cluster: in-cluster, user: sa}}]
current-context: default
KC
chmod 600 kubeconfig
k8sdd diagram --kubeconfig "$WORK/kubeconfig" --all-namespaces --quiet -o cluster.d2
d2 --layout=elk cluster.d2 cluster.svg
[ "${DRY_RUN:-}" = 1 ] && { echo "rendered cluster.d2 and cluster.svg (dry run)"; exit 0; }

printf '#!/bin/sh\ncase "$1" in Username*) echo x-access-token;; *) cat "%s";; esac\n' "$TOKEN_FILE" > askpass.sh; chmod 700 askpass.sh
export GIT_ASKPASS="$WORK/askpass.sh" GIT_TERMINAL_PROMPT=0 GIT_CONFIG_GLOBAL="$WORK/.gitconfig"
git clone --depth 1 -q -b "$BRANCH" "$WIKI_REPO" wiki
mkdir -p wiki/assets/diagrams/cluster
cp cluster.d2 cluster.svg wiki/assets/diagrams/cluster/
cd wiki
git add assets/diagrams/cluster
if git diff --cached --quiet; then echo "no change"; exit 0; fi
git -c user.name="k8s-d2 bot" -c user.email="k8s-d2@gedicke.dev" commit -q -m "diagrams: update cluster diagram"
git push -q origin "HEAD:$BRANCH"
echo "pushed"
