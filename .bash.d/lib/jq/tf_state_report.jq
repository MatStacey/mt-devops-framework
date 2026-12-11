# tf-state-summary's report: flags and rendering for the per-object records
# built from tf_state_summary.jq output (which holds no state content).
# Input: [{object, size, updated, summary: {version, supported, serial,
#          terraform_version, lineage, resources[, addresses]}}]
# Variables: format ("json" for an array of rows, "tsv" for text rows with
# any addresses indented beneath).
# Flags: UNSUPPORTED (state format other than v4), EMPTY (no resources),
# DUP_LINEAGE (another listed object has the same lineage), or "-".

def flag_codes: {unsupported: "UNSUPPORTED", empty: "EMPTY", dup: "DUP_LINEAGE", none: "-"};

([.[].summary | select(.supported and .lineage != null) | .lineage] | group_by(.) | map(select(length > 1) | .[0])) as $shared
| [
    .[]
    | .summary as $s
    | {
        object,
        serial: $s.serial,
        tf_version: $s.terraform_version,
        lineage: $s.lineage,
        updated,
        size,
        resources: (if $s.supported then $s.resources else null end),
        flags: ([
          (select($s.supported | not) | flag_codes.unsupported),
          (select($s.supported and $s.resources == 0) | flag_codes.empty),
          (select($s.supported and $s.lineage != null and ($shared | index($s.lineage)) != null) | flag_codes.dup)
        ] | if length == 0 then flag_codes.none else join(",") end)
      }
    + (if $s.addresses then {addresses: $s.addresses} else {} end)
  ]
| if $format == "json" then .
  else .[]
    | ([.object, .serial, .tf_version, .lineage, .updated, .size, .resources, .flags] | map(. // "-" | tostring) | @tsv),
      (.addresses[]? | "  \(.)")
  end
