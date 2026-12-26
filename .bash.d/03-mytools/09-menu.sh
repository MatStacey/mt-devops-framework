# shellcheck shell=bash
# ------------------------------------------
# System: Interactive Master Menu
# ------------------------------------------
# ~/.bash.d/03-mytools/09-menu.sh

#######################################
# System: Generic fzf submenu loop -- shows a list of labeled actions,
# runs the selected one, and redisplays the same list until the user
# backs out (empty selection or the trailing "Back" entry). Dispatch is
# by exact label match rather than a numeric index, since fzf's fuzzy
# search matches selected TEXT, not a position -- a numbered prefix here
# would be a false affordance (typing "1" fuzzy-matches every label
# containing that digit, not just item 1). A pair whose command is the
# empty string ("") renders as a non-actionable section-header row --
# selecting one just redisplays the menu, used to visually group related
# items in a long submenu.
# Arguments:
#   $1   - Submenu title, shown as the fzf prompt
#   $@   - Remaining args: alternating "label" "command" pairs. Each
#          command is a single already-defined FUNCTION name (no inline
#          arguments, and never a bare alias -- bash can't invoke an
#          alias through a variable, only a literal typed command, so
#          anything backed by an alias needs a tiny wrapper function
#          around it first). Anything needing flags or prompted input
#          should also be wrapped in its own tiny __mt_menu_* function,
#          matching the pattern used elsewhere in this file. Pass "" as
#          the command for a section-header label.
#######################################
__mt_menu_submenu() {
  local title="$1"
  shift
  local -a labels=() commands=()
  while [ "$#" -gt 0 ]; do
    labels+=("$1")
    commands+=("$2")
    shift 2 || shift
  done

  while true; do
    local -a options=("${labels[@]}" "⬅  Back")

    local choice
    choice=$(printf '%s\n' "${options[@]}" | fzf --prompt="${title} > " --height=~20 --layout=reverse --border)
    [ -z "$choice" ] && return 0
    [ "$choice" = "⬅  Back" ] && return 0

    local i
    for i in "${!labels[@]}"; do
      if [ "${labels[$i]}" = "$choice" ]; then
        if [ -n "${commands[$i]}" ]; then
          "${commands[$i]}"
          echo -e "\n${C_DIM}Press Enter to continue...${C_RESET}"
          read -r < /dev/tty
        fi
        break
      fi
    done
  done
}

#######################################
# System: Generic fzf category-picker loop -- identical to
# __mt_menu_submenu except it never shows "Press Enter to continue..."
# after dispatching, since every entry here is itself another
# interactive submenu loop (not a one-shot action), and that submenu's
# own "⬅  Back" already returns control here cleanly.
# Arguments:
#   $1   - Category menu title, shown as the fzf prompt
#   $@   - Remaining args: alternating "label" "submenu function" pairs
#######################################
__mt_menu_category() {
  local title="$1"
  shift
  local -a labels=() commands=()
  while [ "$#" -gt 0 ]; do
    labels+=("$1")
    commands+=("$2")
    shift 2 || shift
  done

  while true; do
    local -a options=("${labels[@]}" "⬅  Back")

    local choice
    choice=$(printf '%s\n' "${options[@]}" | fzf --prompt="${title} > " --height=~20 --layout=reverse --border)
    [ -z "$choice" ] && return 0
    [ "$choice" = "⬅  Back" ] && return 0

    local i
    for i in "${!labels[@]}"; do
      if [ "${labels[$i]}" = "$choice" ]; then
        "${commands[$i]}"
        break
      fi
    done
  done
}

#######################################
# System: Prompt for a single value and pass it as one argument to a
# target command -- the shared building block for any menu item wrapping
# a command whose one required argument is a whole string (a message, a
# URL, a path) rather than multiple separate tokens. Target must be a
# real function, never a bare alias (see __mt_menu_submenu's docstring).
# Arguments:
#   $1 - Prompt label
#   $2 - Target function name
#######################################
__mt_menu_prompt_arg() {
  local prompt_label="$1" target_func="$2"
  local value
  read -r -p "${prompt_label}: " value < /dev/tty
  if [ -z "$value" ]; then
    echo -e "${CB_YELLOW}⚠️  Cancelled.${C_RESET}"
    return 0
  fi
  "$target_func" "$value"
}

#######################################
# System: fzf-pick one value from a fixed set and pass it as one argument
# to a target command -- the shared building block for menu items that
# set a small-enum config value (default AI, default IDE, CI/CD provider)
# Arguments:
#   $1   - fzf prompt label
#   $2   - Target command/function name
#   $@   - The fixed set of valid choices
#######################################
__mt_menu_pick_enum() {
  local prompt_label="$1" target_func="$2"
  shift 2 || shift
  local choice
  choice=$(printf '%s\n' "$@" | fzf --prompt="${prompt_label} > " --height=~10 --layout=reverse --border)
  if [ -z "$choice" ]; then
    echo -e "${CB_YELLOW}⚠️  Cancelled.${C_RESET}"
    return 0
  fi
  "$target_func" "$choice"
}

#######################################
# System: Prompt for a target path and copy it to the clipboard, since
# mt-copy itself takes a positional argument rather than prompting
#######################################
__mt_menu_copy_prompt() {
  local target
  read -r -p "Target path to copy [.]: " target < /dev/tty
  mt-copy "${target:-.}"
}

#######################################
# System: fzf-pick an installed theme and apply it via mt-set-theme
#######################################
__mt_menu_pick_theme() {
  local theme
  theme=$(find "$HOME/.bash.d/config/themes" -maxdepth 1 -name "*.sh" -exec basename {} .sh \; | fzf --prompt="🎨 Select Theme > " --height=~10 --layout=reverse --border)
  if [ -z "$theme" ]; then
    echo -e "${CB_YELLOW}⚠️  Theme selection cancelled.${C_RESET}"
    return 0
  fi
  mt-set-theme "$theme"
}

#######################################
# System: fzf-pick a prompt segment (git/gcp/ai/k8s) and toggle its
# visibility via mt-toggle-display
#######################################
__mt_menu_toggle_display_element() {
  local element
  element=$(printf '%s\n' git gcp ai k8s | fzf --prompt="🎨 Toggle Prompt Element > " --height=~10 --layout=reverse --border)
  if [ -z "$element" ]; then
    echo -e "${CB_YELLOW}⚠️  Selection cancelled.${C_RESET}"
    return 0
  fi
  mt-toggle-display --element "$element"
}

#######################################
# System: fzf-pick which GCP identity field(s) the prompt's GCP segment
# shows, and apply it via mt-toggle-display --gcp-mode
#######################################
__mt_menu_pick_gcp_display_mode() {
  local mode
  mode=$(printf '%s\n' project account both | fzf --prompt="☁️  GCP Display Mode > " --height=~10 --layout=reverse --border)
  if [ -z "$mode" ]; then
    echo -e "${CB_YELLOW}⚠️  Selection cancelled.${C_RESET}"
    return 0
  fi
  mt-toggle-display --gcp-mode "$mode"
}

#######################################
# System: Toggle the AI segment's model/version parenthetical via
# mt-toggle-display --ai-model -- wrapped since __mt_menu_submenu
# commands can't take inline arguments
#######################################
__mt_menu_toggle_ai_model() {
  mt-toggle-display --ai-model
}

#######################################
# System: Toggle compact icon labels for prompt segments via
# mt-toggle-display --compact -- wrapped since __mt_menu_submenu
# commands can't take inline arguments
#######################################
__mt_menu_toggle_compact_labels() {
  mt-toggle-display --compact
}

#######################################
# System: Prompt for a max Git branch name length and apply it via
# mt-toggle-display --git-branch-len
#######################################
__mt_menu_set_git_branch_len() {
  local len
  read -r -p "Max Git branch name length before truncation, 0 = unlimited [30]: " len < /dev/tty
  mt-toggle-display --git-branch-len "${len:-30}"
}

#######################################
# System: Toggle the production-GCP-project terminal background warning
# via mt-toggle-display --prod-bg-warning -- wrapped since
# __mt_menu_submenu commands can't take inline arguments
#######################################
__mt_menu_toggle_prod_bg_warning() {
  mt-toggle-display --prod-bg-warning
}

#######################################
# System: Prompt for mt-radar --index's bulk-indexing quota warning
# threshold via mt-set-radar-index-warning-threshold -- wrapped since
# __mt_menu_submenu commands can't take inline arguments
#######################################
__mt_menu_set_radar_index_warning_threshold() {
  local threshold
  read -r -p "Warn when indexing more than how many repos [${RADAR_INDEX_WARN_THRESHOLD:-10}]: " threshold < /dev/tty
  mt-set-radar-index-warning-threshold "${threshold:-${RADAR_INDEX_WARN_THRESHOLD:-10}}"
}

#######################################
# System: Prompt for freeform gcloud command args and run them via
# gcl-as-json, since gcloud subcommands are multiple separate tokens
# (e.g. "compute instances list") rather than one single argument
#######################################
__mt_menu_gcl_as_json() {
  local args_str
  read -r -p "gcloud command args (e.g. compute instances list): " args_str < /dev/tty
  if [ -z "$args_str" ]; then
    echo -e "${CB_YELLOW}⚠️  Cancelled.${C_RESET}"
    return 0
  fi
  local -a args
  read -ra args <<< "$args_str"
  gcl-as-json "${args[@]}"
}

#######################################
# System: Prompt for an instance name (plus any optional flags, e.g.
# --zone=...) and run gce-ssh -- wrapped both because it's an alias
# (can't be invoked through a variable) and because it needs a prompted,
# possibly multi-token argument
#######################################
__mt_menu_gce_ssh() {
  local args_str
  read -r -p "Instance name (+ optional flags, e.g. myvm --zone=us-central1-a): " args_str < /dev/tty
  if [ -z "$args_str" ]; then
    echo -e "${CB_YELLOW}⚠️  Cancelled.${C_RESET}"
    return 0
  fi
  local -a args
  read -ra args <<< "$args_str"
  gce-ssh "${args[@]}"
}

# Thin no-arg wrappers around plain listing ALIASES -- required because
# bash cannot invoke an alias indirectly through a variable (only a
# literal typed command expands one), so __mt_menu_submenu's
# "${commands[$i]}" dispatch needs a real function to call instead.
__mt_menu_export_interactive() { mt-export -i; }
__mt_menu_export_cleanup_interactive() { mt-export-cleanup -i; }
__mt_menu_search_interactive() { mt-search -i; }
__mt_menu_list_func() { mt-list --func; }
__mt_menu_list_alias() { mt-list --alias; }
__mt_menu_docker_start() { docker-daemon start; }
__mt_menu_docker_stop() { docker-daemon stop; }
__mt_menu_gce_ls() { gce-ls; }
__mt_menu_gcl_network_deps() { __mt_menu_prompt_arg "VPC network name" gcl-network-deps; }
__mt_menu_gcl_mig_diagnose() {
  local group scope_flag scope
  read -r -p "Managed instance group name: " group < /dev/tty
  read -r -p "Scope: [r]egion or [z]one: " scope_flag < /dev/tty
  read -r -p "Region or zone name: " scope < /dev/tty
  case "$scope_flag" in
    [Zz]*) gcl-mig-diagnose "$group" -z "$scope" ;;
    *) gcl-mig-diagnose "$group" -r "$scope" ;;
  esac
}
__mt_menu_gcs_ls() { gcs-ls; }
__mt_menu_bq_ls() { bq-ls; }
__mt_menu_gcl_gar_ls() { gcl-gar-ls; }
__mt_menu_gcl_iam_ls() { gcl-iam-ls; }
__mt_menu_gcl_ps_subs() { gcl-ps-subs; }
__mt_menu_gcl_ps_topics() { gcl-ps-topics; }
__mt_menu_gcl_ps_map() { gcl-pubsub-map; }
__mt_menu_gcp_crf_ls() { gcl-crf-ls; }
__mt_menu_tf_scan() { tf-scan; }
__mt_menu_cd_bashd() { cd-bashd; }
__mt_menu_cd_git_home() { cd-git-home; }
__mt_menu_cd_git_personal() { cd-git-personal; }
__mt_menu_sys_update_install() { sys-update-install; }
__mt_menu_hard_reload() { mt-hard-reload; }
__mt_menu_mtupd() { mtupd; }
__mt_menu_mtupd_fast() { mtupd-fast; }
__mt_menu_mtindp() { mtindp; }
__mt_menu_venv_make() { venv-make; }
__mt_menu_venv_up() { venv-up; }
__mt_menu_pip_load() { pip-load; }
__mt_menu_pip_save() { pip-save; }
__mt_menu_mci() { mci; }
__mt_menu_boot_run() { boot-run; }
__mt_menu_ruff_fmt() { ruff-fmt; }
__mt_menu_sh_fmt_all() { sh-fmt-all; }

__mt_menu_ai_query() { __mt_menu_prompt_arg "Prompt for AI" ai; }
__mt_menu_ai_explain() { __mt_menu_prompt_arg "Command to explain" ai-explain; }

__mt_menu_pick_default_ai() { __mt_menu_pick_enum "🤖 Default AI Provider" mt-set-default-ai gemini claude claude-code local; }
__mt_menu_pick_default_ide() { __mt_menu_pick_enum "💻 Default IDE" mt-set-default-ide vscode intellij; }
__mt_menu_pick_cicd() { __mt_menu_pick_enum "⚙️  CI/CD Provider" mt-set-cicd github bitbucket gitlab azure jenkins; }
__mt_menu_add_sync_url() { __mt_menu_prompt_arg "Git sync repository URL" mt-add-sync-url; }

__mt_menu_gcp_crf_logs() { __mt_menu_prompt_arg "Cloud Run Function name" gcl-crf-logs; }
__mt_menu_gcp_gar_docker() { __mt_menu_prompt_arg "Artifact Registry region" gcl-gar-docker; }
__mt_menu_gcp_get_secret() { __mt_menu_prompt_arg "Secret Manager secret name" gcl-get-secret; }
__mt_menu_gcp_ps_pull() { __mt_menu_prompt_arg "Pub/Sub subscription name" gcl-ps-pull; }

__mt_menu_tf_replace() { __mt_menu_prompt_arg "Terraform resource address" tf-replace; }
__mt_menu_tf_yaml() { __mt_menu_prompt_arg "YAML var file path" tf-yaml; }
__mt_menu_tf_state_summary() { __mt_menu_prompt_arg "gs:// bucket, prefix or .tfstate path" tf-state-summary; }
__mt_menu_conftest() { __mt_menu_prompt_arg "File(s) to test against policy/" mt-conftest; }
__mt_menu_conftest_verify() { mt-conftest --verify; }
__mt_menu_gcs_summary() { __mt_menu_prompt_arg "GCS location (gs://bucket[/prefix])" gcl-gcs-summary; }
__mt_menu_gcl_gae_runtime_audit() {
  local input project
  local -a args=()
  read -r -p "Projects, space-separated (blank for the active one, 'all' for every project): " input < /dev/tty
  if [ "$input" = "all" ]; then
    args+=(--all-projects)
  else
    for project in $input; do
      args+=(-p "$project")
    done
  fi
  gcl-gae-runtime-audit "${args[@]}"
}
__mt_menu_gcl_credential_audit() {
  local input project days
  local -a args=()
  read -r -p "Projects, space-separated (blank for the active one, 'all' for every project): " input < /dev/tty
  if [ "$input" = "all" ]; then
    args+=(--all-projects)
  else
    for project in $input; do
      args+=(-p "$project")
    done
  fi
  read -r -p "Look-back in days (blank for the default): " days < /dev/tty
  [ -z "$days" ] || args+=(--days "$days")
  gcl-credential-audit "${args[@]}"
}
__mt_menu_gcl_image_lineage() {
  local input project before
  local -a args=()
  read -r -p "Projects, space-separated (blank for the active one, 'all' for every project): " input < /dev/tty
  if [ "$input" = "all" ]; then
    args+=(--all-projects)
  else
    for project in $input; do
      args+=(-p "$project")
    done
  fi
  read -r -p "Flag images created before (YYYY-MM-DD, blank for none): " before < /dev/tty
  [ -z "$before" ] || args+=(--before "$before")
  gcl-image-lineage "${args[@]}"
}
__mt_menu_gcl_peering_preflight() {
  local left right
  read -r -p "First network (<project>/<network>): " left < /dev/tty
  read -r -p "Second network (<project>/<network>): " right < /dev/tty
  gcl-peering-preflight "$left" "$right"
}
__mt_menu_gcl_dataflow_inventory() {
  local input project
  local -a args=()
  read -r -p "Projects, space-separated (blank for the active one, 'all' for every project): " input < /dev/tty
  if [ "$input" = "all" ]; then
    args+=(--all-projects)
  else
    for project in $input; do
      args+=(-p "$project")
    done
  fi
  gcl-dataflow-inventory "${args[@]}"
}
__mt_menu_gcl_gar_usage() {
  local input project reply
  local -a args=()
  read -r -p "Projects, space-separated (blank for the active one, 'all' for every project): " input < /dev/tty
  if [ "$input" = "all" ]; then
    args+=(--all-projects)
  else
    for project in $input; do
      args+=(-p "$project")
    done
  fi
  read -r -p "Show only unreferenced images? [y/N]: " reply < /dev/tty
  [[ "$reply" =~ ^[Yy] ]] && args+=(--unused-only)
  gcl-gar-usage "${args[@]}"
}
__mt_menu_run_secret_consumers() {
  local pattern input reply
  local -a args=()
  read -r -p "Name to search for (env var, secret or mount path): " pattern < /dev/tty
  read -r -p "Projects, space-separated (blank for the active one): " input < /dev/tty
  local project
  for project in $input; do
    args+=(-p "$project")
  done
  read -r -p "Also list who can read each secret? [y/N]: " reply < /dev/tty
  [[ "$reply" =~ ^[Yy] ]] && args+=(--accessors)
  gcl-secret-consumers "$pattern" "${args[@]}"
}
__mt_menu_run_env_match() {
  local service region name pattern
  read -r -p "Cloud Run service name: " service < /dev/tty
  read -r -p "Region: " region < /dev/tty
  read -r -p "Environment variable: " name < /dev/tty
  read -r -p "Secret name pattern (regex): " pattern < /dev/tty
  gcl-run-env match "$service" -r "$region" --env "$name" --secret-filter "$pattern"
}
__mt_menu_run_env_revisions() {
  local service region name reply
  read -r -p "Cloud Run service name: " service < /dev/tty
  read -r -p "Region: " region < /dev/tty
  read -r -p "Environment variable: " name < /dev/tty
  local errors prompt="Delete the revisions listed for deletion? [y/N]: " rc=0
  errors=$(mktemp) || return 1
  gcl-run-env revisions "$service" -r "$region" --env "$name" --delete --dry-run 2> "$errors" || rc=$?
  cat "$errors" >&2
  grep -qF "$GCL_RUN_ENV_LIVE_WARNING" "$errors" && prompt="The value is still live; delete anyway? [y/N]: "
  rm -f "$errors"
  [ "$rc" -eq 0 ] || return "$rc"
  read -r -p "$prompt" reply < /dev/tty
  [[ "$reply" =~ ^[Yy] ]] || return 0
  gcl-run-env revisions "$service" -r "$region" --env "$name" --delete
}
__mt_menu_run_log_summary() { __mt_menu_prompt_arg "Cloud Run service name" gcl-run-log-summary; }
__mt_menu_run_log_compare() {
  local service rev_a rev_b start
  local -a args=()
  read -r -p "Cloud Run service name: " service < /dev/tty
  read -r -p "Earlier revision: " rev_a < /dev/tty
  read -r -p "Later revision: " rev_b < /dev/tty
  read -r -p "Window start, RFC3339 (blank for the last day): " start < /dev/tty
  [ -n "$start" ] && args=(--start "$start")
  gcl-run-log-summary "$service" --compare "${rev_a},${rev_b}" --requests "${args[@]}"
}
__mt_menu_bq_query() { __mt_menu_prompt_arg "Read-only SQL (SELECT/WITH)" gcl-bq-query; }
__mt_menu_gcl_sku_price() { __mt_menu_prompt_arg "Billing service name (or part of it)" gcl-sku-price; }
__mt_menu_metric_read() { __mt_menu_prompt_arg "Metric type (e.g. logging.googleapis.com/byte_count)" gcl-metric-read; }
__mt_menu_scheduler_list() { gcl-scheduler list; }
__mt_menu_scheduler_describe_job() { gcl-scheduler describe "$1"; }
__mt_menu_scheduler_describe() { __mt_menu_prompt_arg "Scheduler job ID" __mt_menu_scheduler_describe_job; }
__mt_menu_firestore_get() { __mt_menu_prompt_arg "Firestore document path (e.g. users/abc)" __mt_menu_firestore_get_doc; }
__mt_menu_firestore_get_doc() { gcl-firestore get "$1"; }
__mt_menu_logging_search() { __mt_menu_prompt_arg "Text to search for in Cloud Logging" gcl-logging-search; }
__mt_menu_monitoring_inventory() { gcl-monitoring-inventory; }
__mt_menu_wif_describe() { __mt_menu_prompt_arg "Workload Identity Pool ID" gcl-wif-describe; }
__mt_menu_bb_pipelines() { bb-pipelines; }
__mt_menu_bb_pipelines_by_selector() { bb-pipelines --by-selector; }
__mt_menu_bb_pipeline_stop() { __mt_menu_prompt_arg "Pipeline build number" __mt_menu_bb_pipeline_stop_run; }
__mt_menu_bb_pipeline_stop_run() { bb-pipelines "$1" --stop; }
__mt_menu_bb_pipeline_resume() { __mt_menu_prompt_arg "Pipeline build number" __mt_menu_bb_pipeline_resume_run; }
__mt_menu_bb_pipeline_resume_run() { bb-pipelines "$1" --run-step; }
__mt_menu_bb_log_search() {
  local pattern step_glob
  read -r -p "Regex to search for: " pattern < /dev/tty
  read -r -p "Step name glob (blank for every step): " step_glob < /dev/tty
  if [ -n "$step_glob" ]; then
    bb-log-search "$pattern" -s "$step_glob"
  else
    bb-log-search "$pattern"
  fi
}
__mt_menu_bb_repo_show() {
  local repo other
  read -r -p "Repository (workspace/slug, blank for the current one): " repo < /dev/tty
  read -r -p "Compare with (workspace/slug, blank for none): " other < /dev/tty
  local -a args=()
  [ -n "$repo" ] && args+=(-r "$repo")
  [ -n "$other" ] && args+=(--compare "$other")
  bb-repo-show "${args[@]}"
}
__mt_menu_bb_repo_create() {
  local new_repo source_repo
  read -r -p "New repository (workspace/slug): " new_repo < /dev/tty
  read -r -p "Source repository (workspace/slug): " source_repo < /dev/tty
  bb-repo-create "$new_repo" --from "$source_repo" --dry-run || return $?
  bb-repo-create "$new_repo" --from "$source_repo"
}
__mt_menu_gcl_iam_can() {
  local member permission target
  read -r -p "Member (email or type:value): " member < /dev/tty
  read -r -p "Permission (e.g. storage.buckets.get): " permission < /dev/tty
  read -r -p "Bucket name (blank to check the active project): " target < /dev/tty
  if [ -n "$target" ]; then
    gcl-iam-can -m "$member" --permission "$permission" --bucket "$target"
  else
    gcl-iam-can -m "$member" --permission "$permission" -p "$(gcl-get-project)"
  fi
}
__mt_menu_bb_env() { bb-env list; }
__mt_menu_bb_deployments() { bb-deployments; }
__mt_menu_bb_var() { bb-var list; }
__mt_menu_bb_var_usage() { bb-var-usage; }
__mt_menu_bb_pr() { __mt_menu_prompt_arg "Bitbucket PR number" bb-pr; }
__mt_menu_bb_pr_checks_number() { bb-pr --checks "$1"; }
__mt_menu_bb_pr_checks() { __mt_menu_prompt_arg "Bitbucket PR number" __mt_menu_bb_pr_checks_number; }
__mt_menu_bb_pipeline_run_pr_number() { bb-pipeline-run --pr "$1" --wait; }
__mt_menu_bb_pipeline_run_pr() { __mt_menu_prompt_arg "Bitbucket PR number" __mt_menu_bb_pipeline_run_pr_number; }
__mt_menu_activity_since() { mt-activity --since "$1" --claude; }
__mt_menu_activity() { __mt_menu_prompt_arg "Since (e.g. 2026-12-01 or 2 weeks ago)" __mt_menu_activity_since; }
__mt_menu_ai_session() { ai-session --list && __mt_menu_prompt_arg "Session ID or prefix" ai-session; }
__mt_menu_bb_pr_merge_number() { bb-pr --merge "$1"; }
__mt_menu_bb_pr_merge() { __mt_menu_prompt_arg "Bitbucket PR number to merge" __mt_menu_bb_pr_merge_number; }
__mt_menu_bb_pr_merge_wait_number() { bb-pr --merge "$1" --wait; }
__mt_menu_bb_pr_merge_wait() { __mt_menu_prompt_arg "Bitbucket PR number to merge" __mt_menu_bb_pr_merge_wait_number; }
__mt_menu_conf_get() { __mt_menu_prompt_arg "Confluence page ID or URL" conf-get; }
__mt_menu_conf_search() { __mt_menu_prompt_arg "Confluence search text" conf-search; }
__mt_menu_html_check() { __mt_menu_prompt_arg "HTML file path" mt-html-check; }
__mt_menu_http() { __mt_menu_prompt_arg "URL to request" mt-http; }
__mt_menu_grep_repos() { __mt_menu_prompt_arg "Pattern to search for across all repos" mt-grep-repos; }

__mt_menu_docker_reboot() { __mt_menu_prompt_arg "Container or Compose project name" docker-reboot; }
__mt_menu_docker_update() { __mt_menu_prompt_arg "Container or Compose project name" docker-update; }

__mt_menu_git_new_feature() { __mt_menu_prompt_arg "Ticket/branch suffix" git-new-feature; }
__mt_menu_git_push_all() { __mt_menu_prompt_arg "Commit message" git-push-all; }
__mt_menu_git_clone() { __mt_menu_prompt_arg "Repository URL" mt-git-clone; }
__mt_menu_clone_wizard() { mt-clone -i; }
__mt_menu_bulk_update() { mt-bulk-update; }
__mt_menu_bulk_update_bg() { mt-bulk-update -b; }

__mt_menu_base64_encode() { __mt_menu_prompt_arg "Text to encode" base64-enc; }
__mt_menu_base64_decode() { __mt_menu_prompt_arg "Base64 text to decode" base64-dec; }

#######################################
# System: Prompt for a repo name then a repo URL and pass both to
# helm-repo add -- wrapped since __mt_menu_submenu commands can't take
# inline arguments and this one needs two separate prompted values
#######################################
__mt_menu_helm_repo_add() {
  local name url
  read -r -p "Repo name: " name < /dev/tty
  if [ -z "$name" ]; then
    echo -e "${CB_YELLOW}⚠️  Cancelled.${C_RESET}"
    return 0
  fi
  read -r -p "Repo URL: " url < /dev/tty
  if [ -z "$url" ]; then
    echo -e "${CB_YELLOW}⚠️  Cancelled.${C_RESET}"
    return 0
  fi
  helm-repo add "$name" "$url"
}

#######################################
# System: Prompt for a Confluence page then a body file and pass both to
# conf-put, which still asks before writing -- wrapped since
# __mt_menu_submenu commands can't take inline arguments
#######################################
__mt_menu_conf_put() {
  local page_ref body_path
  read -r -p "Confluence page ID or URL: " page_ref < /dev/tty
  if [ -z "$page_ref" ]; then
    echo -e "${CB_YELLOW}⚠️  Cancelled.${C_RESET}"
    return 0
  fi
  read -r -p "File with the new body (storage format): " body_path < /dev/tty
  if [ -z "$body_path" ]; then
    echo -e "${CB_YELLOW}⚠️  Cancelled.${C_RESET}"
    return 0
  fi
  conf-put "$page_ref" "@${body_path}"
}

#######################################
# System: Interactive picker for local-only commands defined under
# 40-private/ or lib/private/ -- these are per-machine additions never
# shipped with or synced to the framework repo (see .syncignore), so
# they're never hardcoded into this file. Instead this reads them
# straight out of the same doc cache mt-help/mt-search already use,
# filtered to just those two source paths, and shows a friendly
# empty-state if nothing is configured on this machine.
# Usage: mt-menu (via the "🔒 Private Commands" category)
# Globals:
#   CACHE_DIR
#######################################
__mt_menu_private() {
  local tsv_file="$CACHE_DIR/.mt_data.tsv"
  [ -f "$tsv_file" ] || mt-refresh-caches > /dev/null 2>&1
  [ -f "$tsv_file" ] || return 0

  local -a rows
  mapfile -t rows < <(awk -F'\t' '$5 ~ /\/(40-private|lib\/private)\// {print $3"\t"$4}' "$tsv_file" | sort -u)

  if [ "${#rows[@]}" -eq 0 ]; then
    echo -e "${CB_YELLOW}⚠️  No private commands found -- nothing under 40-private/ or lib/private/ on this machine.${C_RESET}"
    return 0
  fi

  while true; do
    local -a options=()
    local row
    for row in "${rows[@]}"; do
      options+=("$(cut -f1 <<< "$row")  --  $(cut -f2 <<< "$row")")
    done
    options+=("⬅  Back")

    local choice
    choice=$(printf '%s\n' "${options[@]}" | fzf --prompt="🔒 Private Commands > " --height=~20 --layout=reverse --border)
    [ -z "$choice" ] && return 0
    [ "$choice" = "⬅  Back" ] && return 0

    local target="${choice%%  --  *}"
    "$target"
    echo -e "\n${C_DIM}Press Enter to continue...${C_RESET}"
    read -r < /dev/tty
  done
}

#######################################
# System: "Setup & Config" -> "Guided Wizards" submenu -- full
# multi-question configuration flows, starting with the first-time
# onboarding wizard (mt-setup) that walks through them in sequence
#######################################
__mt_menu_setup_wizards() {
  __mt_menu_submenu "🧙 Guided Wizards" \
    "First-Time Setup Wizard (mt-setup)" mt-setup \
    "System Configuration (mt-wizard-system)" mt-wizard-system \
    "AI Provider Configuration (mt-wizard-ai)" mt-wizard-ai \
    "Git Configuration (mt-wizard-git)" mt-wizard-git \
    "CI/CD Configuration (mt-wizard-cicd)" mt-wizard-cicd \
    "Docker Configuration (mt-wizard-docker)" mt-wizard-docker \
    "GCP Configuration (mt-wizard-gcp)" mt-wizard-gcp \
    "Minikube Configuration (mt-wizard-minikube)" mt-wizard-minikube \
    "Exports Configuration (mt-wizard-exports)" mt-wizard-exports \
    "Paths Configuration (mt-wizard-paths)" mt-wizard-paths
}

#######################################
# System: "Setup & Config" -> "Quick Setters & Toggles" submenu --
# single-value changes for when you don't want to walk through an
# unrelated wizard question
#######################################
__mt_menu_setup_quick() {
  __mt_menu_submenu "⚡ Quick Setters & Toggles" \
    "Set Default AI Provider (mt-set-default-ai)" __mt_menu_pick_default_ai \
    "Set Claude Model (mt-set-claude-model)" mt-set-claude-model \
    "Set Gemini Model (mt-set-gemini-model)" mt-set-gemini-model \
    "Set Default IDE (mt-set-default-ide)" __mt_menu_pick_default_ide \
    "Set CI/CD Provider (mt-set-cicd)" __mt_menu_pick_cicd \
    "Toggle AI Integration (mt-toggle-ai)" mt-toggle-ai \
    "Toggle mt-radar Bulk-Indexing Warning (mt-toggle-radar-index-warning)" mt-toggle-radar-index-warning \
    "Set mt-radar Bulk-Indexing Warning Threshold (mt-set-radar-index-warning-threshold)" __mt_menu_set_radar_index_warning_threshold \
    "Toggle Format-on-Push (mt-toggle-format-on-push)" mt-toggle-format-on-push \
    "Toggle Update-Divergence Confirmation (mt-toggle-update-confirm)" mt-toggle-update-confirm \
    "Set Git Sync URL (mt-add-sync-url)" __mt_menu_add_sync_url
}

#######################################
# System: "Setup & Config" -> "Secrets & Collaboration" submenu -- a
# thin pointer into the top-level Secrets Manager (mt-secrets already
# covers add/update/delete/info for every secret type) plus collaborator
# setup, rather than duplicating secret-management entries in two places
#######################################
__mt_menu_setup_secrets() {
  __mt_menu_submenu "🔐 Secrets & Collaboration" \
    "Manage Secrets (mt-secrets)" mt-secrets \
    "Become a Collaborator / Fork Setup (mt-become-collaborator)" mt-become-collaborator
}

#######################################
# System: "Setup & Config" -> "Terminal & Display" submenu
#######################################
__mt_menu_setup_terminal() {
  __mt_menu_submenu "🎨 Terminal & Display" \
    "Change Theme (mt-set-theme)" __mt_menu_pick_theme \
    "Gemini Status (mt-get-gemini-status)" mt-get-gemini-status \
    "View Prompt Display Settings (mt-toggle-display)" mt-toggle-display \
    "Toggle a Prompt Element (mt-toggle-display)" __mt_menu_toggle_display_element \
    "Set GCP Display Mode (mt-toggle-display)" __mt_menu_pick_gcp_display_mode \
    "Toggle AI Model/Version Detail (mt-toggle-display)" __mt_menu_toggle_ai_model \
    "Toggle Compact Icon Labels (mt-toggle-display)" __mt_menu_toggle_compact_labels \
    "Set Max Git Branch Name Length (mt-toggle-display)" __mt_menu_set_git_branch_len \
    "Toggle Production GCP Background Warning (mt-toggle-display)" __mt_menu_toggle_prod_bg_warning
}

#######################################
# System: "Setup & Config" -> "Maintenance & View" submenu
#######################################
__mt_menu_setup_maintenance() {
  __mt_menu_submenu "🔧 Maintenance & View" \
    "Run Diagnostics (mt-doctor)" mt-doctor \
    "Run Full Test Suite (mt-test-all)" mt-test-all \
    "Reload Config + Refresh Caches (mt-hard-reload)" __mt_menu_hard_reload \
    "Reload Config from Disk (mt-load-config)" mt-load-config \
    "Clean Up Legacy config.yaml Keys (mt-migrate-config)" mt-migrate-config \
    "Open config.yaml in IDE (mt-open-config)" mt-open-config \
    "View Active Configuration (mt-config)" mt-config \
    "⚠️  Uninstall Framework (mt-uninstall)" mt-uninstall
}

#######################################
# System: "Setup & Config" category picker -- routes to the Guided
# Wizards, Quick Setters & Toggles, Secrets & Collaboration, Terminal &
# Display, and Maintenance & View submenus
#######################################
__mt_menu_setup() {
  __mt_menu_category "⚙️  Setup & Config" \
    "🧙 Guided Wizards" __mt_menu_setup_wizards \
    "⚡ Quick Setters & Toggles" __mt_menu_setup_quick \
    "🔐 Secrets & Collaboration" __mt_menu_setup_secrets \
    "🎨 Terminal & Display" __mt_menu_setup_terminal \
    "🔧 Maintenance & View" __mt_menu_setup_maintenance
}

#######################################
# System: "AI Workflows" submenu
#######################################
__mt_menu_ai() {
  __mt_menu_submenu "🤖 AI Workflows" \
    "Query AI (ai)" __mt_menu_ai_query \
    "Explain a Command (ai-explain)" __mt_menu_ai_explain \
    "Debug Last Failed Command (mt-ai-debug)" mt-ai-debug \
    "Check AI Quota (mt-ai-quota)" mt-ai-quota \
    "View Live Model Catalog (mt-ai-models)" mt-ai-models \
    "Read a Past Claude Code Session (ai-session)" __mt_menu_ai_session
}

#######################################
# System: "Code Exports" submenu
#######################################
__mt_menu_exports() {
  __mt_menu_submenu "📦 Code Exports" \
    "Interactive Export (mt-export -i)" __mt_menu_export_interactive \
    "Copy to Clipboard (mt-copy)" __mt_menu_copy_prompt \
    "Interactive Export Cleanup (mt-export-cleanup -i)" __mt_menu_export_cleanup_interactive
}

#######################################
# System: "Search & Docs" submenu
#######################################
__mt_menu_docs() {
  __mt_menu_submenu "🔍 Search & Docs" \
    "Search Commands (mt-search -i)" __mt_menu_search_interactive \
    "Run a Command (mt-run)" mt-run \
    "Fuzzy-Find Any Tool (mt-fzf)" mt-fzf \
    "List Functions (mt-list --func)" __mt_menu_list_func \
    "List Aliases (mt-list --alias)" __mt_menu_list_alias \
    "Browse Categories (mt-cats)" mt-cats \
    "Refresh Docs & Caches (mt-refresh-caches)" mt-refresh-caches \
    "💡 Suggest a Backlog Idea/Gap (mt-suggest)" mt-suggest
}

#######################################
# System: "Docker Tools" submenu -- daemon controls come first since
# everything below them needs the daemon running, then section headers
# (non-actionable rows, see __mt_menu_submenu) break the remaining items
# into Containers / Compose Projects / Images & Registry / Cleanup so a
# 15-item list stays scannable, with broad-impact actions (restart-all,
# nuke) flagged with a ⚠️ label prefix so the warning is visible before
# the item is even selected, not just after.
#######################################
__mt_menu_docker() {
  __mt_menu_submenu "🐳 Docker Tools" \
    "🟢 Start Docker Daemon (docker-daemon start)" __mt_menu_docker_start \
    "🔴 Stop Docker Daemon (docker-daemon stop)" __mt_menu_docker_stop \
    "── Containers ──" "" \
    "List / Manage Containers (docker-containers)" docker-containers \
    "Shell into Container (docker-shell)" docker-shell \
    "Launch Throwaway Sandbox (docker-sandbox)" docker-sandbox \
    "Tail Container Logs (docker-tail)" docker-tail \
    "Check Bind Mounts (docker-mounts)" docker-mounts \
    "── Compose Projects ──" "" \
    "Restart a Project (docker-reboot)" __mt_menu_docker_reboot \
    "Check for Image Updates (docker-update)" __mt_menu_docker_update \
    "⚠️  Restart All Projects (docker-reboot-all)" docker-reboot-all \
    "── Images & Registry ──" "" \
    "Build Image (docker-build)" docker-build \
    "Tag Image for Registry (docker-tag)" docker-tag \
    "Push Image (docker-push)" docker-push \
    "Build + Push Release (docker-release)" docker-release \
    "Deploy via Helm (docker-deploy)" docker-deploy \
    "── Cleanup ──" "" \
    "⚠️  Nuke Unused Resources (docker-nuke)" docker-nuke
}

#######################################
# System: "Kubernetes Tools" submenu -- status/context come first since
# everything below them needs a working context, followed by everyday
# usage, then broad-impact/irreversible actions (scale, delete) flagged
# with a ⚠️ label prefix so the warning is visible before the item is
# even selected, not just after. Mirrors __mt_menu_docker's structure.
#######################################
__mt_menu_k8s() {
  __mt_menu_submenu "⎈  Kubernetes Tools" \
    "Show Status (k8s-status)" k8s-status \
    "Switch Context (k8s-ctx)" k8s-ctx \
    "Connect to GKE Cluster (k8s-gke-connect)" k8s-gke-connect \
    "Get/Set Namespace (k8s-ns)" k8s-ns \
    "List Pods (k8s-pods)" k8s-pods \
    "Shell into Pod (k8s-shell)" k8s-shell \
    "Tail Pod Logs (k8s-tail)" k8s-tail \
    "Restart Deployment (k8s-restart)" k8s-restart \
    "⚠️  Scale Deployment (k8s-scale)" k8s-scale \
    "⚠️  Delete Resource (k8s-delete)" k8s-delete
}

#######################################
# System: "Helm Tools" submenu -- status/repos/search come first as
# read-only lookups, then the release lifecycle in the order you'd
# actually use it (install -> upgrade -> inspect), with rollback/
# uninstall flagged with a ⚠️ label prefix since both are routed through
# the destructive-op guard. Mirrors __mt_menu_k8s's structure.
#######################################
__mt_menu_helm() {
  __mt_menu_submenu "⛵ Helm Tools" \
    "Show Status (helm-status)" helm-status \
    "List Repos (helm-repo)" helm-repo \
    "Add Repo (helm-repo add)" __mt_menu_helm_repo_add \
    "Search Charts (helm-search)" helm-search \
    "List Releases (helm-list)" helm-list \
    "Install Chart (helm-install)" helm-install \
    "Upgrade Release (helm-upgrade)" helm-upgrade \
    "View Release Values (helm-values)" helm-values \
    "⚠️  Roll Back Release (helm-rollback)" helm-rollback \
    "⚠️  Uninstall Release (helm-uninstall)" helm-uninstall
}

#######################################
# System: "Minikube (Local Cluster)" submenu -- status/start come first
# since everything below needs a running cluster, followed by everyday
# usage, then the irreversible delete flagged with a ⚠️ label prefix.
# Mirrors __mt_menu_k8s's structure.
#######################################
__mt_menu_minikube() {
  __mt_menu_submenu "🧪 Minikube (Local Cluster)" \
    "Show Status (mk-status)" mk-status \
    "Start Cluster (mk-start)" mk-start \
    "Stop Cluster (mk-stop)" mk-stop \
    "Open Dashboard (mk-dashboard)" mk-dashboard \
    "Shell into Node (mk-ssh)" mk-ssh \
    "Start Tunnel (mk-tunnel)" mk-tunnel \
    "Toggle Addon (mk-addons)" mk-addons \
    "Load Local Image (mk-load-image)" mk-load-image \
    "⚠️  Delete Cluster (mk-delete)" mk-delete
}

#######################################
# System: "GCP" -> "Project & Auth" submenu
#######################################
__mt_menu_gcp_project() {
  __mt_menu_submenu "🔑 Project & Auth" \
    "Switch GCP Project (gcl-set-project)" gcl-set-project \
    "List gcloud Config (gcl-config)" gcl-config \
    "Export Project Vars (gcl-export-vars)" gcl-export-vars \
    "Show Project Number (gcl-get-project-number)" gcl-get-project-number \
    "Check gcloud Token (gcl-auth-check)" gcl-auth-check \
    "Summarise GCS Prefixes (gcl-gcs-summary)" __mt_menu_gcs_summary \
    "Summarise Cloud Run Logs (gcl-run-log-summary)" __mt_menu_run_log_summary \
    "Compare Two Cloud Run Revisions (gcl-run-log-summary --compare)" __mt_menu_run_log_compare \
    "Run Read-Only BigQuery Query (gcl-bq-query)" __mt_menu_bq_query \
    "Describe Workload Identity Pool (gcl-wif-describe)" __mt_menu_wif_describe \
    "List Audit-Log Changes (gcl-audit-changes)" gcl-audit-changes \
    "Search Logs Across Services (gcl-logging-search)" __mt_menu_logging_search \
    "Read Monitoring Metric (gcl-metric-read)" __mt_menu_metric_read \
    "Look Up SKU Prices (gcl-sku-price)" __mt_menu_gcl_sku_price \
    "Monitoring Inventory (gcl-monitoring-inventory)" __mt_menu_monitoring_inventory \
    "List Scheduler Jobs (gcl-scheduler list)" __mt_menu_scheduler_list \
    "Read Firestore Document (gcl-firestore get)" __mt_menu_firestore_get \
    "Describe Scheduler Job (gcl-scheduler describe)" __mt_menu_scheduler_describe \
    "gcloud Auth Login (gcl-login)" gcl-login \
    "gcloud ADC Login (gcl-login-adc)" gcl-login-adc \
    "Update gcloud CLI (gcl-update)" gcl-update
}

#######################################
# System: "GCP" -> "IAM & Org Policies" submenu
#######################################
__mt_menu_gcp_iam() {
  __mt_menu_submenu "🛡️  IAM & Org Policies" \
    "Show IAM Bindings (gcl-iam-show)" gcl-iam-show \
    "Can a Member Do X? (gcl-iam-can)" __mt_menu_gcl_iam_can \
    "List Org Policies (gcl-org-policies)" gcl-org-policies \
    "List Service Accounts (gcl-iam-ls)" __mt_menu_gcl_iam_ls \
    "Audit Service Account Trust (gcl-sa-audit)" gcl-sa-audit \
    "Audit Unused Keys and API Keys (gcl-credential-audit)" __mt_menu_gcl_credential_audit
}

#######################################
# System: "GCP" -> "Compute Engine" submenu
#######################################
__mt_menu_gcp_compute() {
  __mt_menu_submenu "🖥️  Compute Engine" \
    "List VM Instances (gce-ls)" __mt_menu_gce_ls \
    "SSH into Instance (gce-ssh)" __mt_menu_gce_ssh \
    "Diagnose Managed Instance Group (gcl-mig-diagnose)" __mt_menu_gcl_mig_diagnose \
    "Image Lineage of VMs and Templates (gcl-image-lineage)" __mt_menu_gcl_image_lineage \
    "App Engine Runtime Audit (gcl-gae-runtime-audit)" __mt_menu_gcl_gae_runtime_audit
}

#######################################
# System: "GCP" -> "Network" submenu
#######################################
__mt_menu_gcp_network() {
  __mt_menu_submenu "🌐 Network" \
    "Network Dependency Scan (gcl-network-deps)" __mt_menu_gcl_network_deps \
    "Load Balancer TLS Audit (gcl-lb-tls-audit)" gcl-lb-tls-audit \
    "Peering Pre-Flight Check (gcl-peering-preflight)" __mt_menu_gcl_peering_preflight
}

#######################################
# System: "GCP" -> "Storage & Registry" submenu
#######################################
__mt_menu_gcp_storage() {
  __mt_menu_submenu "📦 Storage & Registry" \
    "List Storage Buckets/Contents (gcs-ls)" __mt_menu_gcs_ls \
    "List Artifact Registry Repos (gcl-gar-ls)" __mt_menu_gcl_gar_ls \
    "Configure Artifact Registry Auth (gcl-gar-docker)" __mt_menu_gcp_gar_docker \
    "Which Registry Images Are In Use? (gcl-gar-usage)" __mt_menu_gcl_gar_usage
}

#######################################
# System: "GCP" -> "BigQuery & Pub/Sub" submenu
#######################################
__mt_menu_gcp_data() {
  __mt_menu_submenu "📊 BigQuery & Pub/Sub" \
    "Run BigQuery SQL (bq-query)" __mt_menu_bq_query \
    "List BigQuery Datasets (bq-ls)" __mt_menu_bq_ls \
    "List Pub/Sub Topics (gcl-ps-topics)" __mt_menu_gcl_ps_topics \
    "List Pub/Sub Subscriptions (gcl-ps-subs)" __mt_menu_gcl_ps_subs \
    "Map Pub/Sub Topics to Subscriptions (gcl-pubsub-map)" __mt_menu_gcl_ps_map \
    "Pull a Pub/Sub Message (gcl-ps-pull)" __mt_menu_gcp_ps_pull \
    "Dataflow Job Inventory (gcl-dataflow-inventory)" __mt_menu_gcl_dataflow_inventory
}

#######################################
# System: "GCP" -> "Cloud Run Functions" submenu
#######################################
__mt_menu_gcp_functions() {
  __mt_menu_submenu "⚡ Cloud Run Functions" \
    "List Functions (gcl-crf-ls)" __mt_menu_gcp_crf_ls \
    "Tail Function Logs (gcl-crf-logs)" __mt_menu_gcp_crf_logs \
    "Match Plain Env to Secret (gcl-run-env match)" __mt_menu_run_env_match \
    "Old Revisions Holding Plain Env (gcl-run-env revisions)" __mt_menu_run_env_revisions
}

#######################################
# System: "GCP" -> "Secrets & Raw gcloud" submenu
#######################################
__mt_menu_gcp_raw() {
  __mt_menu_submenu "🔧 Secrets & Raw gcloud" \
    "Read Secret Manager Secret (gcl-get-secret)" __mt_menu_gcp_get_secret \
    "Run gcloud as JSON (gcl-as-json)" __mt_menu_gcl_as_json \
    "Find Consumers of a Secret or Env Var (gcl-secret-consumers)" __mt_menu_run_secret_consumers
}

#######################################
# System: "GCP" category picker -- split into per-service submenus since
# the flat list grew past 20 items once every "-ls" shortcut alias was
# added; Kubernetes has its own top-level "Kubernetes Tools" submenu
# (see __mt_menu_k8s) rather than living under here.
#######################################
__mt_menu_gcp() {
  __mt_menu_category "☁️  GCP" \
    "🔑 Project & Auth" __mt_menu_gcp_project \
    "🛡️  IAM & Org Policies" __mt_menu_gcp_iam \
    "🖥️  Compute Engine" __mt_menu_gcp_compute \
    "🌐 Network" __mt_menu_gcp_network \
    "📦 Storage & Registry" __mt_menu_gcp_storage \
    "📊 BigQuery & Pub/Sub" __mt_menu_gcp_data \
    "⚡ Cloud Run Functions" __mt_menu_gcp_functions \
    "🔧 Secrets & Raw gcloud" __mt_menu_gcp_raw
}

#######################################
# System: "Terraform" submenu -- only the framework's own value-add
# commands are listed here (validation, AI IAM analysis, Checkov
# scanning, resource/var-file helpers); the ~30 short terraform aliases
# (tfa, tfp, tfd, tfw*, etc.) are deliberately excluded since they're
# meant as direct-typed 1:1 CLI shortcuts, not discrete browsable
# features -- listing them here would just be 'terraform <subcommand>'
# with extra steps.
#######################################
__mt_menu_terraform() {
  __mt_menu_submenu "🏔️  Terraform" \
    "Validate All Terraform (tf-val-all)" tf-val-all \
    "Scan with Checkov (tf-scan)" __mt_menu_tf_scan \
    "Summarise Remote State in GCS (tf-state-summary)" __mt_menu_tf_state_summary \
    "Clean Terraform Caches (tf-clean)" tf-clean \
    "Generate IAM Bindings (tf-ai-iam)" tf-ai-iam \
    "Plan Resource Replacement (tf-replace)" __mt_menu_tf_replace \
    "Run with YAML Var File (tf-yaml)" __mt_menu_tf_yaml \
    "Test Files Against OPA Policies (mt-conftest)" __mt_menu_conftest \
    "Run OPA Policy Unit Tests (mt-conftest --verify)" __mt_menu_conftest_verify
}

#######################################
# System: "Git Workflows" -> "Branches & Repos" submenu
#######################################
__mt_menu_git_repos() {
  __mt_menu_submenu "🌱 Branches & Repos" \
    "New Feature Branch (git-new-feature)" __mt_menu_git_new_feature \
    "Create GitHub Repo for This Directory (git-create-repo)" git-create-repo \
    "List Local Repos (mt-repos)" mt-repos \
    "Repo Radar (mt-radar)" mt-radar \
    "Activity Report Since a Date (mt-activity)" __mt_menu_activity \
    "Clone Repository (mt-git-clone)" __mt_menu_git_clone \
    "Bulk-Clone a Project (mt-clone -i)" __mt_menu_clone_wizard \
    "Bulk-Update Repos (mt-bulk-update)" __mt_menu_bulk_update \
    "Bulk-Update Repos, Background (mt-bulk-update -b)" __mt_menu_bulk_update_bg \
    "Search Across All Repos (mt-grep-repos)" __mt_menu_grep_repos \
    "Audit Retired Branches Across Repos (mt-branch-audit)" mt-branch-audit \
    "Check Repo Before Publishing (git-publish-check)" git-publish-check \
    "List Open Pull Requests (git-review-prs)" git-review-prs \
    "Diff All Uncommitted Changes incl. Untracked (git-diff-all)" git-diff-all \
    "Show Bitbucket Pull Request (bb-pr)" __mt_menu_bb_pr \
    "Show Bitbucket PR Checks (bb-pr --checks)" __mt_menu_bb_pr_checks \
    "Re-run a PR Pipeline (bb-pipeline-run --pr)" __mt_menu_bb_pipeline_run_pr \
    "Merge Bitbucket Pull Request (bb-pr --merge)" __mt_menu_bb_pr_merge \
    "Merge a PR When Its Checks Pass (bb-pr --merge --wait)" __mt_menu_bb_pr_merge_wait \
    "List Bitbucket Pipeline Runs (bb-pipelines)" __mt_menu_bb_pipelines \
    "Last Run per Pipeline (bb-pipelines --by-selector)" __mt_menu_bb_pipelines_by_selector \
    "Stop a Pipeline Run (bb-pipelines --stop)" __mt_menu_bb_pipeline_stop \
    "Resume a Paused Step (bb-pipelines --run-step)" __mt_menu_bb_pipeline_resume \
    "Search Pipeline Step Logs (bb-log-search)" __mt_menu_bb_log_search \
    "List Bitbucket Environments (bb-env)" __mt_menu_bb_env \
    "List Bitbucket Deployments (bb-deployments)" __mt_menu_bb_deployments \
    "List Bitbucket Variables (bb-var)" __mt_menu_bb_var \
    "Find Unused Bitbucket Variables (bb-var-usage)" __mt_menu_bb_var_usage \
    "Create Repo From Existing (bb-repo-create)" __mt_menu_bb_repo_create \
    "Show Repository Settings (bb-repo-show)" __mt_menu_bb_repo_show \
    "Read Confluence Page (conf-get)" __mt_menu_conf_get \
    "Update Confluence Page (conf-put)" __mt_menu_conf_put \
    "Search Confluence (conf-search)" __mt_menu_conf_search
}

#######################################
# System: "Git Workflows" -> "Commit, Push & PRs" submenu
#######################################
__mt_menu_git_commit() {
  __mt_menu_submenu "📤 Commit, Push & PRs" \
    "Stage, Commit & Push All (git-push-all)" __mt_menu_git_push_all \
    "AI-Grouped Push (git-ai-push-all)" git-ai-push-all \
    "Raise a Pull Request (git-raise-pr)" git-raise-pr
}

#######################################
# System: "Git Workflows" -> "AI Tools" submenu
#######################################
__mt_menu_git_ai() {
  __mt_menu_submenu "🤖 AI Tools" \
    "AI-Generate .gitignore (mt-ai-gitignore)" mt-ai-gitignore \
    "AI-Generate README (mt-ai-readme)" mt-ai-readme
}

#######################################
# System: "Git Workflows" -> "Maintenance & Cleanup" submenu -- the
# destructive hard-reset is flagged and pushed to the very end.
#######################################
__mt_menu_git_maintenance() {
  __mt_menu_submenu "🧹 Maintenance & Cleanup" \
    "Rebase onto Default Branch (git-default-rebase)" git-default-rebase \
    "Clean Merged Branches (git-clean-merged)" git-clean-merged \
    "Show Pretty Log Graph (git-pretty-log)" git-pretty-log \
    "Open Remote URL (git-view-remote)" git-view-remote \
    "⚠️  Hard-Reset to Upstream (git-nuke)" git-nuke
}

#######################################
# System: "Git Workflows" -> "Profile Sync" submenu -- every command
# that syncs THIS framework's own dotfiles repo/checkout, grouped here
# rather than scattered across Setup & Config and System & Bootstrap
# since they're all fundamentally the same Git-backed sync workflow.
#######################################
__mt_menu_git_sync() {
  __mt_menu_submenu "🔄 Profile Sync" \
    "Sync to Remote, AI-Assisted (mtupd)" __mt_menu_mtupd \
    "Sync to Remote, Fast/No AI (mtupd-fast)" __mt_menu_mtupd_fast \
    "Pull Latest Updates (mt-get-update)" mt-get-update \
    "One-Time Symlink Migration (mt-migrate-symlink)" mt-migrate-symlink \
    "Download Release Zip (mt-download-release)" mt-download-release \
    "Reindex Personal Repos for mt-radar (mtindp)" __mt_menu_mtindp
}

#######################################
# System: "Git Workflows" category picker -- split into Branches &
# Repos, Commit/Push & PRs, AI Tools, Maintenance & Cleanup, and Profile
# Sync submenus since the flat list grew past 20 items once mt-radar and
# every profile-sync command were folded in.
#######################################
__mt_menu_git() {
  __mt_menu_category "🌿 Git Workflows" \
    "🌱 Branches & Repos" __mt_menu_git_repos \
    "📤 Commit, Push & PRs" __mt_menu_git_commit \
    "🤖 AI Tools" __mt_menu_git_ai \
    "🧹 Maintenance & Cleanup" __mt_menu_git_maintenance \
    "🔄 Profile Sync" __mt_menu_git_sync
}

#######################################
# System: "General Utilities" -> "Networking & Serving" submenu
#######################################
__mt_menu_utilities_networking() {
  __mt_menu_submenu "🌐 Networking & Serving" \
    "Serve Current Directory over HTTP (mt-http-server)" mt-http-server \
    "HTTP Server Manager (mt-server-manager)" mt-server-manager \
    "Run Internet Speed Test (mt-speedtest)" mt-speedtest \
    "List LAN Devices (net-lan-devices)" net-lan-devices
}

#######################################
# System: "General Utilities" -> "Scaffolding & Formatting" submenu
#######################################
__mt_menu_utilities_scaffolding() {
  __mt_menu_submenu "🏗️  Scaffolding & Formatting" \
    "Scaffold Repo from Blueprint (mt-blueprint)" mt-blueprint \
    "Format Code to Google Style (google-fmt)" google-fmt \
    "Format Python with Ruff (ruff-fmt)" __mt_menu_ruff_fmt \
    "Run uv Project Tests with Coverage (uv-pytest)" uv-pytest \
    "Check Python with Ruff, read-only (ruff-check)" ruff-check \
    "Format Shell Scripts (sh-fmt-all)" __mt_menu_sh_fmt_all
}

#######################################
# System: "General Utilities" -> "Dev Environment" submenu -- Python
# venv/pip shortcuts and one-liner Maven/Spring Boot commands, all
# operating on the current directory
#######################################
__mt_menu_utilities_dev() {
  __mt_menu_submenu "🧑‍💻 Dev Environment" \
    "Create + Activate venv (venv-make)" __mt_menu_venv_make \
    "Activate Existing venv (venv-up)" __mt_menu_venv_up \
    "Install pip Requirements (pip-load)" __mt_menu_pip_load \
    "Save pip Requirements (pip-save)" __mt_menu_pip_save \
    "Maven Clean Install (mci)" __mt_menu_mci \
    "Spring Boot Run (boot-run)" __mt_menu_boot_run \
    "Dependency Vulnerability Audit (mt-audit-deps)" mt-audit-deps \
    "Check for Outdated Dependencies (mt-deps-outdated)" mt-deps-outdated \
    "Add NVD API Key (mt-add-nvd-key)" mt-add-nvd-key
}

#######################################
# System: "General Utilities" -> "Encoding" submenu
#######################################
__mt_menu_utilities_encoding() {
  __mt_menu_submenu "🔢 Encoding" \
    "Encode Text to Base64 (base64-enc)" __mt_menu_base64_encode \
    "Decode Base64 Text (base64-dec)" __mt_menu_base64_decode
}

__mt_menu_win_screenshot() {
  local title index
  local -a args=()
  read -r -p "Window title glob (e.g. *Notepad*): " title < /dev/tty
  [ -n "$title" ] || return 1
  read -r -p "Match number if several windows match (blank for none): " index < /dev/tty
  [ -z "$index" ] || args+=(--index "$index")
  mt-win-screenshot "$title" "${args[@]}"
}

#######################################
# System: "General Utilities" -> "Inspection & History" submenu
#######################################
__mt_menu_utilities_inspection() {
  __mt_menu_submenu "📊 Inspection & History" \
    "List Largest Files (mt-top-files)" mt-top-files \
    "Audit VCS Root (mt-vcs-audit)" mt-vcs-audit \
    "Show Command History (mt-cmd-history)" mt-cmd-history \
    "Run/Save Clipboard Code (mt-apply)" mt-apply \
    "Check HTML Tags & Anchors (mt-html-check)" __mt_menu_html_check \
    "Make an HTTP Request (mt-http)" __mt_menu_http \
    "Screenshot a Windows Window from WSL (mt-win-screenshot)" __mt_menu_win_screenshot
}

#######################################
# System: "General Utilities" -> "Backup & Jobs" submenu
#######################################
__mt_menu_utilities_backup() {
  __mt_menu_submenu "💾 Backup & Jobs" \
    "List Background Jobs (mt-jobs)" mt-jobs \
    "Backup Current Directory (mt-backup)" mt-backup \
    "Restore from Backup (mt-restore)" mt-restore
}

#######################################
# System: "General Utilities" category picker -- routes to Networking &
# Serving, Scaffolding & Formatting, Dev Environment, Encoding,
# Inspection & History, and Backup & Jobs submenus instead of one flat
# undifferentiated list.
#######################################
__mt_menu_utilities() {
  __mt_menu_category "🛠️  General Utilities" \
    "🌐 Networking & Serving" __mt_menu_utilities_networking \
    "🏗️  Scaffolding & Formatting" __mt_menu_utilities_scaffolding \
    "🧑‍💻 Dev Environment" __mt_menu_utilities_dev \
    "🔢 Encoding" __mt_menu_utilities_encoding \
    "📊 Inspection & History" __mt_menu_utilities_inspection \
    "💾 Backup & Jobs" __mt_menu_utilities_backup
}

#######################################
# System: "System & Bootstrap" submenu
#######################################
__mt_menu_system() {
  __mt_menu_submenu "⚡ System & Bootstrap" \
    "Install Missing Dependencies (bootstrap)" bootstrap \
    "Install Pending Packages (sys-install)" sys-install \
    "Update System Packages (sys-update)" sys-update \
    "Update, Bootstrap & Reload (sys-update-install)" __mt_menu_sys_update_install \
    "Framework Health Dashboard (mt-status)" mt-status \
    "Show Profile Version (mt-get-version)" mt-get-version \
    "View Framework Logs (mt-logs)" mt-logs
}

#######################################
# System: "Launchers" -> "Navigate (cd)" submenu
#######################################
__mt_menu_launchers_navigate() {
  __mt_menu_submenu "📂 Navigate (cd)" \
    "cd to Dotfiles Repo (mt-dotfiles)" mt-dotfiles \
    "cd to ~/.bash.d (cd-bashd)" __mt_menu_cd_bashd \
    "cd to VCS Root (cd-git-home)" __mt_menu_cd_git_home \
    "cd to VCS Personal (cd-git-personal)" __mt_menu_cd_git_personal \
    "cd to AI Workspace (cd-ai-workspace)" cd-ai-workspace \
    "cd to Docker Dir + Explorer (cd-win-docker)" cd-win-docker \
    "cd to Current Repo's Root (cd-repo-root)" cd-repo-root
}

#######################################
# System: "Launchers" -> "IDE & Homepage" submenu
#######################################
__mt_menu_launchers_ide() {
  __mt_menu_submenu "💻 IDE & Homepage" \
    "Open Current Dir in IDE (ide)" ide \
    "Open Dotfiles Homepage (mt-open-homepage)" mt-open-homepage
}

#######################################
# System: "Launchers" -> "Open in File Manager" submenu
#######################################
__mt_menu_launchers_filemanager() {
  __mt_menu_submenu "🗂️  Open in File Manager" \
    "Open Current Dir in File Manager (win)" win \
    "Open AI Workspace in File Manager (win-ai-workspace)" win-ai-workspace \
    "Open Docker Root in File Manager (win-docker)" win-docker \
    "Open Sync Repo in File Manager (win-sync)" win-sync \
    "Open Exports Dir in File Manager (win-export)" win-export \
    "Open VCS Root in File Manager (win-vcs)" win-vcs
}

#######################################
# System: "Launchers" category picker -- routes to Navigate (cd), IDE &
# Homepage, and Open in File Manager submenus instead of interleaving
# all three action types in one flat list.
#######################################
__mt_menu_launchers() {
  __mt_menu_category "🚀 Launchers" \
    "📂 Navigate (cd)" __mt_menu_launchers_navigate \
    "💻 IDE & Homepage" __mt_menu_launchers_ide \
    "🗂️  Open in File Manager" __mt_menu_launchers_filemanager
}

#######################################
# System: Launch the interactive master router for the entire framework.
# Categories are matched by exact label text rather than a numbered
# prefix, since fzf fuzzy-matches the text you type -- a visible number
# would suggest a quick-jump keystroke that doesn't actually work once
# more than 9 categories exist (typing "1" would fuzzy-match every label
# containing that digit, not just category 1).
# Usage: mt-menu
#######################################
mt-menu() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local -a labels=(
    "⚙️  Setup & Config"
    "🤖 AI Workflows"
    "📦 Code Exports"
    "🔍 Search & Docs"
    "🐳 Docker Tools"
    "⎈  Kubernetes Tools"
    "⛵ Helm Tools"
    "🧪 Minikube (Local Cluster)"
    "☁️  GCP"
    "🏔️  Terraform"
    "🌿 Git Workflows"
    "🛠️  General Utilities"
    "⚡ System & Bootstrap"
    "🚀 Launchers"
    "🔐 Secrets Manager"
    "🔒 Private Commands"
  )
  local -a commands=(
    __mt_menu_setup
    __mt_menu_ai
    __mt_menu_exports
    __mt_menu_docs
    __mt_menu_docker
    __mt_menu_k8s
    __mt_menu_helm
    __mt_menu_minikube
    __mt_menu_gcp
    __mt_menu_terraform
    __mt_menu_git
    __mt_menu_utilities
    __mt_menu_system
    __mt_menu_launchers
    mt-secrets
    __mt_menu_private
  )

  while true; do
    echo -e "${CB_BLUE}==========================================================${C_RESET}"
    echo -e "${CB_BLUE}              MT DEVOPS FRAMEWORK - MASTER MENU            ${C_RESET}"
    echo -e "${CB_BLUE}==========================================================${C_RESET}\n"

    local -a options=("${labels[@]}" "🚪 Exit")
    local choice
    choice=$(printf '%s\n' "${options[@]}" | fzf --prompt="🚀 Select a category > " --height=~20 --layout=reverse --border)
    [ -z "$choice" ] && return 0
    [ "$choice" = "🚪 Exit" ] && return 0

    local i
    for i in "${!labels[@]}"; do
      if [ "${labels[$i]}" = "$choice" ]; then
        "${commands[$i]}"
        break
      fi
    done
  done
}
