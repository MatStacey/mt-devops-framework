# Input (slurped): {ts, role, text} objects from ai_session_text.jq.
# Output: the conversation, with a "## <role> <timestamp>" heading wherever
# the speaker changes.
range(0; length) as $i
| .[$i] as $entry
| (if $i == 0 or .[$i - 1].role != $entry.role then
    (if $i > 0 then "" else empty end), "## \($entry.role) \($entry.ts)"
  else empty end),
  $entry.text
