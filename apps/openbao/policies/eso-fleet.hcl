# ESO in ns fleet-local (read-only, paths exactly as the ExternalSecrets use them)
path "secret/data/cluster/fleet/deploykey" { capabilities = ["read"] }
path "secret/metadata/cluster/fleet/deploykey" { capabilities = ["read", "list"] }
