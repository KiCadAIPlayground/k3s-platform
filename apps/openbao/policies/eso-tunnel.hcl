# ESO in ns cloudflare-tunnel (read-only, paths exactly as the ExternalSecret uses them)
path "secret/data/cluster/cloudflare/tunnel-controller" { capabilities = ["read"] }
path "secret/metadata/cluster/cloudflare/tunnel-controller" { capabilities = ["read", "list"] }
