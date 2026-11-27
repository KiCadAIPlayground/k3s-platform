# ESO in ns claude-runner (read-only, paths exactly as the ExternalSecret uses them)
path "secret/data/cluster/claude-runner/*" { capabilities = ["read"] }
path "secret/metadata/cluster/claude-runner/*" { capabilities = ["read", "list"] }
