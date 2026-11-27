# Legacy single role, kept until the per-namespace roles replace it: all of cluster/ (read-only, paths exactly as the ExternalSecrets use them)
path "secret/data/cluster/*" { capabilities = ["read"] }
path "secret/metadata/cluster/*" { capabilities = ["read", "list"] }
