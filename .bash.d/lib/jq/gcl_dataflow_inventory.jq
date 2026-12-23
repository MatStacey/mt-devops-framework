# Reduces gcloud output for gcl-dataflow-inventory. All inputs arrive as named args.
#   --arg part      job-list | job-asset | instance-asset | rows | duplicates
#   --arg project   (the first three) the project that was read
#   --slurpfile jobs, assets   (rows, duplicates) job lines and asset lines of every project
# Asset lines end with a {kind:"done", source, project} line once a search was read in full.
def lower: ascii_downcase;
def sentinel($source): {kind: "done", source: $source, project: $ARGS.named.project};
def job_resource: .versionedResources[0].resource // {};
def user_agent: job_resource.environment.userAgent // {};
def runtime($ua):
  if ($ua["java.version"] // null) != null then "java:\($ua["java.version"])"
  elif ($ua["python.version"] // null) != null then "python:\($ua["python.version"])"
  elif (($ua.name // "") | test("Python [0-9.]+")) then "python:\(($ua.name | capture("Python (?<v>[0-9.]+)").v))"
  else "unknown" end;
def machine_summary($instances):
  $instances | group_by(.machine) | map("\(.[0].machine)×\(length)") | join(",");
def present($source; $project): [$ARGS.named.assets[] | select(.kind == "done" and .source == $source and .project == $project)] | length > 0;

if $ARGS.named.part == "job-list" then
  .[]? | {project: $ARGS.named.project, region: (.location // "unknown"), name, id, type: ((.type // "unknown") | lower)}
elif $ARGS.named.part == "job-asset" then
  (.[]? | user_agent as $ua | job_resource as $r
    | {kind: "job", project: $ARGS.named.project, id: (.name | split("/")[-1]),
       sdk: ($ua.version // "unknown"), runtime: runtime($ua),
       runner: ($r.environment.sdkPipelineOptions.options.runner // "unknown")}),
  sentinel("job")
elif $ARGS.named.part == "instance-asset" then
  (.[]? | {kind: "instance", project: $ARGS.named.project, job: (.labels.dataflow_job_id // null),
           machine: ((.versionedResources[0].resource.machineType // .additionalAttributes.machineType // "unknown") | split("/")[-1])}),
  sentinel("instance")
elif $ARGS.named.part == "rows" then
  [$ARGS.named.jobs[] | . as $j
   | ([$ARGS.named.assets[] | select(.kind == "job" and .project == $j.project and .id == $j.id)] | .[0]) as $a
   | ([$ARGS.named.assets[] | select(.kind == "instance" and .project == $j.project and .job == $j.id)]) as $workers
   | present("instance"; $j.project) as $workers_read
   | {project: $j.project, region: $j.region, name: $j.name, id: $j.id, type: $j.type,
      sdk: ($a.sdk // "unknown"), runtime: ($a.runtime // "unknown"), runner: ($a.runner // "unknown"),
      machine_types: (if $workers_read then (if ($workers | length) > 0 then machine_summary($workers) else "none" end) else "unknown" end),
      workers: (if $workers_read then ($workers | length) else "unknown" end)}]
  | sort_by([.project, .region, .name])
else
  [$ARGS.named.jobs[]] | group_by([.project, .name])
  | map(select((map(.region) | unique | length) > 1) | "\(.[0].project)/\(.[0].name): \(map(.region) | unique | join(", "))")[]
end
