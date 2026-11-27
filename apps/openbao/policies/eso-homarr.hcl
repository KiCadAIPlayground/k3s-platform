# ESO in ns homarr (read-only, paths exactly as the ExternalSecrets use them)
path "secret/data/cluster/homarr/*" { capabilities = ["read"] }
path "secret/metadata/cluster/homarr/*" { capabilities = ["read", "list"] }
