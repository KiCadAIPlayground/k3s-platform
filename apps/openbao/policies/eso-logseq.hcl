# ESO in ns logseq (read-only, paths exactly as the ExternalSecrets use them)
path "secret/data/cluster/logseq/app" { capabilities = ["read"] }
path "secret/metadata/cluster/logseq/app" { capabilities = ["read", "list"] }
