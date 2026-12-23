# Reduces IAM policies and role expansions for gcl-iam-can. Run with -n.
# --arg part selects the output. Text from IAM has control characters replaced
# by spaces.
#   matches  --arg member, --arg project, --slurpfile scopes (one {scope, bindings} each)
#            -> array of {role, scope, kind: yes|conditional|possible, via} for
#               the bindings that can apply to the member
#   answer   --slurpfile matches, --slurpfile roles ({role: [permissions] | null}),
#            --argjson permissions, --argjson denied
#            -> array of {permission, status, role, scope, via}
#   tsv      --slurpfile answers -> "permission<TAB>status<TAB>role<TAB>scope" rows
def plain: tostring | gsub("[\u0000-\u001f\u007f-\u009f]"; " ");
def basic_conveniences: {"roles/viewer": "projectViewer:", "roles/editor": "projectEditor:", "roles/owner": "projectOwner:"};
def public_members: ["allUsers", "allAuthenticatedUsers"];
def group_prefixes: ["group:", "domain:"];
def rank: {"yes": 3, "conditional": 2, "possible": 1};

if $part == "matches" then
  [$ARGS.named.scopes[] | select(.scope == "project") | .bindings[]?
     | select(.members | index($ARGS.named.member)) | select(basic_conveniences[.role] != null)
     | {role, conditional: (.condition != null)}] as $basic
  | [$ARGS.named.scopes[] | .scope as $scope | .bindings[]?
     | . as $b | ($b.members // []) as $members
     | ($b.condition.title // "-" | plain) as $title
     | (if $members | index($ARGS.named.member) then
          [{kind: (if $b.condition != null then "conditional" else "yes" end), via: $title}]
        else [] end)
       + (if ($members | map(IN(public_members[])) | any) then
            [{kind: (if $b.condition != null then "conditional" else "yes" end), via: $title}]
          else [] end)
       + ([$basic[] | "\(basic_conveniences[.role])\($ARGS.named.project)" as $convenience | . as $held
           | select(($members | index($convenience)) != null)
           | {kind: (if $held.conditional or $b.condition != null then "conditional" else "yes" end),
              via: (if $b.condition != null then $title else $convenience end)}])
       + (([$members[] | select(. != $ARGS.named.member) | select(. as $x | group_prefixes | map(. as $p | $x | startswith($p)) | any)
            | split(":")[0]] | unique) as $kinds
          | if ($kinds | length) > 0 then [{kind: "possible", via: ($kinds | join("/"))}] else [] end)
     | .[] | {role: $b.role, scope: $scope, kind, via}]
elif $part == "answer" then
  ($ARGS.named.roles | add // {}) as $expanded
  | ($ARGS.named.matches[0]) as $matched
  | $ARGS.named.permissions[]
  | . as $permission
  | [$matched[] | . as $m | select(($expanded[$m.role] // null) != null and ($expanded[$m.role] | index($permission)))] as $granting
  | [$matched[] | select($expanded[.role] == null)] as $unknown_roles
  | ($granting | sort_by(-rank[.kind]) | .[0]) as $best
  | if $best != null then
      {permission: $permission, role: $best.role, scope: $best.scope,
       status: (if $best.kind == "yes" then "yes"
                elif $best.kind == "conditional" then "possible (via condition: \($best.via))"
                else "possible (via \($best.via))" end)}
    elif ($unknown_roles | length) > 0 or ($ARGS.named.denied | length) > 0 then
      {permission: $permission, status: "unknown", role: ($unknown_roles[0].role // "-"), scope: ($unknown_roles[0].scope // "-")}
    else
      {permission: $permission, status: "no", role: "-", scope: "-"}
    end
elif $part == "tsv" then
  $ARGS.named.answers[0][] | [.permission, .status, .role, .scope] | map(plain) | join("\t")
else
  empty
end
