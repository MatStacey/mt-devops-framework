# MT DevOps Framework

[![Release](https://github.com/MatStacey/mt-devops-framework/actions/workflows/release.yml/badge.svg)](https://github.com/MatStacey/mt-devops-framework/actions/workflows/release.yml)
[![Latest Release](https://img.shields.io/github/v/release/MatStacey/mt-devops-framework)](https://github.com/MatStacey/mt-devops-framework/releases/latest)
[![License: MIT](https://img.shields.io/github/license/MatStacey/mt-devops-framework)](LICENSE)
[![Stability: stable](https://img.shields.io/badge/stability-stable-brightgreen)](docs/PUBLIC_INTERFACE.md)

A high-performance, fully modular Bash environment engineered specifically for Senior GCP, Platform, and DevOps Engineers. Built for Windows Subsystem for Linux (WSL2) and Ubuntu/Debian, with best-effort support for macOS (see [Prerequisites](#-prerequisites)).

This configuration adheres to DRY principles, relies on native Bash and standalone Python script execution for zero-latency loading, and aggregates modern CLI tools for Google Cloud Platform, Kubernetes, Terraform, and Python development.

## 🚀 Recent Updates & Enhancements

- Added `gcl-iam-can -m <member> --permission <perm>... (--bucket <name> | -p <project>) [--json]`, which answers whether a member holds given permissions on a GCS bucket or a project, without the Policy Troubleshooter. It reads the bucket and project IAM policies, plus folder and organization policies when they can be read. It expands each matching role to its permissions, including project and organization custom roles, and matches the bucket's `projectViewer:`/`projectEditor:`/`projectOwner:` bindings against the member's basic roles on the project. Each permission gets one row: `permission<TAB>status<TAB>role<TAB>scope`, where status is `yes`, `no`, `unknown`, or `possible (via group|domain|condition: <title>)`. A group, domain or conditional binding is never a `yes`. A policy or role it can't read gives `unknown`, never `no`. When ancestor policies can't be read, a note says `no` covers only the bucket and project. The bucket's project is looked up for you unless you pass `-p`. Exit is 0 if every permission is `yes`, 1 if any isn't, and 5 if any isn't and a read was denied. Read-only. In `mt-menu` under IAM & Org Policies.
- Added `bb-repo-show [-r <workspace/repo>] [--compare <workspace/repo>] [--json]`, a read-only view of a Bitbucket repository's settings: main branch and its head commit, Pipelines on or off, branch restrictions, environments, repository and deployment variables, and effective default reviewers. Variables show only their key and whether they're plain or secured; values are never read. A repository that never set Pipelines up shows Pipelines as off. `--compare` prints one `area<TAB>key<TAB>left<TAB>right<TAB>same|differs|only-left|only-right` row per setting, leaving out commit hashes and dates, which always differ. An area Bitbucket refuses (403/404) shows as `unreadable`, the other areas still print, and the exit code is 5. In `mt-menu` under Git Workflows → Branches & Repos.
- Added `bb-repo-create <workspace/new-slug> --from <workspace/source> [--description <text>] [--dry-run] [--yes]`, which creates a Bitbucket repository modelled on one in the same workspace: same project, privacy and fork policy, with Pipelines enabled if the source has it on and the source's plain Pipelines variables copied. Secured variables are never read or copied; they are listed by name so you can set them with `bb-var`. It's a write, so it prints the plan first (settings and variable names, never values) and asks before creating anything; `--dry-run` stops at the plan, and without a terminal it needs `--yes`. It refuses an existing target, a repository in another workspace and an invalid slug. If a step fails after the repository exists, it reports exactly what was done and what wasn't, and never deletes the repository. In `mt-menu` under Git Workflows → Branches & Repos, which always shows the dry run first.
- Added `bb-log-search <regex> [-r <workspace/repo>]... [-s <step-glob>] [--selector <pattern>] [-n <runs>] [-C <lines>]`, which searches the step logs of recent pipeline runs in one or more repositories. Each log is redacted (credentials, signed URLs) before it is searched, so no unredacted line is ever printed, and the pattern matches the redacted text. Rows are `repo<TAB>#build<TAB>step<TAB>started<TAB>line`, with optional context lines. A summary on stderr counts logs, runs, hits and steps that had no stored log. A failed request is counted and warned about once per repository. Exit is 0 if anything matched, 1 if nothing did. In `mt-menu` under Git Workflows → Branches & Repos.
- Fixed `bb-pipelines <build> --log`, which never printed a finished step's log: every one ended in HTTP 404. Bitbucket answers with a redirect to a temporary pre-signed storage link, and following it with credentials attached failed. The log is now fetched in two steps: Bitbucket is asked for the link without following it, then the link is downloaded with no credentials, so your Bitbucket login never reaches the storage host. When Bitbucket has no stored log for a step, you get one plain line instead of a raw API error. Bitbucket also reports this for a while about some logs that do exist, so the line suggests trying again. A failed download prints only its HTTP status, never the response, which can echo the link's signature. `mt-http` gains `--no-follow`, which prints a redirect's target URL and exits 6 instead of following it.
- Added `gcl-mig-diagnose <mig> (-r <region> | -z <zone>) [-p <project>] [--since 7d]`, for a managed instance group stuck repairing its instances. In one read-only pass it shows the group's autohealing setup (target size, template and machine type, `initialDelaySec`, update policy), its health check (protocol, port, path, interval, timeout, thresholds), the repair errors inside the window (counts by code and the latest 5), each instance's status, action, health and last errors, kernel out-of-memory kills from Cloud Logging, and the Ops Agent's peak memory per instance. It ends with one plain hint: likely memory exhaustion, check the health check against the app's start time, or no repair errors in the window. Log text is never printed, only counts and timestamps. A missing Ops Agent is reported as such, not as "no OOMs". A project where an API is disabled is skipped with a note. A permission denial on one source still prints the other sections and exits 5. In `mt-menu` under Compute Engine.
- `bb-pipelines` can now stop a run (`--stop`) or resume a paused manual or approval step (`--run-step [<step#|uuid|name>]`), its first actions that change anything in Bitbucket. Both print the plan first (repo, build, branch, commit, and for a step its deployment environment, or that Bitbucket didn't report one) and ask before acting; with no terminal they do nothing unless you pass `--yes`. `--stop` waits up to 60 seconds for the run to show COMPLETED and says so if it doesn't. `--run-step` only resumes a step Bitbucket allows (PENDING, in stage PAUSED or HALTED), picks the paused one by default, and explains when the step was already resumed or has expired. With `--wait` it then follows the run, and `--stop-at-pause` ignores the stale pause of the step just resumed. Both are in `mt-menu` under Git Workflows → Branches & Repos.
- Fixed `gcl-get` (and `gcl-get-project`, which every `gcl-` command uses for its default project) and the shell prompt ignoring gcloud's environment variables. They now resolve a value the way gcloud does: `CLOUDSDK_CORE_PROJECT`, `CLOUDSDK_CORE_ACCOUNT`, `CLOUDSDK_COMPUTE_REGION` or `CLOUDSDK_COMPUTE_ZONE` first (set but empty means no value), then the active configuration (`CLOUDSDK_ACTIVE_CONFIG_NAME`, else the selected one) in `CLOUDSDK_CONFIG` (else `~/.config/gcloud`), reading each key from its own section. Before, with `CLOUDSDK_CORE_PROJECT` set, `gcl-` commands passed the configuration file's project explicitly and acted on a different project than gcloud itself would, and the prompt showed that project, including whether it looks like production.
- `gcl-run-env revisions --delete` now warns when a revision that receives traffic still holds the plain value. Deleting old revisions then removes your rollback targets while the value is still live, so move it to a secret reference first. The warning is printed before the plan, also with `--dry-run` and `--yes`, and the confirmation prompt repeats it; what gets deleted and the exit codes are unchanged. The `mt-menu` entry asks "delete anyway?" in that case.
- Added `docker-mounts`, which finds bind mounts that silently came up wrong. After a Docker Desktop restart, a bind mount from a Windows drive can come up as an empty tmpfs while `docker inspect` still says bind. It asks each container what it really has mounted, with one `docker exec` per container, and flags `TMPFS`, `MISSING` (nothing mounted there) or `UNCHECKED` (the container has no `cat`, so it couldn't be read). Paths behind a symlink, such as `/var/run`, are matched by their real path. A tmpfs is expected, and not flagged, when the source is on tmpfs on the host too, such as `/run/docker.sock`. By default only flagged mounts are listed; `--all` lists every bind mount and `--json` prints an array. For a flagged Compose container it suggests recreating the project with `docker-reboot`. In `mt-menu` under Docker Tools.
- `gcl-run-log-summary` can now look at one revision (`--revision <name>`) or compare two side by side (`--compare <revA>,<revB>`), for example before and after a deploy, over a window set with `--start`/`--end` or `--freshness`. `--requests` counts the request log by method, path, status and user agent; the path has no host or query string, and IDs and numbers in it are masked. `--by-logger` counts application entries by severity and logger name (WARNING and above by default). Without these flags the output is unchanged; a note now says when `--limit` was reached, so the counts are partial. Also fixed: long hex IDs were never masked on macOS. A project where the Logging API isn't enabled is now skipped with a note instead of being reported as a permission denial.
- Added `gcl-secret-consumers <pattern> [-p <project>]...`, to see what uses a secret or environment variable before you rotate it. It lists the Cloud Run services and jobs and the Cloud Functions (1st and 2nd gen) whose variable names, secret names or mount paths contain the text, ignoring case, with how each gets it: `PLAIN`, `secret:<name>:<version>` or `secret-volume:<name>`. A 2nd gen function is listed once, not again as its Cloud Run service, and another project's secret shows as `projects/<p>/secrets/<name>`. `--accessors` adds who holds a role on each secret found; `--json` prints `{"consumers": [...], "accessors": [...]}`. Variable values are never printed or saved. If a project or region can't be read, it says the result is incomplete and exits 1, or 5 when permission was denied, so an empty list there is not an all-clear; a project where Cloud Run or Cloud Functions isn't enabled is simply skipped. `gcl-run-env` now says so too, instead of reporting a disabled API as a permission denial. In `mt-menu` under Secrets & Raw gcloud.
- Added `gcl-run-env`, to finish moving a Cloud Run environment variable from a plain value to a Secret Manager reference. `gcl-run-env match <service> -r <region> --env <NAME> --secret <name>...` (or `--secret-filter <regex>`, at most 20 secrets) says which secret's latest version holds the same value as the live service: `MATCH`, `differs` or `denied`. `gcl-run-env revisions <service> -r <region> --env <NAME>` lists which revisions still hold the plain value and which serve traffic, and `--delete` removes the ones that hold it and don't serve. A revision serves if it has traffic or a tag, or a rollout in progress is moving traffic to it. Deleting prints the plan first, asks you to type the service name (or takes `--yes`), and checks traffic again before each delete; `--dry-run` stops after the plan. Values and their hashes are never printed, saved or passed as arguments, only names and versions. Each secret read shows up in your project's Data Access audit logs. In `mt-menu` under Cloud Run Functions.
- Added `mt-activity --since <date>`: what you did over a period, for stand-ups and timesheets. It lists your commits in every repository under `$VCS_ROOT` (or `--root`), grouped by repository, fetching each one first (`--no-fetch` skips that). Your commits are those under your global `user.email`, plus a repository's own `user.email` where it sets one; `--author` or `--all-authors` change that. `--claude` adds the prompts you typed into Claude Code over the same period, one line each, using the same filter as `ai-session`, so Claude's replies and all command output stay out; they can still contain anything you typed, so treat the output accordingly. Dates take anything `date -d` reads, such as `2026-12-01` or `2 weeks ago`; a bare `--until` date includes that whole day. `--json` prints one object per line. In `mt-menu` under Branches & Repos.
- Fixed `ai-session` printing the output of `!` shell commands typed in a Claude Code session. That output is stored as user messages, and slipped past the filter that hides tool output. A `!` command now shows as you typed it (`! <command>`), without its output. Upgrade if you use `ai-session` (added in v1.5.0).
- Added `ai-session`: reads past Claude Code sessions as a conversation. With no arguments it lists the newest sessions (`-n`, default 20) with their project and first prompt; `-s <regex>` lists only those whose conversation matches. `ai-session <id>` (an ID prefix is enough) prints your messages, Claude's replies and the questions it asked, under one heading per speaker; `--tools` adds a line naming each tool call, and `--json` prints one object per message. Tool input and output, thinking, and harness and subagent records are never printed, since transcripts can hold secrets that appeared in command output. It runs locally and sends nothing anywhere. In `mt-menu` under AI Workflows.
- The macOS CI job is no longer informational: a test that fails on macOS now fails the pull request's macOS check, as a Linux failure fails the Linux checks. macOS stays best effort until that check has stayed green for a full minor release cycle.
- The whole test suite now passes on macOS (Homebrew Bash 4+), and commands no longer need GNU-only tools. Fixed on macOS: byte sizes in `gcl-gcs-summary`, and `gcl-bq-query`'s scan estimate, `--max-bytes` and the `gcp.bq_max_bytes_billed` cap (all used `numfmt`); `gcl-lb-tls-audit --probe`, which now needs only `openssl` (it falls back to Python where `timeout` or `getent` is missing); `tf-yaml` (`mktemp --suffix`); the `mt-ai-models` catalog (`head -n -1`); `mt-export-cleanup` (`realpath -m`), which now also rejects a missing export directory explicitly; and `docker-health`'s healthcheck timing (`timeout`). Output on Linux is unchanged. macOS stays best effort until the CI job has been blocking for a release cycle (#546).
- Added `bb-pipeline-run --pr <id>`: runs a pull request's pipeline again on its current head, for example after a failure caused by a registry rate limit or by a change that has since landed on another repository's main. Before, that meant clicking in Bitbucket or building the API request by hand. It looks up the PR's branches and full commit hashes, and refuses PRs that aren't open or that come from a fork. `--pattern` picks the `pull-requests:` glob from `bitbucket-pipelines.yml` (default `**`); if the trigger fails, it suggests where to find the right one. `--wait` and `--stop-at-pause` work as for branches. It asks for confirmation as before. In `mt-menu` under Git Workflows.
- Added `bb-pr --merge <pr> --wait`: for a pull request whose checks are still running, such as a scan a webhook starts when the PR opens. It waits while build statuses are in progress and merges once they have all passed. It refuses as soon as one fails, and also refuses if new commits are pushed to the PR while it waits. If no status has been posted yet, it allows 60 seconds for the first one to appear. `--timeout` sets the overall limit (default 30 minutes); on timeout it exits 124 without merging. It asks for confirmation once, before waiting; `--yes` is still required without a terminal. `--merge` without `--wait` is unchanged. In `mt-menu` under Git Workflows.
- `mt-refresh-caches` (the `mt-help` index) and the ShellCheck run in `mt-push-update` now skip hidden folders under `~/.bash.d`, as the module loader already does. Scripts that other tools write there, such as an editor extension's hooks in `.bash.d/.github/`, are no longer listed as framework commands, no longer mark the index out of date, and can no longer fail a push.
- `bb-pipelines --wait` and `bb-pipeline-run --wait` now tell you when a run stops at a manual step, such as a stage approval or a manual production deploy. They print a note on stderr naming the step and keep waiting, as before, so a script that waits while someone approves in Bitbucket works unchanged. New `--stop-at-pause` returns as soon as the run pauses instead: it prints `#<build> PAUSED <step>` and exits 10 (`bb-pipelines` also prints the step table).
- `git-raise-pr` now says what it did before pushing. It merges the target branch into yours first, and it used to print "Branch is up to date" even when that merge had just made a new commit, so the pushed commit wasn't the one you had made. It now reports the merge commit when there is one, and after every push prints the branch and the full SHA it pushed, so you can wait on the right pipeline. A merge blocked by uncommitted changes now shows git's own error instead of "Merge conflict detected". It also stops if a merge is already in progress, where it used to abort the merge and throw away a resolution you hadn't committed. A failed fetch prints a warning. A failed push to a branch that already has an open PR now returns 1. New `-n` pushes the branch as it is, without fetching or merging the target.
- `~/.bashrc` now stays up to date without losing your changes. `mt-get-update` and `install.sh` replace it only when it is an unmodified earlier framework copy, keeping a timestamped backup. If you've edited it, they leave it alone, write the new version to `~/.bashrc.mt-new` and tell you how to merge. `mt-push-update` no longer copies `~/.bashrc` into the repo: before, an out-of-date or personalised `~/.bashrc` could undo framework fixes or publish local settings. It now warns when the two differ. `mt-doctor` reports a `~/.bashrc` that differs from the repo's. Put personal additions in `~/.bashrc.local` or a `40-private/` module (see Setup & Installation).
- Fixed the module loader in `.bashrc`: it no longer runs scripts that other tools leave in hidden folders under `~/.bash.d`. For example, an editor extension had left a telemetry hook in `.bash.d/.github/` that ran in every new shell. Modules now load in the same order in every locale, and a module that reads its input can no longer stop the modules after it loading. Before, with `LC_ALL=C` the framework could start with none of its commands defined and no error. `install-wizard.sh` loads modules the same way. **If your `~/.bashrc` is a copy rather than a link to the repo's `.bashrc`, update it to get this fix.**
- Added `tf-state-summary`: summarises Terraform remote state in GCS without `terraform init`. Give it one or more `gs://` state objects, buckets or prefixes. Each state gets one row with its serial, Terraform version, lineage, last update, size and resource count. It flags `EMPTY` states, `DUP_LINEAGE` (two states copied from one another) and `UNSUPPORTED` (a state format older than v4). `--resources` lists each resource address, and `--json` prints an array. Only those fields are read from the state, so resource attributes, outputs and secrets are never printed. Old versions in versioned buckets are skipped. A denied object is reported and the rest still print (exit 5). In `mt-menu` under Terraform.
- **v1.0.0, the first stable release.** From this version, [`docs/PUBLIC_INTERFACE.md`](docs/PUBLIC_INTERFACE.md) is a promise: a public command, documented flag, exit code, `config.yaml` key or output format changes incompatibly only in a new major version. Renamed commands and flags keep working, with a one-time warning, until 2.0.0 (see "Deprecation and removal" in `CONTRIBUTING.md`). `COMMANDS.md` is regenerated and now lists every command added since November, without the deprecated names.
- The README now states which platforms are supported: Ubuntu (tested in CI), Debian and WSL2 are supported; macOS with Homebrew Bash 4+ is best effort; other distributions aren't supported. Under Bash 3 (macOS's built-in `/bin/bash`), `.bashrc` and `install.sh` now print one line and stop instead of half-loading the framework. A new macOS CI job runs the test suite on every pull request without blocking merges; the remaining macOS gaps are tracked in [#525](https://github.com/MatStacey/mt-devops-framework/issues/525). Fixed on macOS: deleting a secret that has no paired variable could empty the whole secrets file, `install.sh` failed on BSD `sed -i`, and HTTP error redaction failed on output that isn't valid UTF-8. Deleting a secret now leaves the file untouched and returns 1 if the file can't be rewritten.
- Fixed the first shell on a new machine: when `~/.cache/mt-devops-framework` didn't exist yet, loading the framework failed to write `.env.cache`, left `CACHE_DIR` empty and printed errors as later modules tried to write their caches under `/`. The cache directory is now created first, and a new test loads the framework into an empty home directory twice and requires a clean start both times.
- [`docs/PUBLIC_INTERFACE.md`](docs/PUBLIC_INTERFACE.md) now defines what the version number promises: which commands, documented flags, exit codes, `config.yaml` keys and output formats are public, and what counts as a breaking change. A new test fails when a public command or config key disappears, or when a new one isn't recorded, so nothing leaves the interface by accident. The pull request template asks whether a change touches it.
- Every Google Cloud command now starts with `gcl-`. Nine commands were renamed: `gcp-login` → `gcl-login`, `gcp-login-adc` → `gcl-login-adc`, `gcp-set-project` → `gcl-set-project`, `gcp-iam-show` → `gcl-iam-show`, `gcp-get-secret` → `gcl-get-secret`, `gcp-crf-logs` → `gcl-crf-logs`, `gcp-crf-ls` → `gcl-crf-ls`, `gcp-gar-docker` → `gcl-gar-docker` and `gcp-ps-pull` → `gcl-ps-pull`. The old names still work and warn once per shell until the next major release. Update any scripts or personal aliases that use them. `gcpp`, tab completion, `mt-menu` and `mt-doctor` use the new names, and `gcl-crf-ls` is now a function, so it also works in scripts.
- Renamed commands and flags now all work the same way: the old name keeps working, prints a one-line warning to stderr once per shell naming the replacement, and will be removed only in the next major release. This covers `mt-hub` (now `mt-radar`), `mt-serve` (`mt-http-server`), the seven `mt-setup-*` menus (`mt-wizard-*`), `shfmtlw` (`sh-fmt-all`), `tf-iam` (`tf-ai-iam`) and `mt-dump --private` (`--internal`). Old names no longer appear in `mt-list`, `mt-search`, tab completion or `COMMANDS.md`, but `mt-help <old name>` still works. `sh-fmt-all` is now a function instead of an alias, so it also works in scripts. The policy is in `CONTRIBUTING.md` under "Deprecation and removal".
- Added `gcl-lb-tls-audit`: lists the certificate behind every HTTPS load balancer across projects (`-p`, repeatable), from classic SSL certificates and Certificate Manager (certificate maps and direct references), and flags certificates that are expired or expire within `--warn-days` (default 30), managed certificates that aren't active (naming the failing domain), URL-map hosts that none of the proxy's certificates cover (a wildcard covers one label only), and certificates it couldn't read. By default it only reads gcloud configuration. `--probe` also opens a TLS handshake to each load balancer IP for each host name (no HTTP request) and resolves the name, adding `SERVED_EXPIRED`, `SERVED_MISMATCH`, `DNS_ELSEWHERE` and `PROBE_FAILED` (expected for internal load balancers you can't reach); it needs `openssl`, `timeout` and `getent`, so it isn't available on macOS. A denied section is reported and the rest still print (exit 5). Tab-separated rows or `--json`; in `mt-menu` under GCP → Compute Engine. `openssl` is now an install dependency.
- Added `mt-secrets --check <NAME>...`: reports each variable as `set`, `empty` or `missing` after sourcing `secrets.sh` in a subshell, without ever printing a value or changing your shell's environment, and suggests similarly named variables (for example `CONFLUENCE_APITOKEN` for `CONFLUENCE_API_TOKEN`). It exits 0 only when every name is set, so `mt-secrets --check X && <command>` works in scripts, and it never prompts, so agents can use it. Also in the `mt-secrets` menu.
- `gcl-sa-audit` gains two checks. `invoker` lists who can call each Cloud Run service and flags public access, service accounts from projects outside the audit, and, with `--expected-invoker`, a deploy account that's missing. `keys` lists each service account's user-managed keys by ID and date (never the key itself) and flags keys that never expire, keys older than `gcp.sa_key_max_age_days` (default 90), keys whose age can't be read, and disabled keys. All three checks run by default; `--check wif,invoker,keys` picks some. Findings of any check now count toward the summary, and a run where something couldn't be read never reports an all-clear.
- New `gcl-sa-audit` checks who can act as each service account through Workload Identity Federation (read-only). It reports wildcard pool members, members trusted on a broad claim such as a whole GitHub org or Bitbucket workspace (`gcp.wif_broad_claims`), placeholder values left in members, providers without an attribute condition, bindings to pools that don't exist or were deleted, and, with `--expected-pool`, bindings to any other pool. Findings on a service account that can read secrets are marked `+SECRETS`. It takes one or more projects (`-p`, repeatable), keeps going past a project it can't read (exit 5), prints tab-separated rows or `--json`, and is in `mt-menu` under GCP → IAM & Org Policies.
- New `conf-put` updates a Confluence page from a file or piped input: it shows the version and size change and asks before writing (`--yes` skips the question and is required without a terminal), refuses an empty body or a page that isn't current, and can refuse to overwrite a page someone else changed (`--expect-version <n>`, exit 6; a conflicting save also exits 6). It checks that the saved page renders without unknown-macro errors (exit 7) and never puts the page body on a command line. `conf-get`'s header now shows the page version, `# <title> (version <n>)`, so there is a value to pass to `--expect-version`. Also in `mt-menu`.
- The release workflow now refuses an unintended major release: a merge whose commit is marked as breaking (a `!` after the type, or a breaking-change footer) fails before any tag is pushed, unless the `ALLOW_MAJOR_RELEASE` repository variable is set. `CONTRIBUTING.md` explains how to cut an intended major release and how to recover if a marked commit reaches `main`.
- Added `bb-pr --checks <n>`: shows a pull request's build statuses and the Code Insights reports on its source commit (where tools such as SonarCloud and Snyk put their findings), with each failed report's annotations listed underneath, most severe first, at most 50 per report. Links lose any embedded `user:password@`. It returns 0 whatever the check states; `--merge` remains the gate. `mt-menu` has a "Show Bitbucket PR Checks" entry. **Behaviour change:** `bb-pr` now accepts only one of `--diff`, `--diffstat`, `--comments` and `--checks`; passing two (for example `--diff --diffstat`) is a usage error, where before the last one silently won.
- `bb-pipelines` shows more of each run. The run list has a 7th `selector` column (`custom:<name>`, `branches:<pattern>`, `tags:<pattern>`, `pull-requests:<pattern>`, `default`, or `-`, plus `(imported: <name>)` for a shared pipeline). `--selector <pattern>` lists only runs of one pipeline, and `--by-selector` prints the latest run of every pipeline, stalest first (scanning the newest 300 runs by default, up to 2000 with `-n`). `bb-pipelines <build#>` starts with a `#build trigger ref commit selector` header line, and the step table has an 8th `error` column with a failed step's error message. `mt-menu` has a "Last Run per Pipeline" entry.
- `git-raise-pr` on Bitbucket now creates pull requests that delete the source branch when merged, matching `bb-pr --merge`, so merged branches no longer pile up. Pass `-k` to keep the branch. An already-open PR is reused unchanged, and `-k` is ignored on GitHub, where branch deletion is a repository setting.
- `git-raise-pr` no longer prints `bash: /dev/tty: No such device or address` when run without a terminal (agents, CI, cron): the "View Pull Request in browser?" prompt is skipped silently, and a branch whose PR is already merged or closed stops with a warning instead of prompting, never deleting a remote branch. The new `__mt_has_tty` helper checks whether a terminal can be opened.
- `bb-pipelines --log` now masks the credentials in signed URLs before printing a step log: `X-Goog-Signature`, `X-Goog-Credential` (which carries the signing service account's email), `X-Amz-Signature`, `X-Amz-Credential`, `X-Amz-Security-Token`, and the V2 `GoogleAccessId` and `Signature`, in any letter case. The date, expiry and algorithm parameters stay visible, which helps when debugging an expired URL.
- Fixed `bb-pr --list` (and so `git-review-prs` on Bitbucket remotes) failing with HTTP 400 "Invalid pagelen": pull request lists are now fetched 50 per page, Bitbucket's limit for that endpoint, while other collections keep 100. Collecting a page larger than 128 KB no longer fails silently with an empty list, and a page that is not valid JSON now returns an error.
- Added `net-lan-devices [--ssdp] [--timeout <s>]`: lists the devices on your local network from the ARP/neighbour table (multicast, broadcast and incomplete entries dropped) and, with `--ssdp`, the devices that answer an SSDP/UPnP search. On WSL both lookups run through the Windows host, because WSL's own network only sees its virtual switch.
- Added `gcl-sku-price <service>`: looks up Cloud Billing catalogue prices (list prices, one row per pricing tier) by service name, with `--region`, `--match <regex>` and `--currency` (default from `gcp.billing_currency`). The service list is cached for 7 days; prices are built as exact decimal strings.
- `gcl-network-deps --traffic-days <n>` adds a request-count column (last 1-42 days) for forwarding rules and Cloud Run services from Cloud Monitoring, so you can see which attached resources still serve traffic; other kinds show `n/a`, and a metric that cannot be read shows `?`.
- Added `gcl-network-deps <network>`: lists everything in a project that still references a VPC network (instances, the load-balancer chain, routers, firewalls, subnets, reserved IPs, peerings, Redis, Cloud SQL, VPC connectors, and the Cloud Run services and jobs, functions and Scheduler jobs that use them), matching by exact network path. A denied section is reported and the rest still print.
- Added `git-publish-check`: before a repo goes public, scans the full history for secrets (gitleaks), personal author/committer emails and AI-attribution trailers, and with `--make-public` switches a clean GitHub repo to public after confirmation. It blocks until commits that exist only on origin's refs (such as `refs/pull/N/head`) are fetched, so they can be scanned. It never rewrites history; findings name `git filter-repo`. The email and attribution rules are `git.public_email_regex` and `git.ai_attribution_regex`.
- Added `mt-branch-audit`: checks branches with retired names (default list in `git.retired_branch_regex`, or `--pattern`) in every matching local repo against the live default branch from `git ls-remote --symref`, reporting the commits each one has that the default cannot reach as SAFE or UNSAFE. It never deletes anything; `mt-wizard-git` and `mt-menu` have entries for it.
- `bb-pr` can now change and merge pull requests: `--set-title <text>` and `--set-description <@file|->` edit an open PR (reviewers are preserved, markdown is sent byte for byte), and `--merge <n> [--strategy ...] [--keep-branch] [--yes]` merges it after confirming, refusing unless the PR is open and every build status is successful. A matching entry is in `mt-menu`.
- `bb-pipelines --wait` waits for an already-running pipeline (by build number or UUID, or `--commit <sha>` for a push-triggered run that may not exist yet), with `--timeout`, then prints the step table; exits 0 on success, 1 on failure, 124 on timeout. `bb-pipeline-run --wait` now shares the same wait helper.
- `bb-pr --list [--state OPEN|MERGED|DECLINED|SUPERSEDED]` lists a Bitbucket repository's pull requests, and `git-review-prs` now uses `bb-pr` (list, `-n`, `-n -s`) on Bitbucket Cloud remotes instead of failing in `gh`.
- Added `py-hermetic-run`: runs an ad-hoc Python script or module with the repo interpreter under a cleared environment, an empty temp HOME and gcloud config, no Google credential variables, and no network unless `--allow-network`. It is not a filesystem sandbox (the docstring lists what stays reachable).
- Added `gcl-crf-describe`: summarises a Cloud Run function (state, runtime, entry point, revision, update time, source, trigger, service account, deployment labels) across projects, with `(absent)` for projects that do not have it.
- `gcl-run-compare --repo <path> [--branch <name>]` finds the commit each environment runs (commit-sha label, hex image tag, or a tag listed for a digest-pinned image) and reports how far it is behind the branch, using local refs only.
- Added `gcl-monitoring-inventory`: alert policies, dashboards, uptime checks, custom metric descriptors and log-based metrics for one or more projects, with independent sections so one denied section does not stop the rest.
- `gcl-dataflow-describe` gains `--timeline` (job messages oldest first, marking relaunches) and `--workers` (worker VMs), both read from Cloud Logging and Compute so they work without `dataflow.jobs.get`; they accept a job ID or name.
- Added `gcl-logging-search`: counts where a text term appears in Cloud Logging across projects, grouped by resource type and service, without printing log payloads; warns when a project hit the entry limit.
- `bb-pipeline-run --wait` now retries a failed status check with backoff, gives up after five in a row with the API error code, and never reports success unless the pipeline completed as SUCCESSFUL.
- Added `bb-pipeline-run`: triggers a Bitbucket pipeline on a branch or commit (default or custom pipeline, optional variables, secured values from the environment) after confirmation, and with `--wait` polls until it finishes and exits non-zero unless it succeeded.
- Added `gcl-as-sa`: runs a command as a service account (`--impersonate` or `--key-file`) in a subshell without touching your active gcloud configuration; a key file is activated in a temporary config that is always removed. It does not enforce read-only.
- Added `gcl-pubsub-map`: maps Pub/Sub topics to their subscriptions across projects (delivery type and target, filter, dead-letter topic, state), with push URLs stripped of query strings.
- Added `bb-deployments`: the latest deployment of each Bitbucket environment, or the history of one (`-e`, `-n`), with commit, branch, build number and who triggered it.
- Added `gcl-run-compare`: compares one Cloud Run service across projects (image, service account, scaling, networking, probes, env var names, secret references) and marks the rows that differ. Environment values are never shown. `kv_matrix.awk` gains `diff_only` and `flag`.
- Added `gcl-firestore`: read-only Firestore access over REST with `get` (field masks), `query` (a `--where` builder or a raw structured query, default limit 100) and `count`, returning plain JSON with `_id`.
- Added `gcl-scheduler`: lists Cloud Scheduler jobs across projects and locations (the configured scan regions by default), describes a job without exposing bodies or header values, and pauses or resumes it after confirmation. Permission errors now also name pause/resume-style permissions.
- Added `gcl-metric-read`: reads Cloud Monitoring time series for any metric over a time window (alignment, reducer, group-by, `--align window` for one total per series) and lists metric types by prefix. Adds shared REST helpers (`__mt_gcl_rest`, `__mt_gcl_rest_collect`) for upcoming GCP commands.
- `gcl-bq-query` now dry-runs every query first and refuses one estimated to scan more than a cap (`gcp.bq_max_bytes_billed`, default 10 GiB; set in `mt-wizard-gcp`). New `--max-bytes` and `--dry-run` options; the real run carries `--maximum_bytes_billed`.
- `mt-grep-repos` can search remote-tracking branches without checking them out: `-b <ref-glob>` or `-B` for all, with `-u` to merge identical hits across branches.
- `bb-pipelines` now shows each step's start and end time and each run's duration in the list view.
- `gcp-iam-show` now accepts repeated `-p` and a `-m/--member` filter: for one member it lists their roles, and across several projects it prints a role x project matrix. Adds a generic `lib/awk/kv_matrix.awk` pivot. Without the new flags, output is unchanged.
- Added `gcl-audit-changes`: lists who changed what in one or more GCP projects during a time window (relative or absolute), from the Admin Activity audit log, merged across projects and sorted by time. Also adds shared helpers in `33-gcp-read-only.sh` for upcoming GCP commands.
- Replaced employer workspace, project and Jira-key examples in docstrings and test fixtures with generic placeholders. No behavior change.
- `mt-suggest` no longer records your working directory in the public backlog issue, only whether you were in a work or personal repository. The team instruction block in `docs/TEAM_INTEGRATION.md` now files only reusable, new gaps (at most 5 per session), and no longer tells agents to run interactive commands that hang.
- Hardened the new Atlassian/GCP/HTTP commands after a code review and live runs: request timeouts and safer credential handling in `mt-http`, a tighter read-only guard for `gcl-bq-query`, fuller secret redaction in `bb-pipelines --log`, and Confluence table/macro conversion fixes. Option parsers across the framework no longer loop forever on a trailing flag with no value.
- Added Bitbucket tooling: `bb-pr` (PR metadata, diff, diffstat, comments), `bb-pipelines` (runs, steps, redacted log tails), and `bb-env`/`bb-var` (deployment environments and pipeline variables). `git-raise-pr` now creates the pull request through the Bitbucket API instead of only opening a browser.
- Added Confluence reading: `conf-get` (page as plain text), `conf-folder` and `conf-search`, via the scoped-token gateway.
- Added read-only GCP wrappers: `gcl-gcs-summary`, `gcl-run-log-summary`, `gcl-bq-query` and `gcl-wif-describe`, plus `gcl-auth-check` (also reported by `mt-doctor`) to detect an expired gcloud login before a long task fails.
- Added `mt-http`, an authenticated HTTP client that keeps credentials off the command line and out of every message.
- Added developer helpers: `ruff-check` (read-only lint), `uv-pytest`, `git-diff-all` (tracked and untracked changes in one diff) and `mt-test-all`.
- `mt-dump` no longer writes private (`40-private/`, `lib/private/`) commands into the generated reference; `--private` is now `--internal`. Documentation moved into a top-level `docs/` folder.
- Added `-j` / `--json` support to `mt-doctor` and `docker-ls` for machine-readable output.

---

## 📋 Prerequisites

Before installing this terminal environment, ensure your local workstation meets the following baseline requirements:

* **Operating System:**
  * **Supported:** Ubuntu (tested in CI), Debian, and WSL2 Ubuntu/Debian.
  * **Best effort:** macOS with Homebrew Bash 4+ (`brew install bash`). CI runs the full test suite on macOS for every pull request, and a macOS test failure now fails that check, as on Linux. macOS becomes supported once that check has stayed green for a full minor release cycle.
  * **Not supported:** other distributions (Arch: [#246](https://github.com/MatStacey/mt-devops-framework/issues/246)).
* **Bash:** 4 or later. Under an older Bash (such as macOS's built-in `/bin/bash` 3.2), `.bashrc` and `install.sh` print one line and stop without loading or installing anything.
* **IDE (Optional):** Both **Visual Studio Code** and **JetBrains IntelliJ** are natively supported for launcher integration (`ide`, `git-clone-ide`, configurable via `mt-set-default-ide`). If using VS Code on Windows, ensure the **WSL Extension** is installed.
* **VSCode Extension Pack & Companion:** If your `DEFAULT_IDE` is VS Code, it is highly recommended to install the standardized extension pack (linting, formatting, and infrastructure integrations like Terraform and Checkov) plus the **MT DevOps Framework Companion** -- a real extension giving command-palette access to the full `mt-` catalog, an activity bar view (Jobs/Repo Radar/Secrets/Status/Doctor/Docker/Kubernetes), a `@mtdevops` AI chat participant, and an Explorer "Copy for LLM" action. Both are released from the same repository: [MatStacey/mt-devops-vscode-extension-pack](https://github.com/MatStacey/mt-devops-vscode-extension-pack).
* **Git:** Required to clone the initial repository and handle ongoing AI-assisted profile synchronization.

---

## 🚀 Key Features

* **Cross-Platform Compatibility:** Native OS detection dynamically maps clipboard (`pbcopy`, `clip.exe`), file explorer (`open`, `explorer.exe`), and package manager (`brew`, `apt`) utilities based on your host architecture.
* **Zero-Lag Dynamic Prompt:** Real-time, color-coded Git status, Kubernetes context, and GCP project/account tracking optimized for minimal latency by prioritizing native file reads over subshells where possible. Includes OSC 8 clickable hyperlinking for Git branches and GCP consoles.
* **Asynchronous Update Checks:** Silently checks for system package updates, as well as upstream terminal profile updates, in the background on a configurable TTL timer without blocking terminal initialization.
* **Decoupled Python Configuration:** A dedicated standalone Python manager (`lib/python/config_manager.py`) reads `config.yaml` (in `${XDG_CONFIG_HOME:-~/.config}/mt-devops-framework/`) to dynamically inject customizable directory paths, model/provider settings, and remote repository URLs directly into the shell environment.
* **Secrets Manager with Lifecycle Tracking:** API keys and tokens are never stored in `config.yaml`. They live in `~/secrets/secrets.sh` — a plain `export VAR="value"` file outside the dotfiles repo entirely, sourced automatically on shell startup. The interactive `mt-secrets` menu manages Gemini, Claude, Bitbucket, and Docker Hub credentials, tracking created/expiry/last-used dates per secret with color-coded expired/expiring/active status.
* **Modular Theme Engine:** Color themes are fully externalized into standalone files under `~/.bash.d/config/themes/`, allowing custom aesthetic definitions and instant switching (`mt-set-theme`).
* **Automated Bootstrapping:** Built-in `bootstrap` function automatically resolves and installs required APT/Homebrew packages, Python linters (`ruff`, `checkov`), formatters (`yapf`, `shfmt`), modern CLI binaries (`yq`, `eza`, `batcat`, `zoxide`), and heavier infrastructure tooling on demand -- Terraform, the Google Cloud CLI, `kubectl`, GitHub CLI, Ookla Speedtest, and Claude Code.
* **Multi-Provider AI Architecture:** Consult universal AI via the `ai` command with support for **Gemini**, **Claude**, and **Local LLMs** (via Ollama or any OpenAI-compatible endpoint). Background workflows like `git-ai-push-all` dynamically respect your active `DEFAULT_AI` setting.
* **Multi-Threaded Validation:** The `tf-val-all` command leverages `xargs -P` with configurable thread limits to concurrently validate and run Checkov security scans across all Terraform modules. `tf-ai-iam` complements it with AI-driven analysis (and optional script generation) of the IAM permissions a Terraform codebase actually requires.
* **Interactive Command Center:** `mt-menu` is an fzf-driven master menu fronting nearly the entire framework -- fifteen categories deep, from secrets and Git to Kubernetes and AI -- for anyone who'd rather browse than memorize commands.
* **Bulk Repository Management:** `mt-clone` bulk-clones an entire Bitbucket workspace/project with type/language/date/age filters, disk-space checks, and an fzf exclusion picker; `mt-bulk-update` then keeps every local repo under `VCS_ROOT` fast-forward-updated in one pull-only, never-force pass.
* **AI-Powered VCS Insight:** `mt-radar` builds an AI- and heuristic-driven dashboard of every repo under `VCS_ROOT` -- auto-detecting CI/CD provider, build tool, test framework, and stack, plus an AI-generated one-line description -- browsable via a live fzf preview pane.
* **Self-Healing Lifecycle Tooling:** `mt-doctor` gives a report-only health check (version drift, sync config, Git state); `mt-migrate-symlink` performs a one-time cutover to a single symlinked copy of the framework so `~/.bash.d` and the repo checkout can never drift apart; `mt-uninstall` offers a full, backup-first removal wizard.
* **Ad Hoc Utilities:** `mt-http-server` serves a directory over HTTP with optional Basic Auth and a WSL LAN bridge (Windows portproxy + firewall rule); `mt-backup`/`mt-restore` handle zip/rar/tar archives; `mt-speedtest` wraps the Ookla CLI; and `mt-jobs` tracks every framework command that's been backgrounded.
* **Atlassian Tooling:** `bb-pr`, `bb-pipelines`, `bb-env`/`bb-var` and a Bitbucket-aware `git-raise-pr` cover pull requests, pipeline runs/logs, deployment environments and variables from the terminal; `conf-get`, `conf-folder` and `conf-search` read Confluence pages and search spaces. Secured values and credentials are never printed. Required secrets are listed under [Secrets](#-secrets).
* **Read-Only GCP Inspection:** `gcl-auth-check` (is my login still valid?), `gcl-gcs-summary`, `gcl-run-log-summary` (log lines counted by template), `gcl-bq-query` (single `SELECT`/`WITH` only) and `gcl-wif-describe`. Permission denials are reported as such, with the missing permission named.
* **Authenticated HTTP:** `mt-http` is a curl-style client with basic/bearer auth, JSON pretty-printing, timeouts, and credential masking on every output path.
* **Developer Workflow Helpers:** `mt-test-all` (bats + pytest, optional lint), `ruff-check`, `uv-pytest`, `git-diff-all`, `git-review-prs`, `mt-grep-repos`, `mt-conftest` and `mt-html-check`.
* **Repo Scaffolding:** `mt-blueprint` bootstraps a new repository from templates, injecting a CI/CD pipeline that matches your configured `CICD_PROVIDER`.

---

## 🛠️ Setup & Installation

This environment is designed to work out-of-the-box on a fresh WSL2 Debian/Ubuntu instance or native Ubuntu/Debian machine; macOS needs Homebrew Bash 4+ first.

### 1. Clone the Repository

Clone the repository into a permanent directory. The installation script will automatically bind this location as your synchronized workspace -- since every merge to `main` is released automatically, cloning the default branch always gets you the latest release, with real Git history attached from the start (required for `mt-push-update`/`mt-get-update` to work correctly later).

```bash
git clone https://github.com/MatStacey/mt-devops-framework.git ~/vcs/personal/mt-devops-framework
cd ~/vcs/personal/mt-devops-framework
```

### 2. Run the Installer

Execute the installation script. This safely backs up your default `.bashrc`, copies over the modular `.bash.d/` structure, and dynamically scaffolds your local configurations.

```bash
./install.sh

```

**Prefer a guided setup?** Run `./install-wizard.sh` instead. It does everything `install.sh` does, then walks you through choosing an install type (Full, or Custom to pick individual optional tools like Terraform, the Google Cloud CLI, kubectl, and Speedtest), configuring each settings category, and setting up AI -- all via simple prompts, no extra dependencies required to run the wizard itself.

**Keeping your own settings:** put personal additions in `~/.bashrc.local`, which is sourced at the end of `.bashrc` and so runs in interactive shells only. Settings that scripts and `bash -c` also need, such as `PATH` or SDK variables, go in a module in `~/.bash.d/40-private/`, which is never synced. Updates replace `~/.bashrc` only while it is an unmodified framework copy, keeping a timestamped backup; an edited one is left alone and the new copy is written to `~/.bashrc.mt-new`.

### 3. Automated Bootstrapping

At the end of the installation, you will be prompted to bootstrap system dependencies:
`🔍 Would you like to run 'bootstrap' to install system dependencies (jq, fzf, PyYAML, terraform, etc.) now? [Y/n]`

Press **Enter** (or `Y`). The system will automatically update your package manager, install core binaries, and configure isolated Python linters via `pipx`.

### 4. Interactive Setup

Initialize the dynamic prompt, custom themes, and run the automated setup wizard to configure your environment:

```bash
reload
mt-setup

```

The interactive wizard will seamlessly guide you through setting your default IDE, AI provider, and Git synchronization repository. To add your AI provider's API key, run `mt-add-gemini-key` or `mt-add-claude-key` — both write directly and safely to `~/secrets/secrets.sh` (created with restrictive permissions, entirely outside the git-tracked repo), so your key is never typed into a git-visible file.

### 5. Keeping Your Profile Updated

If you have linked your environment to a remote Git repository, you can easily pull the latest configuration changes across multiple workstations. Simply run:

```bash
mt-get-update

```

This command securely fetches your upstream commits and safely synchronizes them into your local `~/.bash.d/` workspace.

Run `mt-doctor` any time to check the health of your setup -- see [Troubleshooting & Debugging](#-troubleshooting--debugging) below.

### 6. Contributing / Becoming a Collaborator

If you don't have direct write access to this repository, run:

```bash
mt-become-collaborator
```

This forks the repository to your own GitHub account and points `mt-push-update` at your fork automatically, so your changes land as Pull Requests against the upstream repo instead of failing to push directly. It also offers to run `gh auth login` for you if the GitHub CLI isn't authenticated yet.

To make a change: on a machine cut over with `mt-migrate-symlink` (check with `mt-doctor`), `~/.bash.d` is a symlink into the repo checkout, so edit either path -- there is only one copy. On an older machine where `~/.bash.d` is a separate deployed copy, edit `~/.bash.d/` directly and not the repo clone, because `mt-push-update` syncs one-way from `~/.bash.d/` into the repo. Then run:

```bash
mt-push-update
```

This formats, commits, pushes to your fork, and raises the Pull Request for you.

---

## 🐳 Docker & Dev Container Integration

This framework includes a fully functional `Dockerfile` and `.devcontainer` configuration, allowing you to instantly spin up a pristine, isolated development environment without installing local dependencies.

When launched, the Dev Container automatically builds the base image, installs all framework tooling, and securely sideloads the latest release of both the [MT DevOps VSCode Extension Pack and the MT DevOps Framework Companion](https://github.com/MatStacey/mt-devops-vscode-extension-pack) directly from GitHub.

### 📋 Dev Container Prerequisites

* **Docker Desktop** (or a standard Docker Engine setup).
* **Visual Studio Code**.
* The **Dev Containers** extension (`ms-vscode-remote.remote-containers`) installed in VS Code.

### 🚀 Launch Steps

1. Download or clone this repository to your local machine.
2. Open the `mt-devops-framework` folder in Visual Studio Code.
3. Press `Ctrl+Shift+P` (or `Cmd+Shift+P` on macOS) to open the Command Palette.
4. Type and select **Dev Containers: Reopen in Container**.
5. VS Code will build the image, initialize the framework, fetch the latest extension pack and companion `.vsix` releases, and drop you into a ready-to-use terminal!

---

## 📂 Repository Structure

| Path | Description |
| --- | --- |
| `.bash.d/` | The framework itself; deployed to `~/.bash.d`. Modules are loaded in directory-number order (see below). |
| `docs/` | `TEAM_INTEGRATION.md`, `PUBLIC_INTERFACE.md` (what SemVer covers) and the generated `TECHNICAL_REFERENCE.md`. |
| `tests/` | `bats` suites for bash (`tests/bash/`) and `pytest` for Python (`tests/python/`). |
| `COMMANDS.md` | Generated index of every alias and function (kept at the repo root for the VS Code extension pack). |
| `install.sh`, `install-wizard.sh`, `.bashrc` | Installation entry points. |
| `Dockerfile`, `.devcontainer/` | Dev Container image and configuration. |
| `CONTRIBUTING.md`, `SECURITY.md`, `LICENSE` | Contribution guide, vulnerability reporting policy, MIT license. |

### Modules in `.bash.d/`

| Module | Description |
| --- | --- |
| `00-system/` | OS detection, path definitions, package management, the `mt-setup` wizard, the `mt-secrets` credential manager (expiry/last-used tracking), async update checks, `mt-doctor` health diagnostics, and the `mt-uninstall` removal wizard. |
| `01-ui/` | Color variables and the dynamic terminal prompt. |
| `02-utilities/` | General purpose aliases, Docker handlers (including auto-versioned image build/tag/push to Google Artifact Registry and Docker Hub), path launchers, centralized `mt-log`, `mt-http-server` (with WSL LAN bridging and Basic Auth), `mt-http` (authenticated HTTP client), `mt-backup`/`mt-restore`, `mt-speedtest`, `mt-jobs`, `mt-test-all` and `mt-html-check`. |
| `03-mytools/` | The core documentation engine, your LLM context extractors, the `mt-menu` interactive command center, `mt-blueprint` repo scaffolding, `mt-suggest` backlog capture, and Python helpers (`ruff-check`, `uv-pytest`). |
| `10-infra/` | GCP authentication/project switchers (`gcl-auth-check`), read-only GCP inspection wrappers, concurrent Terraform validation plus AI-driven IAM analysis (`tf-ai-iam`), `mt-conftest`, interactive Kubernetes tooling, Helm release management, local Minikube lifecycle tooling, and a Docker-to-Helm deploy bridge (`docker-deploy`). |
| `20-vcs/` | Git wrappers (including `git-diff-all`, `git-review-prs`, and a `git-raise-pr` that creates GitHub and Bitbucket PRs), AI-assisted commit automation (`git-ai-push-all`), profile syncing (including the one-time `mt-migrate-symlink` cutover), the `mt-radar` insight dashboard, bulk repo cloning/updating/searching, and GCP project discovery and IAM advice. |
| `25-atlassian/` | Bitbucket Cloud (`bb-pr`, `bb-pipelines`, `bb-env`/`bb-var`, and the PR-creation helper behind `git-raise-pr`) and Confluence Cloud (`conf-get`, `conf-folder`, `conf-search`) API helpers, built on `mt-http`. |
| `30-ai/` | API integrations for Google Gemini, Anthropic Claude, local OpenAI-compatible endpoints, and debugging tools (`mt-ai-debug`). |
| `40-private/` | *(User-created, optional)* Local-only scripts, functions, and aliases -- sourced automatically like any other module, but excluded from `mt-push-update` sync, from generated documentation, and never overwritten by `mt-get-update`. |
| `config/` | Framework-shipped, git-tracked assets: AI configuration and prompts (`config/ai/`), export schemas, themes (`config/themes/`) and `dependencies.sh`. User settings live outside the tree, in `${XDG_CONFIG_HOME:-~/.config}/mt-devops-framework/`. |
| `lib/` | Helper files by language -- `awk/`, `jq/`, `python/`, `sed/`, `windows/` -- plus `templates/`, `blueprints/` and `registry/`. `lib/private/` *(user-created, optional)* mirrors `40-private/` for non-bash supporting assets. |

**Looking for a specific command?** [`COMMANDS.md`](COMMANDS.md) is a lean, auto-regenerated index of every alias and function (kept current by `mt-push-update`). [`docs/TECHNICAL_REFERENCE.md`](docs/TECHNICAL_REFERENCE.md) is the full generated reference with descriptions for everything, produced on demand by `mt-dump` (private modules are never included).

**Rolling this out across a team?** [`docs/TEAM_INTEGRATION.md`](docs/TEAM_INTEGRATION.md) has a copy-paste `CLAUDE.md` instruction block for making this framework the default terminal tooling on every implementation project, plus the `mt-suggest` backlog loop for capturing workflow gaps as they're found instead of quietly working around them.

---

## 🔐 Secrets

Credentials are plain `export` lines in `~/secrets/secrets.sh` (never in `config.yaml` or the repo). The `mt-add-*` commands write them for you and `mt-secrets` tracks expiry and last use.

| Variable(s) | Used by | Set with |
| --- | --- | --- |
| `GEMINI_API_KEY`, `CLAUDE_API_KEY` | `ai`, AI-assisted commits and summaries | `mt-add-gemini-key`, `mt-add-claude-key` |
| `BITBUCKET_EMAIL`, `BITBUCKET_API_KEY` | `bb-*`, `git-raise-pr`, `mt-clone` | `mt-add-bitbucket-secret` |
| `CONFLUENCE_EMAIL`, `CONFLUENCE_API_TOKEN`, `CONFLUENCE_SITE` (e.g. `yourorg.atlassian.net`) | `conf-*` | `mt-add-confluence-secret` |

---

## 🐛 Troubleshooting & Debugging

If you encounter missing commands, broken aliases, or stale environment variables, use the following built-in tools to resolve issues quickly:

* **`mt-doctor`:** Start here for anything that feels off. A report-only health check covering installed version vs. the latest release, sync configuration, and the sync repo's Git state (stuck branches, open PRs, an in-progress merge, uncommitted changes). Never changes anything, so it's always safe to run first.
* **`reload`:** Instantly re-sources your `~/.bashrc` without needing to restart your terminal session. Perfect for testing quick alias changes.
* **`mt-refresh-caches`:** Forcefully clears and rebuilds all background caches, including `.env.cache`, `mytools` indexes, and system update markers. Use this if your `mt` menu is missing newly added tools or configuration variables aren't persisting.
* **`bootstrap`:** Re-scans your host machine for missing dependencies (like `jq`, `fzf`, or Python linters) and installs them via `apt` or `brew`.
* **`sys-install`:** Installs all pending system OS updates and clears the pending-update marker from your prompt.
* **`sys-update`:** Manually triggers a standard OS package update check (`apt` or `brew` based on your OS).

---

## ❓ FAQ

**Q: Why didn't my new configuration variable apply immediately?**
**A:** The environment uses a high-performance cache to ensure zero-lag loading. If you manually edited `config.yaml` outside of the `mt-` configuration functions, run `mt-refresh-caches` to regenerate the environment cache.

**Q: How do I backup my custom profile modifications?**
**A:** First, ensure you have linked a remote repository using `mt-add-sync-url` or the `mt-setup` wizard. Then, run `mt-push-update`. This uses AI (if enabled) to group your changes into systematic commits and pushes them to your remote repository. For a quick local archive of any directory (not just this framework), use `mt-backup`/`mt-restore` instead -- unrelated to Git and useful for anything you want a fast zip/tar snapshot of.

**Q: I am getting an "Argument list too long" error when using the AI tools.**
**A:** This issue was resolved by utilizing temporary payload files. If you are experiencing this on an older version, run `mt-get-update` to automatically pull down the latest codebase fixes.

**Q: How do I add scripts that should stay local and never get pushed to the shared repo?**
**A:** Add them under `~/.bash.d/40-private/` (bash scripts, functions, and aliases -- sourced automatically like any other module) or `~/.bash.d/lib/private/` (supporting non-bash assets). Both are excluded from `mt-push-update`'s sync, the pre-push ShellCheck gate, and `mt-get-update`'s deploy sync, so they're never pushed to the repo and never overwritten by an update.