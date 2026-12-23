# Joins Artifact Registry images with the references to them for gcl-gar-usage.
# --arg part      pending (index images whose children still have to be read) | rows
# --slurpfile images (image objects), refs (reference rows), edges ({package,parent,child|fetched} lines)
# --argjson incomplete (a reference source could not be read), max_users, index_media (array)
def ref_re: "^(?<host>[a-z0-9-]+-docker\\.pkg\\.dev)/(?<project>[^/]+)/(?<repo>[^/]+)/(?<img>[^@:]+)(?::(?<tag>[^@]+))?(?:@(?<digest>sha256:[a-f0-9]{64}))?$";
def digest_ok: type == "string" and test("^sha256:[a-f0-9]{64}$");
def key($package; $digest): "\($package)@\($digest)";

($images | map({key: "\(.package):\(.tags[]?)", value: .digest}) | from_entries) as $tag_digest
| ($refs | map(select(.kind == "function-map") | {key: "\(.project)/\(.location)/\(.service)", value: .name}) | from_entries) as $functions
| ($refs | map(select(.kind != "function-map" and .image != "")
    | (.image | capture(ref_re)?) as $p
    | select($p != null)
    | "\($p.host)/\($p.project)/\($p.repo)/\($p.img)" as $package
    | ($p.digest // $tag_digest["\($package):\($p.tag)"]) as $digest
    | select($digest != null)
    | ($functions["\(.project)/\(.location)/\(.service)"]) as $fn
    | {package: $package, digest: $digest, project, location,
       kind: (if $fn != null and (.kind == "run-service" or .kind == "run-revision") then "function" else .kind end),
       name: ($fn // .name)})) as $resolved
| ($resolved | group_by(key(.package; .digest)) | map({key: key(.[0].package; .[0].digest), value: (unique_by([.kind, .project, .location, .name]))}) | from_entries) as $direct
| ($edges | map(select(.child != null and (.child | digest_ok)))) as $links
| def ancestors($package; $digest):
    [$links[] | select(.package == $package and .child == $digest) | .parent] as $parents
    | $parents + ($parents | map(ancestors($package; .)) | add // []);
  if $part == "pending" then
    ($edges | map(select(.fetched == true) | key(.package; .parent))) as $fetched
    | [$images[] | select(.media as $m | $index_media | index($m))
       | select(key(.package; .digest) as $k | ($direct[$k] != null) or ($links | any(key(.package; .child) == $k)))
       | select(key(.package; .digest) as $k | $fetched | index($k) | not)]
    | unique_by(key(.package; .digest))[]
    | [.package, .digest] | @tsv
  else
    [$images[] | . as $img
     | ($direct[key($img.package; $img.digest)] // []) as $own
     | (ancestors($img.package; $img.digest) | unique | map($direct[key($img.package; .)] // []) | add // []) as $inherited
     | (($own + $inherited) | unique_by([.kind, .project, .location, .name])) as $all
     | {project: ($img.package | split("/")[1]), package: $img.package, digest: $img.digest,
        tags: $img.tags, uploaded: $img.uploaded,
        status: (if ($all | length) > 0 then "in-use" elif $incomplete then "unknown" else "unreferenced" end),
        refs: ($all | length),
        kinds: ($all | map(.kind) | unique),
        cross_project_refs: ($all | map(select(.project != ($img.package | split("/")[1]))) | length),
        via_index: (($own | length) == 0 and ($inherited | length) > 0),
        users: ($all | map("\(.kind):\(.location)/\(.name)") | .[:$max_users])}]
    | sort_by([.package, .uploaded])
  end
