# Summarise one Terraform state file by allow-list: the output is built only
# from named, non-secret fields (format version, serial, terraform_version,
# lineage, and resource addresses made from mode/module/type/name/index_key).
# Instance attributes, sensitive_attributes, outputs and private blobs are
# never read, so they cannot appear in the output.
# Variables: with_addresses (boolean) adds the address list.
# Output: {version, supported, serial, terraform_version, lineage, resources[, addresses]}

def supported_version: 4;
def str: if type == "string" then . else null end;

# Address of one resource instance: [module.<m>.][data.]<type>.<name>[<index>]
def address($resource; $key):
  ($resource.module | str | if . then "\(.)." else "" end)
  + (if ($resource.mode | str) == "data" then "data." else "" end)
  + "\($resource.type | str // "?").\($resource.name | str // "?")"
  + (if ($key | type) == "number" then "[\($key)]"
     elif ($key | type) == "string" then "[\($key | tojson)]"
     else "" end);

if type != "object" then {version: null, supported: false}
elif .version != supported_version then {version: (.version | if type == "number" then . else null end), supported: false}
else
  [.resources[]? | . as $resource | ($resource.instances // [])[]? | address($resource; .index_key?)] as $addresses
  | {
      version: supported_version,
      supported: true,
      serial: (.serial | if type == "number" then . else null end),
      terraform_version: (.terraform_version | str),
      lineage: (.lineage | str),
      resources: ($addresses | length)
    }
  + (if $with_addresses then {addresses: $addresses} else {} end)
end
