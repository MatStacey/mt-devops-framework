# Cloud Logging entries for gcl-run-log-summary --by-logger: the number of
# entries, then "severity<TAB>logger" each.
length,
(.[]
  | [.severity // "DEFAULT",
     ([.jsonPayload.logger, .jsonPayload.logger_name, .jsonPayload.loggerName
       | strings | select(. != "")][0] // "-")]
  | map(gsub("[\\t\\r\\n]"; " "))
  | join("\t"))
