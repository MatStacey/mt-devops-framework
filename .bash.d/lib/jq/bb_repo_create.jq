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
def private_value: if .is_private == null then true else .is_private end;
def fork_policy_value: .fork_policy // "no_public_forks";
def names($secured): [.[] | select((.secured == true) == $secured) | .key | plain] | join(", ");

if $part == "body" then
  {scm: (.scm // "git"), project: {key: .project.key}, is_private: private_value, fork_policy: fork_policy_value}
  + (if ($ARGS.named.description // "") == "" then {} else {description: $ARGS.named.description} end)
elif $part == "settings" then
  "project=\(.project.key | plain) private=\(private_value) fork_policy=\(fork_policy_value | plain) pipelines=\(if $ARGS.named.pipelines then "on" else "off" end)"
elif $part == "plain_names" then names(false)
elif $part == "secured_names" then names(true)
elif $part == "plain_bodies" then
  .[] | select(.secured != true) | {key, value: (.value // ""), secured: false}
else
  empty
end
