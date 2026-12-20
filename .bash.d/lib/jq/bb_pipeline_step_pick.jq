# Picks steps from a pipeline's step array for bb-pipelines --run-step.
# --arg pick: a 1-based number, a UUID (braces optional) or an exact name; empty
# picks the first step that is PENDING in one of --argjson stages (e.g. ["PAUSED"]).
# One "n<TAB>uuid<TAB>name<TAB>state<TAB>stage<TAB>env_uuid<TAB>env_name" row per
# match; control characters in remote text become spaces.
def plain: tostring | gsub("[\u0000-\u001f\u007f-\u009f]"; " ");
def bare: ascii_downcase | gsub("[{}]"; "");
def waiting: .value.state.name == "PENDING" and ((.value.state.stage.name // "") as $stage | $stages | index($stage));

($pick | test("^[0-9]+$")) as $numeric
| [to_entries[]
   | select(if $pick == "" then waiting
            elif $numeric then (.key + 1 | tostring) == $pick
            else (.value.uuid // "" | bare) == ($pick | bare) or .value.name == $pick end)] as $matches
| (if $pick == "" then $matches[0:1] else $matches end)[]
| [.key + 1, .value.uuid // "-", .value.name // "-", .value.state.name // "-",
   .value.state.stage.name // "-", .value.environment.uuid // "-", .value.environment.name // "-"]
| map(plain)
| join("\t")
