# Projects and joins pipeline variable names for bb-var-usage. Only names (and environment IDs) are kept:
# variable values are dropped as soon as a listing is read.
#   --arg part  keys | mainbranch | environments | enabled | rows
#   keys:         stdin variable array;  one name per line
#   mainbranch:   stdin repository object;  the default branch name
#   environments: stdin environment array;  "uuid<TAB>name" lines
#   enabled:      stdin pipelines_config object;  true/false
#   state:        --arg state;  one placeholder row for a repository whose variables are not listed
#   tsv:          stdin rows array;  "scope<TAB>name<TAB>class<TAB>branches" lines
#   rows:         --slurpfile variables ({scope, name}) --slurpfile reads ({branch, name})
#                 --arg default_branch --arg class_default --arg class_other --arg class_unused
if $ARGS.named.part == "keys" then
  .[].key
elif $ARGS.named.part == "mainbranch" then
  .mainbranch.name // empty
elif $ARGS.named.part == "environments" then
  .[] | "\(.uuid)\t\(.name)"
elif $ARGS.named.part == "enabled" then
  .enabled // false
elif $ARGS.named.part == "state" then
  [{scope: "-", name: "-", class: $ARGS.named.state, branches: []}]
elif $ARGS.named.part == "tsv" then
  .[] | [.scope, .name, .class, (if (.branches | length) > 0 then .branches | join(",") else "-" end)] | @tsv
else
  ($ARGS.named.reads | group_by(.name) | map({key: .[0].name, value: (map(.branch) | unique)}) | from_entries) as $readers
  | [$ARGS.named.variables[]
     | ($readers[.name] // []) as $branches
     | (if ($branches | index($ARGS.named.default_branch)) != null then $ARGS.named.class_default
        elif ($branches | length) > 0 then $ARGS.named.class_other
        else $ARGS.named.class_unused end) as $class
     | {scope, name, class: $class,
        branches: (if $class == $ARGS.named.class_other then $branches else [] end)}]
  | sort_by([.scope, .name])
end
