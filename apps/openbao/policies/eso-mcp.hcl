# ESO in ns mcp (gateway upstream bearers, rancher-mcp) (read-only, paths exactly as the ExternalSecrets use them)
path "secret/data/cluster/mcp/wikijs" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/wikijs" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/partdb" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/partdb" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/github" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/github" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/rancher" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/rancher" { capabilities = ["read", "list"] }
