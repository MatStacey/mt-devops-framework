# Reduces `docker inspect <container>` (a one-element array) to its bind
# mounts, one "project<TAB>destination<TAB>source" row each. project is the
# Compose project label, or "-". Tabs and newlines in paths become spaces.
def clean: gsub("[\\t\\r\\n]"; " ");

.[0]
| (.Config.Labels["com.docker.compose.project"] // "" | if . == "" then "-" else clean end) as $project
| (.Mounts // [])[]
| select(.Type == "bind")
| [$project, (.Destination | clean), (.Source | clean)]
| join("\t")
