# Reduces Bitbucket JSON for bb-repo-create. --arg part selects the output; text
# from the API has control characters replaced by spaces; secured variables'
# values are never read.
#   body          (input: the source repository) the POST body for the new one, with the
#                 source's privacy (private only when the source does not say);
#                 --arg description adds a description when not empty
#   settings      (input: the source repository, --argjson pipelines) one line
#                 "project=<key> private=<bool> fork_policy=<p> pipelines=<on|off>"
#   plain_names   (input: the variables array) names of plain variables, comma separated
#   secured_names (input: the variables array) names of secured variables, comma separated
#   plain_bodies  (input: the variables array) one compact POST body per plain variable
def plain: tostring | gsub("[\u0000-\u001f\u007f-\u009f]"; " ");
def names($secured): [.[] | select((.secured == true) == $secured) | .key | plain] | join(", ");

if $part == "body" then
  {scm: (.scm // "git"), project: {key: .project.key}, is_private: (if .is_private == null then true else .is_private end), fork_policy: (.fork_policy // "no_public_forks")}
  + (if ($ARGS.named.description // "") == "" then {} else {description: $ARGS.named.description} end)
elif $part == "settings" then
  "project=\(.project.key | plain) private=\(.is_private) fork_policy=\(.fork_policy // "-" | plain) pipelines=\(if $ARGS.named.pipelines then "on" else "off" end)"
elif $part == "plain_names" then names(false)
elif $part == "secured_names" then names(true)
elif $part == "plain_bodies" then
  .[] | select(.secured != true) | {key, value: (.value // ""), secured: false}
else
  empty
end
