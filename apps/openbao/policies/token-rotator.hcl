# CronJob token-rotation: write-only on exactly the tokens where both ends are ours. No read, no list.
# Empty on purpose: the kicad/krt bearers were the only targets and KiCad is deferred. Add one line per rotated path:
#   path "secret/data/cluster/mcp/<name>" { capabilities = ["update", "patch"] }
path "secret/data/cluster/mcp/none-yet" { capabilities = ["update", "patch"] }
