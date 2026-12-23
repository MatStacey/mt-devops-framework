# Projects and joins credentials for gcl-credential-audit. Only key IDs, names and dates are kept.
#   --arg part  sa_list | sa_keys | api_keys | usage | rows
#   sa_keys:  stdin keys list;  --arg project --arg account --argjson account_disabled
#   api_keys: stdin api-keys list;  --arg project
#   usage:    stdin one timeSeries per line;  --arg project --arg source --arg label (dotted path, e.g. metric.labels.key_id)
#   rows:     --slurpfile credentials --slurpfile usage --slurpfile usage_status
#             --argjson now (epoch) --argjson days --argjson retention_days
def epoch: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
def day: .[0:10];
def api_summary:
  (.restrictions // {}) as $r
  | [(if (($r.apiTargets // []) | length) > 0 then "apis=\($r.apiTargets | length)" else empty end),
     (if (($r.browserKeyRestrictions.allowedReferrers // []) | length) > 0 then "referrers=\($r.browserKeyRestrictions.allowedReferrers | length)" else empty end),
     (if (($r.serverKeyRestrictions.allowedIps // []) | length) > 0 then "ips=\($r.serverKeyRestrictions.allowedIps | length)" else empty end),
     (if ($r.androidKeyRestrictions // null) != null then "android" else empty end),
     (if ($r.iosKeyRestrictions // null) != null then "ios" else empty end)]
  | if length == 0 then "unrestricted" else join(",") end;
if $ARGS.named.part == "sa_list" then
  .[] | {email, disabled: (.disabled // false)}
elif $ARGS.named.part == "sa_keys" then
  .[] | {project: $ARGS.named.project, kind: "sa_key", owner: $ARGS.named.account, id: (.name | split("/") | last),
         created: .validAfterTime, expires: (.validBeforeTime // "-"),
         state: (if $ARGS.named.account_disabled then "sa-disabled" elif (.disabled // false) then "key-disabled" else "-" end),
         restrictions: "-"}
elif $ARGS.named.part == "api_keys" then
  .[] | select((.deleteTime // "") == "")
  | {project: $ARGS.named.project, kind: "api_key", owner: (.displayName // "-"), id: .uid, created: .createTime, expires: "-",
     state: "-", restrictions: api_summary}
elif $ARGS.named.part == "usage" then
  {project: $ARGS.named.project, source: $ARGS.named.source, id: getpath($ARGS.named.label | split(".")),
   last_seen: ([.points[]? | select(((.value.int64Value // "0") | tonumber) > 0 or ((.value.doubleValue // 0) > 0)) | .interval.endTime] | max)}
else
  ($ARGS.named.usage | map({key: "\(.project)|\(.source)|\(.id)", value: .last_seen}) | from_entries) as $seen
  | ($ARGS.named.usage_status | map({key: "\(.project)|\(.source)", value: .status}) | from_entries) as $ok
  | ($ARGS.named.usage | map(select(.source == "api_key" and (.id // "" | startswith("apikey:"))) | .project) | unique) as $api_evidence
  | ($ARGS.named.retention_days < $ARGS.named.days) as $clamped
  | ([$ARGS.named.days, $ARGS.named.retention_days] | min) as $window
  | $ARGS.named.credentials | map(
      . as $c
      | (if $c.kind == "sa_key" then "sa_key" else "api_key" end) as $source
      | (if $c.kind == "sa_key" then $c.id else "apikey:\($c.id)" end) as $usage_id
      | $seen["\($c.project)|\($source)|\($usage_id)"] as $last
      | (($ARGS.named.now - ($c.created | epoch)) / 86400 | floor) as $age
      | ([$window, $age] | min) as $unused_days
      | . + {
          basis: (if $c.kind == "sa_key" then "iam authn_events_count" else "serviceruntime request_count credential_id" end),
          last_seen: ($last // null),
          status:
            (if ($ok["\($c.project)|\($source)"] // "failed") != "ok" then "unknown"
             elif $last != null then "used (\($last | day))"
             elif $c.kind == "api_key" and (($api_evidence | index($c.project)) == null) then "unknown"
             elif $clamped and $age >= $window then "unused \($window)d (retention window)"
             else "unused \($unused_days)d" end)})
  | sort_by([.project, .kind, .owner, .id])
end
