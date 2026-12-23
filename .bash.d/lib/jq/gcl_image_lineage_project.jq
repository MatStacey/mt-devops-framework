# Keeps only the fields gcl-image-lineage joins on, so startup scripts, other
# metadata and the rest of each resource are never held or saved.
#   --arg section   instances | disks | templates | migs      --arg project   the project listed
def keep_metadata: {items: [.items[]? | select(.key == "created-by" or .key == "instance-template") | {key, value}]};
{project: $project,
 items: [.[]? |
  if $section == "instances" then {name, zone, disks: [.disks[]? | {boot, source}], metadata: (.metadata // {} | keep_metadata)}
  elif $section == "disks" then {selfLink, sourceImage}
  elif $section == "templates" then {name, properties: {disks: [.properties.disks[]? | {boot, initializeParams: {sourceImage: .initializeParams.sourceImage}}]}}
  else {name, zone, region, instanceTemplate, versions: [.versions[]? | {instanceTemplate}]} end]}
