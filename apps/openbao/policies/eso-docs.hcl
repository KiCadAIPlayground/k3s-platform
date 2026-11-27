# ESO in ns docs (Wiki.js) (read-only, paths exactly as the ExternalSecrets use them)
path "secret/data/cluster/wikijs/admin" { capabilities = ["read"] }
path "secret/metadata/cluster/wikijs/admin" { capabilities = ["read", "list"] }
path "secret/data/cluster/wikijs/gitkey" { capabilities = ["read"] }
path "secret/metadata/cluster/wikijs/gitkey" { capabilities = ["read", "list"] }
