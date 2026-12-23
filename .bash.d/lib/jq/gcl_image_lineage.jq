# Joins VMs, instance templates, MIGs and images for gcl-image-lineage. Inputs are named args.
#   --arg part      refs | families | rows
#   --slurpfile instances, disks, templates, migs   one {project, items} line per project
#   --slurpfile images      {ref, status: ok|missing|denied|failed, image}   (one per image or family ref)
#   --slurpfile families    {key: "<project>/<family>", status, latest}
#   --argjson now (epoch seconds), before (epoch seconds or null)   --arg image_re ("" for all)
def norm: if type == "string" then sub("^https://[a-z.]*googleapis\\.com/compute/[a-z0-9]+/"; "") | sub("^/"; "") else null end;
def absolute($project): norm | if . == null then null elif startswith("global/") then "projects/\($project)/\(.)" else . end;
def last_segment: split("/") | last;
def parts: if . == null then null else (capture("^projects/(?<project>[^/]+)/global/images/(?<rest>.+)$")? // null) end;
def is_family: (parts | .rest // "") | startswith("family/");
def epoch:
  . as $s | ($s[0:19] + "Z" | fromdateiso8601) as $utc
  | ($s | capture("(?<sign>[+-])(?<h>[0-9]{2}):(?<m>[0-9]{2})$")? // null) as $offset
  | if $offset == null then $utc
    else $utc - (if $offset.sign == "-" then -1 else 1 end) * ((($offset.h | tonumber) * 3600) + (($offset.m | tonumber) * 60)) end;
def metadata($key): ([.metadata.items[]? | select(.key == $key) | .value] | first) // null;
def keyed($project; $value): "\($project)|\($value)";
def records($file): [$file[] | . as $r | $r.items[]? | . + {_project: $r.project}];

records($ARGS.named.disks) as $disks
| records($ARGS.named.instances) as $vms
| records($ARGS.named.templates) as $templates
| records($ARGS.named.migs) as $migs
| ($disks | map(. as $d | {key: keyed($d._project; $d.selfLink | norm), value: {image: ($d.sourceImage | absolute($d._project)), has_disk: true}}) | from_entries) as $disk_map
| ($ARGS.named.images | map({key: .ref, value: .}) | from_entries) as $image_map
| ($ARGS.named.families | map({key: .key, value: .}) | from_entries) as $family_map
| def boot_source: [.disks[]? | select(.boot == true)] | first | .source | norm;
  def template_ref: . as $t | ([$t.properties.disks[]? | select(.boot == true)] | first | .initializeParams.sourceImage) | absolute($t._project);
  def vm_ref: keyed(._project; boot_source) as $k | ($disk_map[$k] // null) | if . == null then {unread: true} else {image: .image} end;
  def concrete($ref):
    if $ref == null then null
    elif ($ref | is_family) then
      ($image_map[$ref] // null) | if . != null and .status == "ok" then "projects/\($ref | parts | .project)/global/images/\(.image.name)" else null end
    else $ref end;
  if $ARGS.named.part == "refs" then
    ([$vms[] | vm_ref | .image // empty] + [$templates[] | (template_ref // empty)])
    | unique[] | parts | select(. != null)
    | if .rest | startswith("family/") then ["family", .project, (.rest | sub("^family/"; ""))] else ["image", .project, .rest] end | @tsv
  elif $ARGS.named.part == "families" then
    [$templates[] | template_ref as $r | select($r != null and ($r | is_family | not))
     | ($image_map[$r] // null) | select(. != null and .status == "ok" and (.image.family // "") != "")
     | "\($r | parts | .project)\t\(.image.family)"] | unique[]
  else
    ($migs | map({key: keyed(._project; "\(.zone // .region | norm | last_segment)/\(.name)"),
                  value: ([(.versions[]?.instanceTemplate), .instanceTemplate] | map(select(. != null) | last_segment) | unique)}) | from_entries) as $mig_templates
    | ($templates | map({key: keyed(._project; .name), value: template_ref}) | from_entries) as $template_refs
    | def describe($ref; $pinned):
        ($ref | parts) as $p
        | ($image_map[$ref // ""] // null) as $entry
        | (if $ref == null then {status: "none"} else ($entry // {status: "failed"}) end) as $e
        | ($e.image // {}) as $img
        | ($img.creationTimestamp // null) as $created
        | {image: (if $ref == null then "(snapshot/machine image)" elif $e.status == "ok" then $img.name else ($p.rest // "unknown" | sub("^family/"; "")) end),
           family: (if $e.status == "ok" then ($img.family // "-") elif ($ref // "" | is_family) then ($p.rest | sub("^family/"; "")) else "-" end),
           image_project: ($p.project // "-"),
           created: ($created // "-"),
           age_days: (if $created then (($ARGS.named.now - ($created | epoch)) / 86400 | floor) else null end),
           state: (if $e.status == "ok" then ($img.deprecated.state // "ACTIVE" | ascii_downcase)
                   elif $e.status == "missing" then "deleted" elif $e.status == "none" then "-" else "unknown" end),
           flags: ([(if $created and $ARGS.named.before != null and ($created | epoch) < $ARGS.named.before then "BEFORE" else empty end),
                    (if $e.status == "ok" and ($img.deprecated.state // "") == "DEPRECATED" then "DEPRECATED" else empty end),
                    (if $e.status == "ok" and ($img.deprecated.state // "") == "OBSOLETE" then "OBSOLETE" else empty end),
                    (if $e.status == "missing" or ($img.deprecated.state // "") == "DELETED" then "DELETED" else empty end),
                    (if $e.status == "denied" or $e.status == "failed" then "UNRESOLVED" else empty end),
                    (if $pinned and $e.status == "ok" and (($img.family // "") != "")
                        and (($family_map["\($p.project)/\($img.family)"] // null) as $f
                             | $f != null and $f.status == "ok" and $f.latest.name != $img.name
                             and ($f.latest.creationTimestamp | epoch) > ($created | epoch)) then "NEWER_IN_FAMILY" else empty end)])};
      def mig_of($vm): ($vm | metadata("created-by")) as $by
        | if $by == null then null else ($by | capture("/(?<kind>zones|regions)/(?<scope>[^/]+)/instanceGroupManagers/(?<name>[^/]+)$")? // null) end;
      ([$vms[] | . as $vm
        | vm_ref as $r | ($r.image // null) as $ref
        | mig_of($vm) as $mig
        | (if $mig then keyed($vm._project; "\($mig.scope)/\($mig.name)") else null end) as $mig_key
        | ($mig_templates[$mig_key // ""] // []) as $current
        | ([$current[] | $template_refs[keyed($vm._project; .)] // null | concrete(.)]) as $current_refs
        | describe($ref; false) as $d
        | ($ref != null and ($current | length) > 0 and (($current_refs | index($ref)) == null)) as $differs
        | $d + {project: $vm._project, kind: "vm", location: ($vm.zone | norm | last_segment), name: $vm.name,
                mig: ($mig.name // "-"), template: (($vm | metadata("instance-template")) // "-" | last_segment)}
        | if $r.unread then .image = "unknown" | .state = "unknown" | .flags += ["UNRESOLVED"] else . end
        | if $differs then .flags += [if ($current_refs | index(null)) != null then "UNRESOLVED" else "DRIFT" end] else . end]
       + [$templates[] | . as $t | ($template_refs[keyed($t._project; $t.name)] // null) as $ref
          | describe($ref; ($ref != null and ($ref | is_family | not))) as $d
          | $d + {project: $t._project, kind: "template", location: "global", name: $t.name,
                  mig: ([$migs[] | select(._project == $t._project) | select(([(.versions[]?.instanceTemplate), .instanceTemplate] | map(select(. != null) | last_segment)) | index($t.name)) | .name] | unique | if length > 0 then join(",") else "-" end),
                  template: $t.name}])
      | map(.flags |= unique)
      | map(select(($ARGS.named.image_re == "") or (.image | test($ARGS.named.image_re))))
      | sort_by([.project, .kind, .location, .name])
  end
