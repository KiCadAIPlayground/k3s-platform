# ESO in ns mcp (gateway upstream bearers, rancher-mcp) (read-only, paths exactly as the ExternalSecrets use them)
# wiki (read-only bot, wiki-bootstrap.sh) and wiki-<scope> (scoped write, wiki-scope.sh); no bare wiki* (would match wikijs etc.)
path "secret/data/cluster/mcp/wiki" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/wiki" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/wiki-*" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/wiki-*" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/partdb" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/partdb" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/github" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/github" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/rancher" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/rancher" { capabilities = ["read", "list"] }
# kicad / pcbtools gateway bearers (apps/kicad)
path "secret/data/cluster/mcp/kicad" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/kicad" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/krt" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/krt" { capabilities = ["read", "list"] }
# logseq (gateway bearer to mcp-logseq), cloudflare (hosted MCP token), bitwarden (dedicated account for apps/bitwarden-mcp)
path "secret/data/cluster/logseq/app" { capabilities = ["read"] }
path "secret/metadata/cluster/logseq/app" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/cloudflare" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/cloudflare" { capabilities = ["read", "list"] }
path "secret/data/cluster/mcp/bitwarden" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/bitwarden" { capabilities = ["read", "list"] }
# local MCPs on the owner's Mac (supergateway API keys, docs/runbooks/local-mcp-bridge.md)
path "secret/data/cluster/mcp/local-*" { capabilities = ["read"] }
path "secret/metadata/cluster/mcp/local-*" { capabilities = ["read", "list"] }
