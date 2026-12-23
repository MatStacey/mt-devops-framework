# Projects and joins App Engine versions and runtimes for gcl-gae-runtime-audit.
#   --arg part  runtimes | versions | rows
#   runtimes: stdin runtimes list
#   versions: stdin versions list;  --arg project
#   rows:     --slurpfile versions --slurpfile runtimes --slurpfile states
#             --argjson now (epoch) --argjson stale_days --argjson unsupported_stages --argjson deprecated_stages
#             --argjson flex_envs --arg unlisted_stage --arg no_stage
def epoch: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
if $ARGS.named.part == "runtimes" then
  .[] | {name, stage}
elif $ARGS.named.part == "versions" then
  .[] | (.version // .) as $v
  | {project: $ARGS.named.project, service: (.service // $v.service // "-"), version: (.id // $v.id // "-"),
     runtime: ($v.runtime // "-"), env: ($v.env // .environment // "-"), serving: ($v.servingStatus // "-"),
     traffic: (.traffic_split // 0), created: ($v.createTime // null)}
else
  ($ARGS.named.runtimes | map({key: .name, value: .stage}) | from_entries) as $stages
  | ($ARGS.named.states | map({key: .project, value: .state}) | from_entries) as $project_state
  | def empty_row($p; $state): {project: $p, state: $state, service: "-", version: "-", runtime: "-", stage: "-", env: "-", serving: "-", traffic: null, created: "-", age_days: null, flags: []};
    def audited:
      (if .created then ([((($ARGS.named.now - (.created | epoch)) / 86400) | floor), 0] | max) else null end) as $age
      | (((.env | ascii_downcase) as $env | $ARGS.named.flex_envs | index($env)) != null) as $flex
      | (if $flex then $ARGS.named.no_stage else ($stages[.runtime] // $ARGS.named.unlisted_stage) end) as $stage
      | . + {state: "ok", stage: $stage, age_days: $age, created: (.created // "-"),
             flags: ([(if ($ARGS.named.unsupported_stages | index($stage)) != null or $stage == $ARGS.named.unlisted_stage then "UNSUPPORTED" else empty end),
                      (if ($ARGS.named.deprecated_stages | index($stage)) != null then "DEPRECATED" else empty end),
                      (if $age != null and $age >= $ARGS.named.stale_days and .serving == "SERVING" and (.traffic // 0) > 0 then "STALE" else empty end)])};
    ([$ARGS.named.states[].project] + [$ARGS.named.versions[].project] | unique) as $projects
  | [$projects[] as $p
     | ($project_state[$p] // "ok") as $state
     | if $state != "ok" then empty_row($p; $state)
       else ([$ARGS.named.versions[] | select(.project == $p)]) as $found
         | if ($found | length) == 0 then empty_row($p; "ok") else ($found[] | audited) end
       end]
  | sort_by([.project, .service, .version])
end
