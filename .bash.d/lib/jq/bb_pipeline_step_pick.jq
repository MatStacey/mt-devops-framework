# Picks steps from a pipeline's step array for bb-pipelines --run-step.
# --arg pick: a 1-based number, a UUID (braces optional) or an exact name.
# One "n<TAB>uuid<TAB>name<TAB>state<TAB>stage<TAB>env_uuid<TAB>env_name" row per
# match; control characters in remote text become spaces.
def plain: tostring | gsub("[\u0000-\u001f\u007f-\u009f]"; " ");
def bare: ascii_downcase | gsub("[{}]"; "");

($pick | test("^[0-9]+$")) as $numeric
| to_entries[]
| select(if $numeric then (.key + 1 | tostring) == $pick
         else (.value.uuid // "" | bare) == ($pick | bare) or .value.name == $pick end)
| [.key + 1, .value.uuid // "-", .value.name // "-", .value.state.name // "-",
   .value.state.stage.name // "-", .value.environment.uuid // "-", .value.environment.name // "-"]
| map(plain)
| join("\t")
