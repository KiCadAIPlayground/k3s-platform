# ESO in ns kicad (read-only, paths exactly as the ExternalSecrets in apps/kicad use them)
path "secret/data/cluster/kicad/git" { capabilities = ["read"] }
path "secret/metadata/cluster/kicad/git" { capabilities = ["read", "list"] }
path "secret/data/cluster/kicad/partdb" { capabilities = ["read"] }
path "secret/metadata/cluster/kicad/partdb" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/kicad" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/kicad" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/krt" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/krt" { capabilities = ["read", "list"] }
path "secret/data/cluster/github-app" { capabilities = ["read"] }
path "secret/metadata/cluster/github-app" { capabilities = ["read", "list"] }
