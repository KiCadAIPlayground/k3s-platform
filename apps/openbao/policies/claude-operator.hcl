# Claude Code operator: WRITE new app secrets under secret/cluster/*, never read values back (D-23: the owner reads secrets).
# Deliberately absent: read on data, delete/destroy/undelete, metadata update (it allows version pruning), sys/seal, sys/unseal,
# sys/step-down, sys/audit*, sys/mounts writes, auth/* writes, policy writes, everything outside cluster/.
path "secret/data/cluster/*"     { capabilities = ["create", "update", "patch"] }
path "secret/metadata/cluster/*" { capabilities = ["read", "list"] }
path "sys/policies/acl"          { capabilities = ["list"] }
path "sys/policies/acl/*"        { capabilities = ["read", "list"] }
path "sys/auth"                  { capabilities = ["read"] }
# High-value paths: explicit deny wins over the grants above.
# old tunnel credentials (come back with the snapshot restore) and the new controller token
path "secret/data/cluster/cloudflared/*"    { capabilities = ["deny"] }
path "secret/metadata/cluster/cloudflared/*" { capabilities = ["deny"] }
path "secret/data/cluster/cloudflare/*"     { capabilities = ["deny"] }
path "secret/metadata/cluster/cloudflare/*" { capabilities = ["deny"] }
path "secret/data/cluster/fleet/*"           { capabilities = ["deny"] }
path "secret/metadata/cluster/fleet/*"       { capabilities = ["deny"] }
path "secret/data/cluster/github-app"        { capabilities = ["deny"] }
path "secret/metadata/cluster/github-app"    { capabilities = ["deny"] }
path "secret/data/cluster/openbao/*"         { capabilities = ["deny"] }
path "secret/metadata/cluster/openbao/*"     { capabilities = ["deny"] }
# Kubernetes secrets engine, only once it is enabled (not today):
# path "kubernetes/creds/*"      { capabilities = ["read"] }
