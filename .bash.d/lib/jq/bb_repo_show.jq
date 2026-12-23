# Reduces Bitbucket JSON for bb-repo-show. --arg part selects the reduction; no
# variable value is ever read, only its key and secured flag; control characters in
# remote text become spaces.
#   repository     (input: the repository) settings as {key: value}
#   head           (input: a commits page) the head commit's short hash and date
#   pipelines      (input: pipelines_config) whether Pipelines is enabled
#   restrictions   (input: the branch restrictions array)
#   environments   (input: the environments array) name -> type
#   env_vars       (input: one environment's variables, --arg env) "<env>/<KEY>" -> plain|secured
#   repo_vars      (input: the variables array) key -> plain|secured
#   reviewers      (input: the effective default reviewers array) name -> reviewer type
#   text           (input: {area: {key: value} | "unreadable"}) "## area" sections of key<TAB>value rows
#   compare        (input: {left, right}) "area<TAB>key<TAB>left<TAB>right<TAB>status" rows
def plain: tostring | gsub("[\u0000-\u001f\u007f-\u009f]"; " ");
def flag: if .secured == true then "secured" else "plain" end;
def entries: map({key: .k, value: .v}) | from_entries;
def volatile($area; $key): $area == "main-branch" or ($area == "repository" and $key == "created");
def cell($v): if $v == null then "-" elif ($v | type) == "string" then $v else ($v | tostring) end;

if $part == "repository" then
  {main_branch: (.mainbranch.name // "-" | plain), private: (.is_private | plain), project: (.project.key // "-" | plain),
   fork_policy: (.fork_policy // "-" | plain), scm: (.scm // "-" | plain), created: (.created_on // "-" | plain)}
elif $part == "head" then
  (.values[0] // {}) | if . == {} then {} else {head_commit: ((.hash // "-") | .[0:12] | plain), head_date: (.date // "-" | plain)} end
elif $part == "pipelines" then
  {enabled: ((.enabled // false) | plain)}
elif $part == "restrictions" then
  map({k: "\(.kind // "-") \(.branch_match_kind // "-") \(.pattern // .branch_type // "-")" | plain,
       v: "value=\(.value // "-") users=\((.users // []) | length) groups=\((.groups // []) | length)" | plain}) | entries
elif $part == "environments" then
  map({k: (.name // "-" | plain), v: "type=\(.environment_type.name // "-")" | plain}) | entries
elif $part == "env_vars" then
  map({k: "\($ARGS.named.env | plain)/\(.key | plain)", v: flag}) | entries
elif $part == "repo_vars" then
  map({k: (.key | plain), v: flag}) | entries
elif $part == "reviewers" then
  map({k: (.user.display_name // .user.nickname // "-" | plain), v: (.reviewer_type // "-" | plain)}) | entries
elif $part == "text" then
  to_entries[]
  | "## \(.key)",
    (if .value == "unreadable" then "unreadable"
     else (.value | to_entries[] | "\(.key)\t\(.value)") end)
elif $part == "compare" then
  . as $in
  | ((.left | keys) + (.right | keys) | unique) as $areas
  | $areas[] as $area
  | $in.left[$area] as $l | $in.right[$area] as $r
  | if $l == "unreadable" or $r == "unreadable" then
      [$area, "-", (if $l == "unreadable" then "unreadable" else "readable" end),
       (if $r == "unreadable" then "unreadable" else "readable" end), "unreadable"] | join("\t")
    else
      (($l // {}) | keys) + (($r // {}) | keys) | unique[] as $key
      | select(volatile($area; $key) | not)
      | ($l // {})[$key] as $lv | ($r // {})[$key] as $rv
      | [$area, $key, cell($lv), cell($rv),
         (if $lv == null then "only-right" elif $rv == null then "only-left" elif $lv == $rv then "same" else "differs" end)]
      | join("\t")
    end
else
  empty
end
