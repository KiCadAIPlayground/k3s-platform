# ESO in ns docs (Wiki.js) (read-only, paths exactly as the ExternalSecrets use them)
path "secret/data/cluster/wikijs/admin" { capabilities = ["read"] }
path "secret/metadata/cluster/wikijs/admin" { capabilities = ["read", "list"] }
path "secret/data/cluster/wikijs/gitkey" { capabilities = ["read"] }
path "secret/metadata/cluster/wikijs/gitkey" { capabilities = ["read", "list"] }
# CNPG backup credentials (ExternalSecret cnpg-s3, enabled with the backups)
path "secret/data/cluster/cnpg/s3" { capabilities = ["read"] }
path "secret/metadata/cluster/cnpg/s3" { capabilities = ["read", "list"] }
