# Cloud Run request log entries for gcl-run-log-summary: the number of entries,
# then "method<TAB>status<TAB>user_agent<TAB>path" each. The path drops the
# scheme, host and query string.
def path:
  (.requestUrl // "-")
  | sub("^[A-Za-z][A-Za-z0-9+.-]*://[^/?#]*"; "")
  | sub("[?#].*"; "")
  | if . == "" then "/" else gsub("\\s"; "%20") end;

length,
(.[] | .httpRequest // {}
  | [.requestMethod // "-", (.status // "-" | tostring), .userAgent // "-", path]
  | map(gsub("[\\t\\r\\n]"; " ") | if . == "" then "-" else . end)
  | join("\t"))
