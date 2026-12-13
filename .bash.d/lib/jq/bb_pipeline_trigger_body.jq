# Input: the variables array. Variables: branch, commit, pattern (strings, ""
# when unused) and pr (null, or {id, source, destination, source_hash,
# destination_hash}). Output: the body for POST /pipelines/.
. as $variables
| (if $pr != null then
    {
      type: "pipeline_pullrequest_target",
      source: $pr.source,
      destination: $pr.destination,
      destination_commit: {hash: $pr.destination_hash},
      commit: {type: "commit", hash: $pr.source_hash},
      pullrequest: {id: $pr.id},
      selector: {type: "pull-requests", pattern: $pattern}
    }
  else
    (if $branch != "" then {type: "pipeline_ref_target", ref_type: "branch", ref_name: $branch}
    else {type: "pipeline_commit_target", commit: {type: "commit", hash: $commit}} end)
    + (if $pattern != "" then {selector: {type: "custom", pattern: $pattern}} else {} end)
  end) as $target
| {target: $target} + (if ($variables | length) > 0 then {variables: $variables} else {} end)
