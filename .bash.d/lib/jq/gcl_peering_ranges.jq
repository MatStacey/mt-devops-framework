# Reduces gcloud output for gcl-peering-preflight. All inputs arrive as named args.
#   --arg part      subnets | regions | connectors | addresses | routes | firewall | peerings | findings
#   --arg side      A or B           --arg path   projects/<p>/global/networks/<n>   --arg network   <n>
#   --arg peering   (routes) the peering the routes were read from
#   --slurpfile range_pairs, rule_pairs_a, rule_pairs_b, open_rules, unknown   (findings)
def norm: if type == "string" then sub("^https://(www|compute)\\.googleapis\\.com/compute/(v1|beta|alpha)/"; "") else "" end;
def last_segment: split("/") | last;
def on_network: (.network | norm) == $ARGS.named.path;
def range($kind; $name; $region; $cidr): {side: $ARGS.named.side, kind: $kind, name: $name, region: $region, cidr: $cidr};
def ports: (.allowed // []) | map((.IPProtocol // "") + (if .ports then ":" + (.ports | join(",")) else "" end)) | join(",");
def subnet_kinds: ["subnet-primary", "subnet-secondary", "subnet-ipv6"];
def exchanged_kinds: subnet_kinds + ["connector"];
def exchanged: .kind | IN(exchanged_kinds[]);
def range_finding($left; $right):
  if ($left.kind | IN(subnet_kinds[])) and ($right.kind | IN(subnet_kinds[])) then "SUBNET_OVERLAP"
  elif [$left.kind, $right.kind] | index("connector") then "CONNECTOR_OVERLAP"
  elif [$left.kind, $right.kind] | index("psa-range") then "PSA_OVERLAP"
  elif [$left.kind, $right.kind] | index("psc-address") then "PSC_OVERLAP"
  else "ROUTE_OVERLAP" end;
def row($finding; $left; $right; $detail):
  {finding: $finding,
   left_kind: ($left.kind // "-"), left_name: ($left.name // "-"), left_cidr: ($left.cidr // "-"),
   right_kind: ($right.kind // "-"), right_name: ($right.name // "-"), right_cidr: ($right.cidr // "-"),
   detail: $detail};
def rule_detail($side; $rule): "rule on \($side): priority=\($rule.priority) \($rule.protocols)";

if $ARGS.named.part == "subnets" then
  .[]? | select(on_network) | (.region | last_segment) as $region | .name as $name
  | range("subnet-primary"; $name; $region; .ipCidrRange),
    (.secondaryIpRanges[]? | range("subnet-secondary"; "\($name)/\(.rangeName)"; $region; .ipCidrRange)),
    ([.internalIpv6Prefix, .externalIpv6Prefix, .ipv6CidrRange] | map(select(. != null)) | unique[] | range("subnet-ipv6"; $name; $region; .))
elif $ARGS.named.part == "regions" then
  [.[]? | select(on_network) | .region | last_segment] | unique[]
elif $ARGS.named.part == "peerings" then
  .peerings[]? | select(.state == "ACTIVE") | .name
elif $ARGS.named.part == "connectors" then
  .[]? | select(((.network // "") | last_segment) == $ARGS.named.network and .ipCidrRange != null)
  | range("connector"; (.name | last_segment); (.name | split("/")[3] // "-"); .ipCidrRange)
elif $ARGS.named.part == "addresses" then
  .[]? | select(on_network and (.purpose == "VPC_PEERING" or .purpose == "PRIVATE_SERVICE_CONNECT") and .address != null)
  | range(if .purpose == "VPC_PEERING" then "psa-range" else "psc-address" end; .name; "global";
          "\(.address)/\(.prefixLength // (if (.address | contains(":")) then 128 else 32 end))")
elif $ARGS.named.part == "routes" then
  .[]? | select(.destRange != null and (.destRange | test("/0$") | not))
  | range("peered-route"; $ARGS.named.peering; (.nextHopRegion // "-" | last_segment); .destRange)
elif $ARGS.named.part == "firewall" then
  .[]? | select(on_network and .direction == "INGRESS" and ((.disabled // false) | not) and ((.allowed // []) | length) > 0)
  | . as $rule
  | if ((.sourceRanges // []) | length) == 0 then {kind: "firewall-skipped", name: .name}
    else .sourceRanges[] | {side: $ARGS.named.side, kind: "firewall-rule", name: $rule.name, cidr: ., priority: $rule.priority, protocols: ($rule | ports)} end
else
  ([$ARGS.named.range_pairs[0][]? | select((.left | exchanged) or (.right | exchanged)) | row(range_finding(.left; .right); .left; .right; .relation)]
   + [$ARGS.named.rule_pairs_a[0][]? | row("NEWLY_ADMITS"; .left; .right; "\(rule_detail("A"; .left)); \(.relation)")]
   + [$ARGS.named.rule_pairs_b[0][]? | row("NEWLY_ADMITS"; .right; .left; "\(rule_detail("B"; .left)); \(.relation)")]
   + [$ARGS.named.open_rules[] | row("ALREADY_OPEN"; (if .side == "A" then . else {} end); (if .side == "B" then . else {} end);
                                      "\(rule_detail(.side; .)); sources include \(.cidr)")]
   + [$ARGS.named.unknown[] | row("UNKNOWN_SECTION"; {kind: "section", name: "\(.side)/\(.section)"}; {}; .status)])
  | unique | sort_by([.finding, .left_name, .right_name, .left_cidr])
end
