# Reads Cloud Run JSON for gcl-run-env. --arg env <variable name> and
# --arg part:
#   kind      a service: "missing", "secret <name>", "plain", "empty" or
#             "ambiguous" (containers set different literal values)
#   value     a service: the literal value itself, to be piped into a hash
#   serving   a service: the revisions that receive traffic or have a tag
#   live      a service: the revisions that receive traffic (tags do not count)
#   revisions a revision list: "name created holds" rows, oldest first
# Only "value" ever outputs a variable's value.
def entries($containers): [$containers[]?.env[]? | select(.name == $env)];
def literals: [.[] | select(has("valueFrom") | not) | .value // "" | select(. != "")] | unique;
def targets($traffic; $tagged): [$traffic[]? | select((.percent // 0) > 0 or ($tagged and .tag != null)) | .revisionName // empty];
def latest: if any(.spec.traffic[]?; .latestRevision == true)
  then [.status.latestReadyRevisionName, .status.latestCreatedRevisionName] else [] end;

if $part == "revisions" then
  sort_by(.metadata.creationTimestamp)[]
  | [.metadata.name, .metadata.creationTimestamp,
     (if (entries(.spec.containers) | literals) != [] then "yes" else "no" end)]
  | join("\t")
elif $part == "serving" or $part == "live" then
  # spec.traffic covers a change that status does not show yet
  ($part == "serving") as $tagged
  | (targets(.status.traffic; $tagged) + targets(.spec.traffic; $tagged) + latest)
  | map(select(. != null)) | unique[]
else
  entries(.spec.template.spec.containers) as $found
  | ($found | literals) as $literals
  | if $part == "value" then $literals[0]
    elif $found == [] then "missing"
    elif ($literals | length) > 1 then "ambiguous"
    elif $literals != [] then "plain"
    elif any($found[]; has("valueFrom")) then "secret \($found | map(.valueFrom.secretKeyRef.name // empty) | unique | join(","))"
    else "empty" end
end
