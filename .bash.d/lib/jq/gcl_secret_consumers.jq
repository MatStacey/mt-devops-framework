# Reads one gcloud list for gcl-secret-consumers: Cloud Run services or jobs,
# or Cloud Functions. --arg kind (function|run-service|run-job), --arg project,
# --arg number (its project number, may be empty), --arg pattern, --argjson
# mirrors (the "region/name" services behind gen2 functions).
# Emits {consumers, mirrors}. Variable values are never read into the output.
def hit($text): $text != null and ($text | ascii_downcase | contains($pattern | ascii_downcase));

# A secret reference as {owner, secret}; $owner is the project of a short name
def ref($path; $owner):
  (if $path | startswith("projects/")
   then ($path | split("/")) as $parts | {owner: $parts[1], secret: $parts[3]}
   else {owner: $owner, secret: $path} end)
  | if .owner == null or .owner == "" or .owner == $number then .owner = $project else . end;
def shown: if .owner == $project then .secret else "projects/\(.owner)/secrets/\(.secret)" end;

def row($region; $name; $at; $ref; $source):
  select(hit($at) or hit($ref.secret))
  | {project: $project, kind: $kind, region: $region, name: $name, env_or_mount: $at,
     source: $source, secret: $ref.secret, owner: $ref.owner};

def run_rows($template; $annotations):
  .metadata.name as $name
  | (.metadata.labels["cloud.googleapis.com/location"] // "-") as $region
  # "alias:projects/n/secrets/name" pairs, used for other projects' secrets
  | ([$annotations[] | strings | split(",")[] | index(":") as $i | select($i)
      | {key: .[:$i], value: .[$i + 1:]}] | from_entries) as $aliases
  | ($template.containers[]?.env[]?
     | if .valueFrom.secretKeyRef then
         .valueFrom.secretKeyRef as $key
         | ref($aliases[$key.name] // $key.name; null) as $ref
         | row($region; $name; .name; $ref; "secret:\($ref | shown):\($key.key)")
       elif has("valueFrom") then empty
       else row($region; $name; .name; {}; "PLAIN") end),
    ($template.volumes[]? | select(.secret) | .name as $volume
     | ref($aliases[.secret.secretName] // .secret.secretName; null) as $ref
     | ([$template.containers[]?.volumeMounts[]? | select(.name == $volume) | .mountPath] | unique) as $mounts
     | (if $mounts == [] then ["-"] else $mounts end)[]
     | row($region; $name; .; $ref; "secret-volume:\($ref | shown)"));

def function_rows:
  (.name | split("/")) as $parts
  | $parts[3] as $region
  | $parts[-1] as $name
  | (.serviceConfig // .) as $config
  | (($config.environmentVariables // {}) | keys[] | row($region; $name; .; {}; "PLAIN")),
    ($config.secretEnvironmentVariables[]? | ref(.secret; .projectId) as $ref
     | row($region; $name; .key; $ref; "secret:\($ref | shown):\(.version)")),
    ($config.secretVolumes[]? | ref(.secret; .projectId) as $ref
     | row($region; $name; .mountPath; $ref; "secret-volume:\($ref | shown)"));

if $kind == "function" then
  {consumers: [.[] | function_rows],
   mirrors: [.[] | .serviceConfig.service // empty | split("/") | "\(.[3])/\(.[-1])"]}
else
  {mirrors: [],
   consumers: [.[]
     | "\(.metadata.labels["cloud.googleapis.com/location"])/\(.metadata.name)" as $id
     | select($kind != "run-service" or ($mirrors | index([$id]) | not))
     | if $kind == "run-job" then
         run_rows(.spec.template.spec.template.spec;
           [.spec.template.metadata.annotations["run.googleapis.com/secrets"],
            .spec.template.spec.template.metadata.annotations["run.googleapis.com/secrets"]])
       else
         run_rows(.spec.template.spec; [.spec.template.metadata.annotations["run.googleapis.com/secrets"]])
       end]}
end
