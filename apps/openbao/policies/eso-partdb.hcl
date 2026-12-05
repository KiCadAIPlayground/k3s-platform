# ESO in ns partdb (read-only, paths exactly as the ExternalSecrets use them)
path "secret/data/cluster/partdb/app" { capabilities = ["read"] }
path "secret/metadata/cluster/partdb/app" { capabilities = ["read", "list"] }
path "secret/data/cluster/partdb/saml" { capabilities = ["read"] }
path "secret/metadata/cluster/partdb/saml" { capabilities = ["read", "list"] }
path "secret/data/cluster/partdb/oauth" { capabilities = ["read"] }
path "secret/metadata/cluster/partdb/oauth" { capabilities = ["read", "list"] }
path "secret/data/cluster/llm/anthropic" { capabilities = ["read"] }
path "secret/metadata/cluster/llm/anthropic" { capabilities = ["read", "list"] }
