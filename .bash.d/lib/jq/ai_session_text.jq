# Keeps the conversation from Claude Code transcript records: one record per
# input in, {ts, role, text, command} objects out ("command" marks a slash or
# "!" shell command). Tool and shell output, thinking, meta records, compaction
# summaries, subagent turns, harness notices and unknown record types are
# dropped. The transcript format is internal to Claude Code and undocumented.
# Optional: --argjson tools true (one "→ <name>" line per other tool call),
# --arg role user|assistant, --arg since/--arg until (inclusive UTC RFC3339
# bounds, compared to the second).
def blocks:
  if type == "string" then [{type: "text", text: .}] elif type == "array" then . else [] end;

def questions:
  [.input.questions[]?
    | "? \(.question)",
      (.options[]? | "  - \(.label)" + (if .description then ": \(.description)" else "" end))]
  | join("\n");

def tag($name): (capture("<\($name)>(?<value>[\\s\\S]*?)</\($name)>").value) // "";

# Output of local slash commands and of "!" shell commands
def is_output: test("^<(local-command-|bash-stdout>|bash-stderr>)");

($ARGS.named.tools // false) as $tools
| ($ARGS.named.role // "") as $wanted
| ($ARGS.named.since // "") as $since
| ($ARGS.named.until // "") as $until
| select(type == "object" and (.type == "user" or .type == "assistant"))
| select((.isMeta or .isCompactSummary or .isSidechain) | not)
| select((.origin.kind? // "human") == "human")
| select($wanted == "" or .type == $wanted)
| select($since == "" or (.timestamp // "")[0:19] >= $since[0:19])
| select($until == "" or (.timestamp // "")[0:19] <= $until[0:19])
| .type as $role
| [.message.content | blocks[]
    | if .type == "text" then .text
      elif $role == "assistant" and .type == "tool_use" then
        (if .name == "AskUserQuestion" then questions elif $tools then "→ \(.name)" else empty end)
      else empty end
    | select(. != null and . != "")
    | select($role != "user" or (is_output | not))] as $parts
| select($parts != [])
| ($parts | join("\n")) as $text
| ($role == "user" and ($text | test("^<command-(name|message)>"))) as $slash
| ($role == "user" and ($text | startswith("<bash-input>"))) as $shell
| {
    ts: (.timestamp // "-"),
    role: $role,
    text: (if $slash then "\($text | tag("command-name")) \($text | tag("command-args"))" | sub(" +$"; "")
      elif $shell then "! \($text | tag("bash-input"))"
      else $text end),
    command: ($slash or $shell)
  }
