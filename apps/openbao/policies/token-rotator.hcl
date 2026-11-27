# CronJob token-rotation: write-only on exactly the tokens where both ends are ours. No read, no list.
path "secret/data/cluster/mcp/kicad" { capabilities = ["update", "patch"] }
path "secret/data/cluster/mcp/krt"   { capabilities = ["update", "patch"] }
