# ESO in ns monitoring (read-only, paths exactly as the ExternalSecrets use them)
path "secret/data/cluster/grafana/admin" { capabilities = ["read"] }
path "secret/metadata/cluster/grafana/admin" { capabilities = ["read", "list"] }
path "secret/data/cluster/grafana/oidc" { capabilities = ["read"] }
path "secret/metadata/cluster/grafana/oidc" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/grafana" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/grafana" { capabilities = ["read", "list"] }
