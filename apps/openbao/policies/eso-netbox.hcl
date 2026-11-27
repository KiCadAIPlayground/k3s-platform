# ESO in ns netbox (read-only, paths exactly as the ExternalSecrets use them)
path "secret/data/cluster/netbox/app" { capabilities = ["read"] }
path "secret/metadata/cluster/netbox/app" { capabilities = ["read", "list"] }
path "secret/data/cluster/netbox/db" { capabilities = ["read"] }
path "secret/metadata/cluster/netbox/db" { capabilities = ["read", "list"] }
path "secret/data/cluster/netbox/oidc" { capabilities = ["read"] }
path "secret/metadata/cluster/netbox/oidc" { capabilities = ["read", "list"] }
path "secret/data/cluster/cnpg/s3" { capabilities = ["read"] }
path "secret/metadata/cluster/cnpg/s3" { capabilities = ["read", "list"] }
