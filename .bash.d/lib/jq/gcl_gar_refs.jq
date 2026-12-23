# Turns one gcloud listing into image-reference rows for gcl-gar-usage.
# --arg source  run-service|run-revision|run-job|function|app-version|instance-template|instance
# --arg project the project that was listed
# Rows: {project, kind, name, location, service, image}; "function-map" rows carry no image.
def run_location: .metadata.labels["cloud.googleapis.com/location"] // "-";
def run_service: .metadata.labels["serving.knative.dev/service"] // .metadata.name;
def container_images($declaration):
  [$declaration | scan("image:\\s*['\"]?([^\\s'\"]+)") | .[0]];
def declaration_images:
  [.[]? | select(.key == "gce-container-declaration") | .value | container_images(.)[]];
def row($kind; $name; $location; $service; $image):
  {project: $project, kind: $kind, name: $name, location: $location, service: $service, image: $image};

.[]? |
if $source == "run-service" then
  . as $r | (.spec.template.spec.containers[]?.image) as $i | row("run-service"; $r.metadata.name; ($r | run_location); $r.metadata.name; $i)
elif $source == "run-revision" then
  . as $r
  | ([$r.spec.containers[]?.image] + [$r.status.imageDigest // empty] + [$r.status.containerStatuses[]?.imageDigest // empty])[]
  | . as $i | row("run-revision"; $r.metadata.name; ($r | run_location); ($r | run_service); $i)
elif $source == "run-job" then
  . as $r | (.spec.template.spec.template.spec.containers[]?.image) as $i | row("run-job"; $r.metadata.name; ($r | run_location); $r.metadata.name; $i)
elif $source == "function" then
  select(.environment == "GEN_2")
  | (.name | split("/")) as $n
  | row("function-map"; $n[-1]; $n[3]; (.serviceConfig.service // "" | split("/")[-1]); "")
elif $source == "app-version" then
  select(.version.deployment.container.image != null)
  | row("app-engine"; "\(.service)/\(.id)"; "-"; .service; .version.deployment.container.image)
elif $source == "instance-template" then
  . as $r | (.properties.metadata.items | declaration_images)[] as $i | row("instance-template"; $r.name; "global"; $r.name; $i)
elif $source == "instance" then
  . as $r | (.metadata.items | declaration_images)[] as $i | row("vm"; $r.name; ($r.zone // "-" | split("/")[-1]); $r.name; $i)
else
  empty
end
