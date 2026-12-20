# Reduces gcloud JSON for gcl-mig-diagnose. --arg part, and for some parts
# --argjson recent (how many) or --arg hc_url. Rows are tab separated; control
# characters in remote text become spaces; log payloads are never read.
#   config     a managed instance group: size, template, health check, delay, update type
#   hc         a health check: protocol, port, path, interval, timeout, healthy, unhealthy
#   machine    an instance template: its machine type
#   errors     MIG errors: "C<TAB>count<TAB>code" (most frequent first) and
#              "R<TAB>timestamp<TAB>instance<TAB>code" (newest first, --argjson recent)
#   instances  managed instances: "N<TAB>name<TAB>status<TAB>action<TAB>health<TAB>last errors"
#              and "ID<TAB>numeric id"
#   oom        log entries: "instance id<TAB>count<TAB>latest"
def plain: tostring | gsub("[\u0000-\u001f\u007f-\u009f]"; " ");
def last_segment: if . == null or . == "" then "-" else split("/")[-1] end;
def or_dash: if . == null or . == "" or . == [] then "-" else . end;

if $part == "config" then
  [(.targetSize // "-"), ((.versions[0].instanceTemplate // .instanceTemplate) | or_dash),
   ((.autoHealingPolicies[0].healthCheck) | or_dash),
   (.autoHealingPolicies[0].initialDelaySec // "-"), (.updatePolicy.type // "-")]
elif $part == "hc" then
  ((.httpHealthCheck // .httpsHealthCheck // .http2HealthCheck // .tcpHealthCheck // .sslHealthCheck // .grpcHealthCheck // {}) as $check
   | [(.type // "-"), ($check.port // "-"), ($check.requestPath // "-"), (.checkIntervalSec // "-"),
      (.timeoutSec // "-"), (.healthyThreshold // "-"), (.unhealthyThreshold // "-")])
elif $part == "machine" then
  [(.properties.machineType // "-") | last_segment]
elif $part == "errors" then
  ((group_by(.error.code) | map({code: (.[0].error.code // "-"), count: length}) | sort_by(-.count))[]
   | ["C", .count, .code]),
  ((sort_by(.timestamp) | reverse | .[0:$recent])[]
   | ["R", (.timestamp // "-"), (.instanceActionDetails.instance | last_segment), (.error.code // "-")])
elif $part == "instances" then
  (.[] | ["N", (.instance | last_segment), (.instanceStatus // "-"), (.currentAction // "-"),
          ([.instanceHealth[]?.detailedHealthState] | join(",") | or_dash),
          ([.lastAttempt.errors.errors[]?.code] | join(",") | or_dash)]),
  (.[] | .id | select(. != null) | tostring | select(test("^[0-9]+$")) | ["ID", .])
elif $part == "oom" then
  (group_by(.resource.labels.instance_id)
   | map({id: (.[0].resource.labels.instance_id // "-"), count: length, latest: (map(.timestamp) | max)}))[]
  | [.id, .count, (.latest // "-")]
else
  empty
end
| if type == "array" then map(plain) | join("\t") else . end
