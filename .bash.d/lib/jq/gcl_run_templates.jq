# Cloud Logging entries for gcl-run-log-summary: the number of entries, then
# each one's message as "textPayload<TAB>jsonPayload.message".
length, (.[] | [.textPayload, .jsonPayload.message] | map(. // "" | tostring) | join("\t"))
