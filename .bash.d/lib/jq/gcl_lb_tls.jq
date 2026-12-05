# Join HTTPS forwarding rules to their proxies, certificates and URL-map hosts.
# Input: none (jq -n). Slurped files: forwarding_rules, https_proxies,
# ssl_certificates, url_maps, cm_maps, cm_certificates, probes.
# Args: $project, $now (epoch), $warn_days, $default_port, $mode.
# $mode "targets" outputs "ip<TAB>port<TAB>host" lines to probe;
# $mode "rows" outputs an array of one row per (forwarding rule, certificate).

def resource_path: (. // "") | sub("^https://[^/]+/compute/[^/]+/"; "");
def short_name: (. // "") | split("/") | last // "-";
def cm_key: (capture("locations/(?<location>[^/]+)/certificates/(?<name>[^/]+)$") | "\(.location)/\(.name)") // .;

# A wildcard SAN covers exactly one label.
def covers($san; $host):
  ($san | ascii_downcase) as $s
  | ($host | ascii_downcase) as $h
  | $s == $h
    or (($s | startswith("*."))
        and ($h | endswith($s[1:]))
        and ($h[0:(($h | length) - ($s | length) + 1)] | length > 0 and (contains(".") | not)));

def covered_by($sans; $host): any($sans[]; covers(.; $host));

def rfc3339_epoch:
  (capture("^(?<date>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(?<zone>Z|[+-][0-9]{2}:[0-9]{2})$")
   | ((.date + "Z") | fromdateiso8601)
     - (if .zone == "Z" then 0
        else (if .zone[0:1] == "-" then -1 else 1 end)
             * ((.zone[1:3] | tonumber) * 3600 + (.zone[4:6] | tonumber) * 60)
        end)) // null;

def classic_certificate:
  {name, type: (.type // (if .managed then "MANAGED" else "SELF_MANAGED" end)),
   expires: .expireTime,
   sans: (if (.subjectAlternativeNames // []) == [] then (.managed.domains // []) else .subjectAlternativeNames end),
   state: (if .managed then (.managed.status // "UNKNOWN") else null end),
   domain_problems: [(.managed.domainStatus // {}) | to_entries[] | select(.value != "ACTIVE") | "\(.key)=\(.value)"]};

def manager_certificate:
  {name: (.name | short_name), type: (if .managed then "MANAGED" else "SELF_MANAGED" end),
   expires: .expireTime,
   sans: (if (.sanDnsnames // []) == [] then (.managed.domains // []) else .sanDnsnames end),
   state: (if .managed then (.managed.state // "UNKNOWN") else null end),
   domain_problems: [.managed.authorizationAttemptInfo[]? | select(.state != "AUTHORIZED") | "\(.domain)=\(.failureReason // .state)"]};

def find_classic($ref):
  first($ssl_certificates[0][] | select((.selfLink | resource_path) == ($ref | resource_path)) | classic_certificate) // null;

def find_manager($ref):
  first($cm_certificates[0][] | select((.name | cm_key) == ($ref | cm_key)) | manager_certificate) // null;

def unresolved($name): {name: $name, certificate: null};

# The certificates a proxy serves; a certificate map replaces sslCertificates.
def proxy_certificates($proxy):
  if $proxy == null then [unresolved("-")]
  elif $proxy.certificateMap then
    ([$cm_maps[0][] | select(.map == $proxy.certificateMap) | .entries[] | .certificates[]?] | unique) as $refs
    | if $refs == [] then [unresolved($proxy.certificateMap | short_name)]
      else [$refs[] as $ref | {name: ($ref | short_name), certificate: find_manager($ref)}]
      end
  else
    [$proxy.sslCertificates[]? as $ref
     | {name: ($ref | short_name),
        certificate: (if ($ref | contains("certificatemanager.googleapis.com")) then find_manager($ref) else find_classic($ref) end)}]
    | if . == [] then [unresolved("-")] else . end
  end;

def url_map_hosts($proxy):
  [$url_maps[0][] | select((.selfLink | resource_path) == ($proxy.urlMap | resource_path))
   | .hostRules[]?.hosts[]? | sub(":[0-9]+$"; "") | select(. != "*")]
  | unique;

def concrete: map(select(contains("*") | not));

def load_balancers:
  $forwarding_rules[0][]
  | select((.target // "") | contains("/targetHttpsProxies/"))
  | . as $rule
  | (first($https_proxies[0][] | select((.selfLink | resource_path) == ($rule.target | resource_path))) // null) as $proxy
  | proxy_certificates($proxy) as $certificates
  | (if $proxy == null then [] else url_map_hosts($proxy) end) as $hosts
  | {rule: $rule.name,
     ip: (($rule.IPAddress // "-") | sub("/[0-9]+$"; "") | ascii_downcase),
     port: (($rule.portRange // "") | split("-") | .[0] // $default_port),
     certificates: $certificates,
     hosts: $hosts,
     probe_hosts: (($hosts | concrete) as $named
                   | if $named != [] then $named
                     else [$certificates[].certificate.sans[]?] | concrete | unique end)};

def certificate_flags($certificate; $expiry):
  if $certificate == null then ["UNRESOLVED"]
  else
    (if $certificate.state != null and $certificate.state != "ACTIVE" then
       if $certificate.domain_problems == [] then ["NOT_ACTIVE:\($certificate.state)"]
       else [$certificate.domain_problems[] | "NOT_ACTIVE:\(.)"] end
     else [] end) as $inactive
    | $inactive
      + (if $expiry == null then (if $inactive == [] then ["UNKNOWN_EXPIRY"] else [] end)
         elif $expiry <= $now then ["EXPIRED"]
         elif $expiry - $now <= $warn_days * 86400 then ["EXPIRING"]
         else [] end)
  end;

# Hosts no certificate of the proxy covers; unjudged while any certificate is unresolved.
def uncovered_flags($balancer):
  if any($balancer.certificates[]; .certificate == null) then []
  else [$balancer.hosts[] as $host
        | select(any($balancer.certificates[]; covered_by(.certificate.sans; $host)) | not)
        | "UNCOVERED_HOST:\($host)"]
  end;

def probe_flags($probe):
  (if any($probe.resolved[]; ascii_downcase == $probe.ip) then [] else ["DNS_ELSEWHERE:\($probe.host)"] end)
  + if ($probe.ok | not) then ["PROBE_FAILED:\($probe.host)"]
    else
      (($probe.not_after | strptime("%b %d %H:%M:%S %Y GMT") | mktime) as $served
       | if $served <= $now then ["SERVED_EXPIRED:\($probe.host)"] else [] end)
      + (if covered_by($probe.sans; $probe.host) then [] else ["SERVED_MISMATCH:\($probe.host)"] end)
    end;

# Probe results go on the rows whose certificate covers the host, else on the first row.
def owns($balancer; $index; $host):
  [$balancer.certificates | to_entries[] | select(covered_by(.value.certificate.sans // []; $host)) | .key] as $owners
  | if $owners == [] then $index == 0 else any($owners[]; . == $index) end;

def rows($balancer):
  uncovered_flags($balancer) as $uncovered
  | $balancer.certificates
  | to_entries[]
  | .key as $index
  | .value as $entry
  | $entry.certificate as $certificate
  | (($certificate.expires // null) | if . == null then null else rfc3339_epoch end) as $expiry
  | [$probes[]
     | select(.ip == $balancer.ip and .port == $balancer.port)
     | select(.host as $host | any($balancer.probe_hosts[]; . == $host))
     | select(owns($balancer; $index; .host))
     | probe_flags(.)[]] as $served
  | {project: $project, forwarding_rule: $balancer.rule, ip: $balancer.ip, port: $balancer.port,
     certificate: $entry.name, type: ($certificate.type // "-"), expires: ($certificate.expires // "-"),
     days_left: (if $expiry == null then null else (($expiry - $now) / 86400 | floor) end),
     sans: ($certificate.sans // []),
     flags: (certificate_flags($certificate; $expiry) + $uncovered + $served)};

if $mode == "targets" then
  load_balancers | . as $balancer | .probe_hosts[] | "\($balancer.ip)\t\($balancer.port)\t\(.)"
else
  [load_balancers | rows(.)]
end
