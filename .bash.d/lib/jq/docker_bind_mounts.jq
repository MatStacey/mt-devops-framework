# Reduces `docker inspect <container>` (a one-element array) to its bind
# mounts, one "project<TAB>destination<TAB>source" row each. project is the
# Compose project label if it is a valid project name, else "-". Control
# characters in paths become spaces.
def clean: gsub("[\u0000-\u001f\u007f-\u009f]"; " ");

.[0]
| (.Config.Labels["com.docker.compose.project"] // "" | if test("^[a-z0-9][a-z0-9_-]*$") then . else "-" end) as $project
| (.Mounts // [])[]
| select(.Type == "bind")
| [$project, (.Destination | clean), (.Source | clean)]
| join("\t")
