# shellcheck shell=bash
# ------------------------------------------
# Docker: Container Management Utilities
# ------------------------------------------
# ~/.bash.d/02-utilities/30-docker.sh

#######################################
# Docker: Check whether the Docker daemon is reachable
# Returns:
#   0 if 'docker info' succeeds, 1 otherwise
#######################################
__docker_is_running() {
  docker info > /dev/null 2>&1
}

#######################################
# Docker: Start the Docker daemon via systemd and wait until it's
# actually ready to accept commands, not just until systemctl returns --
# dockerd can take a few seconds to finish initializing after the unit
# reports active, and callers need a real answer, not an optimistic one.
# Returns:
#   0 once 'docker info' succeeds, 1 on failure or timeout
#######################################
__docker_daemon_start() {
  if ! command -v systemctl > /dev/null 2>&1; then
    echo -e "${CB_RED}🚨 systemctl not found -- don't know how to start the Docker daemon on this system.${C_RESET}"
    return 1
  fi

  echo -e "${CB_BLUE}🐳 Starting Docker daemon...${C_RESET}"
  if ! sudo systemctl start docker; then
    echo -e "${CB_RED}🚨 Failed to start the Docker daemon.${C_RESET}"
    return 1
  fi

  local waited=0
  while ! __docker_is_running; do
    sleep 1
    ((waited++))
    if [ "$waited" -ge 30 ]; then
      echo -e "${CB_RED}🚨 Docker daemon started but isn't responding after 30s.${C_RESET}"
      return 1
    fi
  done

  echo -e "${CB_GREEN}✅ Docker daemon is running.${C_RESET}"
}

#######################################
# Docker: Shared guard for every docker-* command that needs a live
# daemon -- if it's not running, offers to start it instead of letting
# the underlying docker CLI fail with a raw connection error.
# Returns:
#   0 if Docker ends up running (already was, or was just started), 1 if
#   the user declined or the start failed
#######################################
__docker_ensure_running() {
  __docker_is_running && return 0

  echo -e "${CB_YELLOW}⚠️  Docker daemon is not running.${C_RESET}"
  local reply
  read -r -p "Start it now? [Y/n] " -n 1 reply < /dev/tty
  echo
  if [[ -n "$reply" && ! "$reply" =~ ^[Yy]$ ]]; then
    echo -e "${CB_YELLOW}🛑 Aborted.${C_RESET}"
    return 1
  fi

  __docker_daemon_start
}

#######################################
# Docker: Start, stop, restart, or check the status of the Docker daemon
# Usage: docker-daemon [start|stop|restart|status]
# Arguments:
#   $1 - Action: start, stop, restart, or status (default: status)
#######################################
docker-daemon() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  if ! command -v systemctl > /dev/null 2>&1; then
    echo -e "${CB_RED}🚨 systemctl not found -- don't know how to manage the Docker daemon on this system.${C_RESET}"
    return 1
  fi

  local action="${1:-status}"
  case "$action" in
    start)
      if __docker_is_running; then
        echo -e "${CB_GREEN}✅ Docker daemon is already running.${C_RESET}"
        return 0
      fi
      __docker_daemon_start
      ;;
    stop)
      if ! __docker_is_running; then
        echo -e "${CB_GREEN}✅ Docker daemon is already stopped.${C_RESET}"
        return 0
      fi
      echo -e "${CB_BLUE}🐳 Stopping Docker daemon...${C_RESET}"
      sudo systemctl stop docker && echo -e "${CB_GREEN}✅ Docker daemon stopped.${C_RESET}"
      ;;
    restart)
      echo -e "${CB_BLUE}🐳 Restarting Docker daemon...${C_RESET}"
      sudo systemctl stop docker 2> /dev/null
      __docker_daemon_start
      ;;
    status)
      if __docker_is_running; then
        echo -e "${CB_GREEN}✅ Docker daemon is running.${C_RESET}"
      else
        echo -e "${CB_YELLOW}⚠️  Docker daemon is not running.${C_RESET}"
      fi
      ;;
    *)
      echo "Usage: docker-daemon [start|stop|restart|status]" >&2
      return 1
      ;;
  esac
}

#######################################
# Docker: Report whether a container is ready to be considered "up" --
# running, and either healthy or has no healthcheck configured at all.
# A container still in Docker's own "starting" grace period is reported
# not-ready (the caller keeps polling) rather than treated the same as a
# genuinely "unhealthy" one -- see __docker_reboot_container_failed for
# the latter, which callers should check separately to fail fast instead
# of waiting out the rest of the timeout.
# Arguments:
#   $1 - Container name or ID
# Returns:
#   0 if ready, 1 otherwise (including if the container doesn't exist)
#######################################
__docker_reboot_container_ready() {
  local container="$1"
  local state health
  state=$(docker inspect --format '{{.State.Status}}' "$container" 2> /dev/null) || return 1
  [ "$state" = "running" ] || return 1

  health=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$container" 2> /dev/null) || return 1
  [ "$health" = "healthy" ] || [ "$health" = "none" ]
}

#######################################
# Docker: Report whether a container's healthcheck has definitively
# failed -- Docker itself only ever sets health to "unhealthy" after its
# own start_period + retries have already elapsed, so unlike "starting"
# this is never a false negative and callers can fail fast on it instead
# of waiting out the rest of __docker_reboot_wait_for_project's timeout.
# Arguments:
#   $1 - Container name or ID
# Returns:
#   0 if unhealthy, 1 otherwise (including if the container doesn't exist)
#######################################
__docker_reboot_container_failed() {
  local container="$1"
  local health
  health=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$container" 2> /dev/null) || return 1
  [ "$health" = "unhealthy" ]
}

#######################################
# Docker: How long a container's own healthcheck configuration says it
# may legitimately take to report healthy -- start_period plus one
# interval per retry. A container with no healthcheck at all only needs
# to reach "running", so it reports 0 (no extra time beyond the
# caller's own floor). Interval/retries fall back to Docker's own
# defaults (30s/3) when a healthcheck is declared without overriding
# them, matching Docker's own behaviour rather than assuming 0.
#
# Reads the healthcheck config via '{{json .Config.Healthcheck}}', not
# a plain '{{.Config.Healthcheck.StartPeriod}}' template field -- Go's
# template engine renders a time.Duration field with its String()
# method ("5m0s"), not the raw nanosecond integer a plain field access
# would imply; JSON-encoding it first is what actually yields the
# nanosecond integers this function does arithmetic on.
# Arguments:
#   $1 - Container name or ID
# Outputs:
#   Seconds needed, to stdout
#######################################
__docker_reboot_health_deadline_sec() {
  local container="$1"
  local healthcheck_json
  healthcheck_json=$(docker inspect --format '{{json .Config.Healthcheck}}' "$container" 2> /dev/null)
  if [ -z "$healthcheck_json" ] || [ "$healthcheck_json" = "null" ]; then
    echo 0
    return
  fi

  jq -n --argjson h "$healthcheck_json" '
    (($h.StartPeriod // 0) / 1000000000 | floor) as $start_period_sec |
    ((if ($h.Interval // 0) > 0 then $h.Interval else 30000000000 end) / 1000000000 | floor) as $interval_sec |
    ((if ($h.Retries // 0) > 0 then $h.Retries else 3 end)) as $retries |
    $start_period_sec + $interval_sec * ($retries + 1)
  '
}

#######################################
# Docker: Resolve the Compose project name and config file a running
# container belongs to, from its own labels. Fails for a container that
# wasn't started by Docker Compose (no such labels), or whose config
# file no longer exists on disk.
# Arguments:
#   $1 - Container name or ID
#   $2 - Name of the caller's variable to receive the project name
#   $3 - Name of the caller's variable to receive the compose file path
# Returns:
#   0 on success, 1 if the container isn't Compose-managed
#######################################
__docker_reboot_compose_metadata() {
  local container="$1" project_var="$2" compose_var="$3"
  local compose_project compose_files compose_path

  compose_project=$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project"}}' "$container" 2> /dev/null) || return 1
  compose_files=$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project.config_files"}}' "$container" 2> /dev/null) || return 1
  [ -n "$compose_project" ] && [ -n "$compose_files" ] || return 1

  compose_path="${compose_files%%,*}"
  [ -f "$compose_path" ] || return 1

  printf -v "$project_var" '%s' "$compose_project"
  printf -v "$compose_var" '%s' "$compose_path"
}

#######################################
# Docker: Poll a just-recreated Compose project until every one of its
# containers reports ready (see __docker_reboot_container_ready), up to
# a timeout sized to the slowest container's own healthcheck config
# (docker.reboot_min_timeout_sec as a floor, plus each container's
# __docker_reboot_health_deadline_sec on top) -- a single flat timeout
# previously reported false failures for any container whose declared
# start_period/interval/retries legitimately needed longer than that
# floor (e.g. a 5-minute start_period). Fails fast, before the timeout
# elapses, the moment any container reports "unhealthy" (never a false
# negative -- see __docker_reboot_container_failed), instead of always
# waiting out the full timeout on a real failure.
# Arguments:
#   $1 - Path to the project's compose file
#   $2 - Name of the caller's variable to receive a diagnostic reason
#        string on failure (unset/empty on success)
# Returns:
#   0 once every container is ready, 1 on a failed or un-ready container
#######################################
__docker_reboot_wait_for_project() {
  local compose_file="$1" reason_var="$2"
  local interval="${DOCKER_REBOOT_POLL_INTERVAL_SEC:-2}"
  local timeout="${DOCKER_REBOOT_MIN_TIMEOUT_SEC:-120}"

  local containers
  containers=$(docker compose -f "$compose_file" ps -aq 2> /dev/null)
  local container extra_deadline
  while read -r container; do
    [ -z "$container" ] && continue
    extra_deadline=$(__docker_reboot_health_deadline_sec "$container")
    ((extra_deadline > 0)) && ((timeout += extra_deadline))
  done <<< "$containers"

  while ((timeout > 0)); do
    containers=$(docker compose -f "$compose_file" ps -aq 2> /dev/null)

    if [ -n "$containers" ]; then
      local all_ready=true
      while read -r container; do
        [ -z "$container" ] && continue
        if __docker_reboot_container_failed "$container"; then
          local name
          name=$(docker inspect --format '{{.Name}}' "$container" 2> /dev/null | sed 's#^/##')
          [ -n "$reason_var" ] && printf -v "$reason_var" '%s reported unhealthy' "${name:-$container}"
          return 1
        fi
        __docker_reboot_container_ready "$container" || all_ready=false
      done <<< "$containers"
      [ "$all_ready" = true ] && return 0
    fi

    sleep "$interval"
    ((timeout -= interval))
  done

  [ -n "$reason_var" ] && printf -v "$reason_var" '%s' "timed out waiting for containers to become ready"
  return 1
}

#######################################
# Docker: Extract the repository portion from an image reference.
#
# Examples:
#   redis:7                    -> redis
#   ghcr.io/example/app:latest -> ghcr.io/example/app
#   registry:5000/app:stable   -> registry:5000/app
#   image@sha256:...            -> image
#######################################
__docker_update_image_repo() {
  local image="$1"
  local ref="${image%@*}"
  local last_component="${ref##*/}"

  if [[ "$last_component" == *:* ]]; then
    printf '%s\n' "${ref%:*}"
  else
    printf '%s\n' "$ref"
  fi
}

#######################################
# Docker: Extract the tag from an image reference.
# Returns empty output for digest-pinned images.
#######################################
__docker_update_image_tag() {
  local image="$1"

  [[ "$image" == *@* ]] && return 0

  local last_component="${image##*/}"

  if [[ "$last_component" == *:* ]]; then
    printf '%s\n' "${last_component##*:}"
  else
    printf '%s\n' "latest"
  fi
}

#######################################
# Docker: Return the registry digest for an image reference without
# pulling the image.
#
# Uses Docker Buildx's registry manifest inspection and jq to extract
# the manifest digest.
#
# Arguments:
#   $1 - Image reference
# Returns:
#   0 and digest on success, 1 if the registry cannot be queried
#######################################
__docker_update_remote_digest() {
  local image="$1"
  local manifest

  manifest=$(docker buildx imagetools inspect "$image" --format '{{json .Manifest}}' 2> /dev/null) || return 1
  [ -n "$manifest" ] || return 1

  jq -r '.digest // empty' <<< "$manifest"
}

#######################################
# Docker: Return the registry digest associated with the image currently
# used by a container.
#
# Arguments:
#   $1 - Container name or ID
# Returns:
#   0 and digest on success, 1 if no RepoDigest is available
#######################################
__docker_update_local_digest() {
  local container="$1"
  local image_id digest_ref

  image_id=$(docker inspect --format '{{.Image}}' "$container" 2> /dev/null) || return 1
  digest_ref=$(docker image inspect "$image_id" --format '{{json .RepoDigests}}' 2> /dev/null | jq -r '.[0] // empty') || return 1

  [ -n "$digest_ref" ] || return 1
  [[ "$digest_ref" == *@* ]] || return 1

  printf '%s\n' "${digest_ref##*@}"
}

#######################################
# Docker: Resolve a container name/ID or a Compose project name to its
# Compose project name and config file -- shared by docker-reboot,
# docker-group-stop, and docker-group-start, all of which accept either
# form of target the same way.
#
# Scans 'docker ps -a' (every known container, not just running ones)
# rather than 'docker ps' when resolving a bare project name, so a
# project that's currently fully stopped can still be found -- e.g. by
# docker-group-start, whose whole purpose is starting one back up.
# Arguments:
#   $1 - Container name/ID, or Compose project name
#   $2 - Name of the caller's variable to receive the project name
#   $3 - Name of the caller's variable to receive the compose file path
# Returns:
#   0 on success, 1 if the target can't be resolved to a Compose project
#######################################
__docker_resolve_project() {
  local target="$1" project_var="$2" compose_var="$3"

  if docker inspect "$target" > /dev/null 2>&1; then
    __docker_reboot_compose_metadata "$target" "$project_var" "$compose_var"
    return $?
  fi

  local container
  container=$(docker ps -a --format "{{.Names}}" | while read -r c; do
    local p
    # f is required by __docker_reboot_compose_metadata's 3-arg signature; only $p is checked here
    # shellcheck disable=SC2034
    local f
    __docker_reboot_compose_metadata "$c" p f || continue
    [[ "$p" == "$target" ]] && echo "$c" && break
  done)

  [[ -n "$container" ]] || return 1
  __docker_reboot_compose_metadata "$container" "$project_var" "$compose_var"
}

#######################################
# Docker: Recreate a single Compose project
#
# Usage:
#   docker-reboot <container|project> [--verbose]
#
# Examples:
#   docker-reboot immich
#   docker-reboot immich --verbose
#######################################
docker-reboot() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  __docker_ensure_running || return 1

  local target="$1"
  local verbose=false

  if [[ "$2" == "--verbose" ]]; then
    verbose=true
  fi

  if [[ -z "$target" ]]; then
    echo "Usage: docker-reboot <container|project> [--verbose]"
    return 1
  fi

  local project="" compose_file=""
  if ! __docker_resolve_project "$target" project compose_file; then
    echo -e "${CB_RED}❌ Unable to resolve Compose project for: $target${C_RESET}"
    return 1
  fi

  echo "🔄 Restarting Docker Compose project: ${project}"

  if $verbose; then
    echo "📁 Compose: ${compose_file}"
  fi

  if $verbose; then
    docker compose -f "$compose_file" down
  else
    docker compose -f "$compose_file" down > /dev/null 2>&1
  fi

  if $verbose; then
    docker compose -f "$compose_file" up -d
  else
    docker compose -f "$compose_file" up -d > /dev/null 2>&1
  fi

  echo "⏳ Waiting for recovery..."

  local failure_reason
  if __docker_reboot_wait_for_project "$compose_file" failure_reason; then
    echo -e "${CB_GREEN}✅ Project recreated: ${project}${C_RESET}"
    return 0
  fi

  echo -e "${CB_YELLOW}⚠️  Project did not become healthy: ${project} (${failure_reason})${C_RESET}"
  return 1
}

#######################################
# Docker: Stop every container in a single Compose project in place --
# 'docker compose stop', not the down+up recreate docker-reboot does, so
# containers/networks/volumes are left intact for a later
# docker-group-start to resume.
# Usage: docker-group-stop <container|project> [--verbose]
#######################################
docker-group-stop() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  __docker_ensure_running || return 1

  local target="$1"
  local verbose=false
  [[ "$2" == "--verbose" ]] && verbose=true

  if [[ -z "$target" ]]; then
    echo "Usage: docker-group-stop <container|project> [--verbose]"
    return 1
  fi

  local project="" compose_file=""
  if ! __docker_resolve_project "$target" project compose_file; then
    echo -e "${CB_RED}❌ Unable to resolve Compose project for: $target${C_RESET}"
    return 1
  fi

  echo "🛑 Stopping Docker Compose project: ${project}"

  local stop_succeeded=true
  if $verbose; then
    docker compose -f "$compose_file" stop || stop_succeeded=false
  else
    docker compose -f "$compose_file" stop > /dev/null 2>&1 || stop_succeeded=false
  fi

  if $stop_succeeded; then
    echo -e "${CB_GREEN}✅ Project stopped: ${project}${C_RESET}"
    return 0
  fi

  echo -e "${CB_RED}❌ Failed to stop project: ${project}${C_RESET}"
  return 1
}

#######################################
# Docker: Start every container in a single Compose project -- 'docker
# compose up -d', which both creates a never-started project and
# resumes a stopped one, then waits for the same readiness
# __docker_reboot_wait_for_project uses for docker-reboot.
# Usage: docker-group-start <container|project> [--verbose]
#######################################
docker-group-start() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  __docker_ensure_running || return 1

  local target="$1"
  local verbose=false
  [[ "$2" == "--verbose" ]] && verbose=true

  if [[ -z "$target" ]]; then
    echo "Usage: docker-group-start <container|project> [--verbose]"
    return 1
  fi

  local project="" compose_file=""
  if ! __docker_resolve_project "$target" project compose_file; then
    echo -e "${CB_RED}❌ Unable to resolve Compose project for: $target${C_RESET}"
    return 1
  fi

  echo "🚀 Starting Docker Compose project: ${project}"

  if $verbose; then
    docker compose -f "$compose_file" up -d
  else
    docker compose -f "$compose_file" up -d > /dev/null 2>&1
  fi

  echo "⏳ Waiting for recovery..."

  local failure_reason
  if __docker_reboot_wait_for_project "$compose_file" failure_reason; then
    echo -e "${CB_GREEN}✅ Project started: ${project}${C_RESET}"
    return 0
  fi

  echo -e "${CB_YELLOW}⚠️  Project did not become healthy: ${project} (${failure_reason})${C_RESET}"
  return 1
}

#######################################
# Docker: Check a Compose project for image updates and optionally
# update it interactively.
#
# Usage:
#   docker-update <container|project>
#
# Behaviour:
#   1. Resolve the Compose project and canonical Compose configuration.
#   2. Inspect each service image used by the running project.
#   3. Compare the locally running image digest with the current registry
#      digest without pulling the image.
#   4. Report services with updates available.
#   5. Ask whether the project should be updated.
#   6. If approved, ask which release channel should be used for this
#      update: current, latest, stable, or release.
#   7. For latest/stable/release, a temporary Compose override is used;
#      the user's original Compose file is never modified.
#   8. Pull the selected images, recreate the project with Compose, and
#      wait for the project to become ready.
#
# Notes:
#   - Services using pinned/version-specific tags remain on their current
#     tag when an alternate release channel is selected.
#   - Digest-pinned images are not considered updateable.
#   - Services without a running container are skipped during the check.
#######################################
docker-update() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  __docker_ensure_running || return 1

  if ! command -v jq > /dev/null 2>&1; then
    echo -e "${CB_RED}❌ jq is required by docker-update but was not found.${C_RESET}"
    echo -e "${C_DIM}Run 'bootstrap' to install missing dependencies.${C_RESET}"
    return 1
  fi

  if ! docker buildx version > /dev/null 2>&1; then
    echo -e "${CB_RED}❌ Docker Buildx is required by docker-update but was not found.${C_RESET}"
    return 1
  fi

  local target="$1"

  if [[ -z "$target" ]]; then
    echo "Usage: docker-update <container|project>"
    return 1
  fi

  local project=""
  local compose_file=""

  # Resolve container name to compose metadata.
  if docker inspect "$target" > /dev/null 2>&1; then
    if ! __docker_reboot_compose_metadata "$target" project compose_file; then
      echo -e "${CB_RED}❌ Unable to resolve Compose project for: $target${C_RESET}"
      return 1
    fi
  else
    # Allow project name directly.
    local container
    container=$(docker ps --format "{{.Names}}" | while read -r c; do
      local p
      # f is required by __docker_reboot_compose_metadata's 3-arg signature; only $p is checked here.
      # shellcheck disable=SC2034
      local f
      __docker_reboot_compose_metadata "$c" p f || continue
      [[ "$p" == "$target" ]] && echo "$c" && break
    done)

    if [[ -z "$container" ]]; then
      echo -e "${CB_RED}❌ Compose project not found: $target${C_RESET}"
      return 1
    fi

    __docker_reboot_compose_metadata "$container" project compose_file
  fi

  echo -e "${CB_BLUE}🐳 Checking Docker Compose project: ${project}${C_RESET}"
  echo -e "${C_DIM}📁 Compose: ${compose_file}${C_RESET}"
  echo

  local compose_config
  compose_config=$(docker compose -f "$compose_file" config --format json 2> /dev/null)

  if [[ -z "$compose_config" ]]; then
    echo -e "${CB_RED}❌ Unable to resolve Compose configuration for: ${project}${C_RESET}"
    return 1
  fi

  local update_services=()
  local update_images=()
  local update_tags=()

  local service image container current_tag local_digest remote_digest

  echo -e "${CB_BLUE}🔍 Checking registry for image updates...${C_RESET}"
  echo

  printf "%-28s %-38s %s\n" "Service" "Current image" "Status"
  printf "%-28s %-38s %s\n" "----------------------------" "--------------------------------------" "----------------"

  while IFS=$'\t' read -r service image; do
    [ -z "$service" ] && continue
    [ -z "$image" ] && continue

    # Digest-pinned images cannot be updated through a tag/channel change.
    if [[ "$image" == *@* ]]; then
      printf "%-28s %-38s %s\n" "$service" "$image" "Pinned digest"
      continue
    fi

    container=$(docker compose -f "$compose_file" ps -q "$service" 2> /dev/null | head -n 1)

    if [[ -z "$container" ]]; then
      printf "%-28s %-38s %s\n" "$service" "$image" "Not running"
      continue
    fi

    current_tag=$(__docker_update_image_tag "$image")

    local_digest=$(__docker_update_local_digest "$container")

    if [[ -z "$local_digest" ]]; then
      printf "%-28s %-38s %s\n" "$service" "$image" "Unable to verify"
      continue
    fi

    remote_digest=$(__docker_update_remote_digest "$image")

    if [[ -z "$remote_digest" ]]; then
      printf "%-28s %-38s %s\n" "$service" "$image" "Registry unavailable"
      continue
    fi

    if [[ "$local_digest" != "$remote_digest" ]]; then
      printf "%-28s %-38s %s\n" "$service" "$image" "${CB_YELLOW}Update available${C_RESET}"
      update_services+=("$service")
      update_images+=("$image")
      update_tags+=("$current_tag")
    else
      printf "%-28s %-38s %s\n" "$service" "$image" "${CB_GREEN}Up to date${C_RESET}"
    fi
  done < <(
    jq -r '
      .services
      | to_entries[]
      | select(.value.image != null)
      | [.key, .value.image]
      | @tsv
    ' <<< "$compose_config"
  )

  echo

  if [[ "${#update_services[@]}" -eq 0 ]]; then
    echo -e "${CB_GREEN}✅ No image updates are currently available for: ${project}${C_RESET}"
    return 0
  fi

  echo -e "${CB_YELLOW}⚠️  Updates are available for ${#update_services[@]} service(s).${C_RESET}"
  echo

  local reply
  read -r -p "Update project '${project}'? [y/N] " -n 1 reply < /dev/tty || reply="n"
  echo

  if [[ ! "$reply" =~ ^[Yy]$ ]]; then
    echo -e "${CB_YELLOW}🛑 Update cancelled.${C_RESET}"
    return 0
  fi

  echo
  echo "Which release channel would you like to use for this update?"
  echo
  echo "  1) Keep current"
  echo "  2) latest"
  echo "  3) stable"
  echo "  4) release"
  echo

  local channel_choice channel="current"
  read -r -p "Select [1-4]: " channel_choice < /dev/tty || channel_choice=""

  case "$channel_choice" in
    1 | "")
      channel="current"
      ;;
    2)
      channel="latest"
      ;;
    3)
      channel="stable"
      ;;
    4)
      channel="release"
      ;;
    *)
      echo -e "${CB_YELLOW}🛑 Invalid selection. Update cancelled.${C_RESET}"
      return 1
      ;;
  esac

  echo

  local override_file=""
  local pull_compose_args=()
  local up_compose_args=()

  if [[ "$channel" == "current" ]]; then
    echo -e "${CB_BLUE}⬇️  Updating services using their current Compose image tags...${C_RESET}"

    for service in "${update_services[@]}"; do
      echo -e "  ${CB_BLUE}→${C_RESET} ${service}"
    done

    pull_compose_args=(-f "$compose_file")
    up_compose_args=(-f "$compose_file")
  else
    echo -e "${CB_BLUE}🔍 Checking '${channel}' channel availability...${C_RESET}"

    override_file=$(mktemp "${TMPDIR:-/tmp}/docker-update-${project}.XXXXXX.json") || {
      echo -e "${CB_RED}❌ Unable to create temporary Compose override.${C_RESET}"
      return 1
    }

    jq -n '{services:{}}' > "$override_file"

    local changed_services=0
    local index new_image candidate_digest repo current_channel

    for index in "${!update_services[@]}"; do
      service="${update_services[$index]}"
      image="${update_images[$index]}"
      current_channel="${update_tags[$index]}"

      # Only switch release channels for services already using a
      # recognised channel tag. Version-pinned services remain pinned.
      case "$current_channel" in
        latest | stable | release) ;;
        *)
          echo -e "  ${CB_YELLOW}⚠️${C_RESET} ${service}: keeping pinned tag '${current_channel}'"
          continue
          ;;
      esac

      repo=$(__docker_update_image_repo "$image")
      new_image="${repo}:${channel}"

      candidate_digest=$(__docker_update_remote_digest "$new_image")

      if [[ -z "$candidate_digest" ]]; then
        echo -e "  ${CB_YELLOW}⚠️${C_RESET} ${service}: ${new_image} is unavailable"
        continue
      fi

      container=$(docker compose -f "$compose_file" ps -q "$service" 2> /dev/null | head -n 1)
      local_digest=$(__docker_update_local_digest "$container")

      if [[ -z "$local_digest" ]]; then
        echo -e "  ${CB_YELLOW}⚠️${C_RESET} ${service}: unable to verify local digest"
        continue
      fi

      if [[ "$local_digest" == "$candidate_digest" ]]; then
        echo -e "  ${CB_GREEN}✓${C_RESET} ${service}: already running the '${channel}' image"
        continue
      fi

      jq \
        --arg service "$service" \
        --arg image "$new_image" \
        '.services[$service] = {"image": $image}' \
        "$override_file" > "${override_file}.tmp" && mv "${override_file}.tmp" "$override_file"

      echo -e "  ${CB_GREEN}→${C_RESET} ${service}: ${image} → ${new_image}"
      ((changed_services++))
    done

    if [[ "$changed_services" -eq 0 ]]; then
      rm -f "$override_file"
      echo
      echo -e "${CB_YELLOW}⚠️  No services can be updated to the '${channel}' channel.${C_RESET}"
      return 0
    fi

    pull_compose_args=(-f "$compose_file" -f "$override_file")
    up_compose_args=(-f "$compose_file" -f "$override_file")
  fi

  echo

  if ! docker compose "${pull_compose_args[@]}" pull; then
    [ -n "$override_file" ] && rm -f "$override_file"
    echo -e "${CB_RED}❌ Failed to pull updated images for: ${project}${C_RESET}"
    return 1
  fi

  echo
  echo -e "${CB_BLUE}🔄 Recreating updated project...${C_RESET}"

  if ! docker compose "${up_compose_args[@]}" up -d; then
    [ -n "$override_file" ] && rm -f "$override_file"
    echo -e "${CB_RED}❌ Failed to recreate Docker Compose project: ${project}${C_RESET}"
    return 1
  fi

  [ -n "$override_file" ] && rm -f "$override_file"

  echo
  echo "⏳ Waiting for recovery..."

  local failure_reason
  if __docker_reboot_wait_for_project "$compose_file" failure_reason; then
    if [[ "$channel" == "current" ]]; then
      echo -e "${CB_GREEN}✅ Project updated: ${project}${C_RESET}"
    else
      echo -e "${CB_GREEN}✅ Project updated using '${channel}' channel: ${project}${C_RESET}"
      echo -e "${C_DIM}The original Compose file was not modified.${C_RESET}"
    fi
    return 0
  fi

  echo -e "${CB_YELLOW}⚠️  Project did not become healthy after update: ${project} (${failure_reason})${C_RESET}"
  return 1
}

#######################################
# Docker: Shared engine behind docker-reboot-all/docker-stop-all/
# docker-start-all -- discovers Compose projects, applies -x/
# DOCKER_BLOCKLIST exclusions, and queues one background job per
# project running the given per-project command. A container excluded
# via -x or DOCKER_BLOCKLIST takes its entire project out of the run,
# since a Compose project can't be partially acted on. Containers not
# managed by Compose are reported and skipped, since there's no project
# to act on them as part of.
# Arguments:
#   $1 - Per-project command to run (docker-reboot / docker-group-stop /
#        docker-group-start)
#   $2 - Container scan mode: "running" (docker ps) or "all" (docker ps
#        -a) -- "all" is what lets docker-start-all find a project with
#        no currently-running containers at all
#   $3 - Manual excludes, comma-separated (may be empty)
#   $4 - "true"/"false" -- pass --verbose to the per-project command
#   $5 - Job name/log filename prefix (e.g. "docker-reboot")
#   $6 - Action verb for the queueing message (e.g. "restart")
# Globals:
#   DOCKER_BLOCKLIST, LOG_DIR
#######################################
__docker_queue_all_projects() {
  local per_project_cmd="$1" scan_mode="$2" manual_excludes="$3" verbose="$4" job_prefix="$5" action_verb="$6"

  local full_excludes="${DOCKER_BLOCKLIST:-}"
  [ -n "$manual_excludes" ] && full_excludes="${full_excludes:+${full_excludes},}${manual_excludes}"

  local exclude_pattern=""
  [ -n "$full_excludes" ] && exclude_pattern=$(echo "$full_excludes" | sed 's/,/|/g; s/ //g')

  local containers
  if [ "$scan_mode" = "all" ]; then
    containers=$(docker ps -a --format "{{.Names}}")
  else
    containers=$(docker ps --format "{{.Names}}")
  fi

  if [ -z "$containers" ]; then
    mt-log WARN "No Docker containers found."
    return 0
  fi

  local -A project_seen=() project_excluded=()
  local project_order=()

  local container project compose_file

  while read -r container; do
    [ -z "$container" ] && continue

    if ! __docker_reboot_compose_metadata "$container" project compose_file; then
      echo -e "${CB_YELLOW}⚠️  Skipping non-Compose container: ${container}${C_RESET}"
      continue
    fi

    if [ -n "$exclude_pattern" ] && [[ "$container" =~ ^(${exclude_pattern})$ ]]; then
      project_excluded["$project"]=1
      continue
    fi

    if [ -z "${project_seen[$project]:-}" ]; then
      project_seen["$project"]=1
      project_order+=("$project")
    fi
  done <<< "$containers"

  if [ "${#project_order[@]}" -eq 0 ]; then
    mt-log WARN "No Compose projects found."
    return 0
  fi

  echo -e "${CB_BLUE}🚀 Queueing Docker Compose projects for parallel ${action_verb}...${C_RESET}"

  local queued=0 skipped=0
  local timestamp
  timestamp=$(date +%Y%m%d-%H%M%S)

  for project in "${project_order[@]}"; do

    if [ -n "${project_excluded[$project]:-}" ]; then
      echo -e "${CB_YELLOW}⚠️  Skipping project: ${project} (excluded)${C_RESET}"
      ((skipped++))
      continue
    fi

    local verbose_arg=""
    [ "$verbose" = true ] && verbose_arg=" --verbose"

    local log_file="${LOG_DIR}/${job_prefix}_${project}_${timestamp}.log"
    local cmd_string="${per_project_cmd} '${project}'${verbose_arg}"

    __mt_bg_run "${job_prefix}: ${project}" "$log_file" "$cmd_string"

    ((queued++))
  done

  echo
  echo -e "${CB_GREEN}✅ ${queued} job(s) queued.${C_RESET}"

  if [ "$skipped" -gt 0 ]; then
    echo -e "${CB_YELLOW}⚠️  ${skipped} project(s) skipped due to exclusions.${C_RESET}"
  fi

  echo -e "${C_DIM}Run 'mt-jobs' to monitor progress.${C_RESET}"
}

#######################################
# Docker: Recreate every running Docker Compose project on this host --
# a full 'down' then 'up -d' per project rather than a naive per-
# container 'docker restart', so shared networks/volumes and startup
# ordering within a project are respected.
# Usage: docker-reboot-all [-x container1,container2]
# Options:
#   -x <names>  Comma-separated list of container names to exclude, in
#               addition to the permanent DOCKER_BLOCKLIST
# Globals:
#   DOCKER_BLOCKLIST
#######################################
docker-reboot-all() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  __docker_ensure_running || return 1

  local manual_excludes=""
  local verbose=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -x)
        if [[ -z "$2" ]]; then
          echo -e "${CB_RED}❌ -x requires a comma-separated exclusion list.${C_RESET}"
          return 1
        fi
        manual_excludes="$2"
        shift 2 || shift
        ;;
      --verbose | -v)
        verbose=true
        shift
        ;;
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      *)
        echo "Usage: docker-reboot-all [-x container1,container2] [--verbose]" 1>&2
        return 1
        ;;
    esac
  done

  __docker_queue_all_projects "docker-reboot" "running" "$manual_excludes" "$verbose" "docker-reboot" "restart"
}

#######################################
# Docker: Stop every running Docker Compose project on this host in
# place ('docker compose stop' per project) -- see docker-group-stop
# for the single-project version this queues.
# Usage: docker-stop-all [-x container1,container2]
# Options:
#   -x <names>  Comma-separated list of container names to exclude, in
#               addition to the permanent DOCKER_BLOCKLIST
# Globals:
#   DOCKER_BLOCKLIST
#######################################
docker-stop-all() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  __docker_ensure_running || return 1

  local manual_excludes=""
  local verbose=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -x)
        if [[ -z "$2" ]]; then
          echo -e "${CB_RED}❌ -x requires a comma-separated exclusion list.${C_RESET}"
          return 1
        fi
        manual_excludes="$2"
        shift 2 || shift
        ;;
      --verbose | -v)
        verbose=true
        shift
        ;;
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      *)
        echo "Usage: docker-stop-all [-x container1,container2] [--verbose]" 1>&2
        return 1
        ;;
    esac
  done

  __docker_queue_all_projects "docker-group-stop" "running" "$manual_excludes" "$verbose" "docker-stop" "stop"
}

#######################################
# Docker: Start every known Docker Compose project on this host,
# whether currently stopped or already running ('docker compose up -d'
# per project) -- see docker-group-start for the single-project version
# this queues. Scans every known container (docker ps -a), not just
# running ones, since a project that's entirely stopped is the main
# case this exists for.
# Usage: docker-start-all [-x container1,container2]
# Options:
#   -x <names>  Comma-separated list of container names to exclude, in
#               addition to the permanent DOCKER_BLOCKLIST
# Globals:
#   DOCKER_BLOCKLIST
#######################################
docker-start-all() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  __docker_ensure_running || return 1

  local manual_excludes=""
  local verbose=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -x)
        if [[ -z "$2" ]]; then
          echo -e "${CB_RED}❌ -x requires a comma-separated exclusion list.${C_RESET}"
          return 1
        fi
        manual_excludes="$2"
        shift 2 || shift
        ;;
      --verbose | -v)
        verbose=true
        shift
        ;;
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      *)
        echo "Usage: docker-start-all [-x container1,container2] [--verbose]" 1>&2
        return 1
        ;;
    esac
  done

  __docker_queue_all_projects "docker-group-start" "all" "$manual_excludes" "$verbose" "docker-start" "start"
}

#######################################
# Docker: List containers in a clean table format
# Usage: docker-ls [-j|--json] [-a|--all]
# Options:
#   -j, --json   Print containers as a JSON array (docker ps's own
#                per-container fields) instead of the table
#   -a, --all    Include stopped/exited containers, not just running ones
#######################################
docker-ls() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  __docker_ensure_running || return 1

  local json=false all_flag=()
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      -j | --json) json=true ;;
      -a | --all) all_flag=(-a) ;;
      *)
        echo "Usage: docker-ls [-j|--json] [-a|--all]" 1>&2
        return 1
        ;;
    esac
    shift
  done

  if $json; then
    docker ps "${all_flag[@]}" --format '{{json .}}' | jq -s .
    return
  fi
  docker ps "${all_flag[@]}" --format "table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}"
}

DOCKER_MOUNTS_SUSPECT_FSTYPES=(tmpfs)
DOCKER_MOUNTS_JQ="$HOME/.bash.d/lib/jq/docker_bind_mounts.jq"
DOCKER_MOUNTS_AWK="$HOME/.bash.d/lib/awk/docker_mount_fstype.awk"
DOCKER_MOUNTS_USAGE="Usage: docker-mounts [-a|--all] [-j|--json] [container...]"
DOCKER_MOUNTS_NO_PROJECT="-"
DOCKER_MOUNTS_NO_ENTRY="-"
DOCKER_MOUNTS_HOST_OS="Linux"
DOCKER_MOUNTS_SEPARATOR="--docker-mounts-resolved--"
# Run in the container: the mounts, a separator, then each argument's real path
DOCKER_MOUNTS_SCRIPT='cat /proc/self/mounts; echo "$0"; for d do readlink -f -- "$d" 2>/dev/null || printf "%s\n" "$d"; done'

#######################################
# Docker: Whether a bind mount's source is itself on the given filesystem type
# on this host, which makes that type inside the container expected (e.g. a
# socket under /run). Only on Linux and only for a source that exists here.
# Arguments:
#   $1 - Source path, $2 - Filesystem type seen in the container
# Returns:
#   0 if the source is on that type on this host, 1 otherwise
#######################################
__docker_mounts_source_on_host_fstype() {
  local source="$1" fstype="$2"
  [ "$(uname -s)" = "$DOCKER_MOUNTS_HOST_OS" ] && [ -e "$source" ] || return 1
  [ "$(stat -f -c %T -- "$source" 2> /dev/null)" = "$fstype" ]
}

#######################################
# Docker: Check one container's bind mounts against what it really sees
# Arguments:
#   $1 - Container name or ID
# Returns:
#   0 on success, 1 if the container cannot be inspected
# Outputs:
#   "container<TAB>destination<TAB>source<TAB>fstype<TAB>flag<TAB>project" rows;
#   a warning on stderr when the mounts could not be read
#######################################
__docker_mounts_check() {
  local container="$1" inspect_json rows mounts resolved name suspect line_project line_dest line_source
  local -a project=() dest=() source=() fstype=() real=()
  inspect_json=$(docker inspect "$container" 2> /dev/null) || return 1
  name=$(jq -r '.[0].Name | ltrimstr("/")' <<< "$inspect_json") || return 1
  rows=$(jq -r -f "$DOCKER_MOUNTS_JQ" <<< "$inspect_json") || return 1
  [ -n "$rows" ] || return 0

  local line index=0 flag
  while IFS=$'\t' read -r line_project line_dest line_source; do
    project+=("$line_project")
    dest+=("$line_dest")
    source+=("$line_source")
  done <<< "$rows"

  local output separator_line="${DOCKER_MOUNTS_SEPARATOR}" resolved_ok=true
  if output=$(docker exec "$container" sh -c "$DOCKER_MOUNTS_SCRIPT" "$DOCKER_MOUNTS_SEPARATOR" "${dest[@]}" 2> /dev/null) &&
    [[ "$output" == *$'\n'"${separator_line}"$'\n'* ]]; then
    mounts="${output%%$'\n'"${separator_line}"$'\n'*}"
    resolved="${output#*$'\n'"${separator_line}"$'\n'}"
    mapfile -t real <<< "$resolved"
    [ "${#real[@]}" -eq "${#dest[@]}" ] || real=("${dest[@]}")
  elif mounts=$(docker exec "$container" cat /proc/self/mounts 2> /dev/null); then
    # No sh in the image: destinations cannot be resolved
    real=("${dest[@]}")
    resolved_ok=false
  else
    mounts=""
    real=()
  fi
  if [ "${#real[@]}" -gt 0 ]; then
    mapfile -t fstype < <(MOUNT_DESTS="$(printf '%s\n' "${real[@]}")" awk -f "$DOCKER_MOUNTS_AWK" <<< "$mounts")
    if ! $resolved_ok && [[ " ${fstype[*]} " == *" ${DOCKER_MOUNTS_NO_ENTRY} "* ]]; then
      echo -e "${CB_YELLOW}⚠️  ${name} has no shell, so a MISSING destination may be behind a symlink (e.g. /var/run).${C_RESET}" >&2
    fi
  else
    echo -e "${CB_YELLOW}⚠️  Could not read the mounts inside ${name}; its bind mounts are unchecked.${C_RESET}" >&2
    fstype=()
  fi

  for index in "${!dest[@]}"; do
    flag="ok"
    if [ "${#fstype[@]}" -eq 0 ]; then
      flag="UNCHECKED"
      line="-"
    else
      line="${fstype[$index]}"
      [ "$line" = "$DOCKER_MOUNTS_NO_ENTRY" ] && flag="MISSING"
      for suspect in "${DOCKER_MOUNTS_SUSPECT_FSTYPES[@]}"; do
        [ "$line" = "$suspect" ] && flag="TMPFS"
      done
      [ "$flag" = "TMPFS" ] && __docker_mounts_source_on_host_fstype "${source[$index]}" "$line" && flag="ok"
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "${dest[$index]}" "${source[$index]}" "$line" "$flag" "${project[$index]}"
  done
}

#######################################
# Docker: Find bind mounts that are not what they should be. After a Docker
# Desktop restart a bind mount from a Windows drive can come up as tmpfs
# while 'docker inspect' still says bind, so each container is asked what it
# sees in /proc/self/mounts (one 'docker exec' per container, which needs
# 'sh' and 'cat' in the image; destinations are matched by their real path,
# as /var/run is usually a symlink to /run. Without 'sh' a second exec reads
# the mounts alone and a MISSING flag may be a symlink). Flags: TMPFS (a filesystem listed in
# DOCKER_MOUNTS_SUSPECT_FSTYPES, unless on Linux the source is on that same
# filesystem on this host, as /run/docker.sock is), MISSING (no mount entry for the destination),
# UNCHECKED (the mounts could not be read), ok. With no container, every
# running container is checked.
# Usage: docker-mounts [-a|--all] [-j|--json] [container...]
# Options:
#   -a, --all    Print every bind mount, not only the flagged ones
#   -j, --json   Print an array of objects instead of rows
#   -h, --help   Show this help menu
# Arguments:
#   container    Container name or ID (default: all running containers)
# Returns:
#   0 when every container was checked (with or without findings), 1 on bad
#   usage, an unknown container, or a Docker daemon that is not running
# Outputs:
#   "container<TAB>destination<TAB>source<TAB>fstype<TAB>flag" rows. A summary,
#   and for TMPFS or MISSING mounts in a Compose project a hint to recreate
#   them with docker-reboot, go to stderr
# Globals:
#   DOCKER_MOUNTS_SUSPECT_FSTYPES (default: tmpfs)
#######################################
docker-mounts() {
  local show_all=false json=false
  local -a targets=()
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      -h | --help)
        mt-help "${FUNCNAME[0]}"
        return 0
        ;;
      -a | --all) show_all=true ;;
      -j | --json) json=true ;;
      -*)
        echo "$DOCKER_MOUNTS_USAGE" >&2
        return 1
        ;;
      *) targets+=("$1") ;;
    esac
    shift
  done
  __docker_ensure_running || return 1

  local container
  if [ "${#targets[@]}" -eq 0 ]; then
    mapfile -t targets < <(docker ps --format '{{.Names}}')
  else
    for container in "${targets[@]}"; do
      docker inspect "$container" > /dev/null 2>&1 || {
        echo -e "${CB_RED}❌ No such container: ${container}${C_RESET}" >&2
        return 1
      }
    done
  fi

  local all_rows="" rows total=0 flagged=0
  for container in "${targets[@]}"; do
    rows=$(__docker_mounts_check "$container") || {
      echo -e "${CB_RED}❌ Could not read the mounts of ${container}.${C_RESET}" >&2
      return 1
    }
    [ -n "$rows" ] && all_rows+="${rows}"$'\n'
  done

  local name dest source fstype flag project
  local -a hinted=() shown=()
  while IFS=$'\t' read -r name dest source fstype flag project; do
    [ -n "$name" ] || continue
    total=$((total + 1))
    if [ "$flag" != "ok" ]; then
      flagged=$((flagged + 1))
      # Recreating helps a mount that came up wrong, not one that was not read
      if [ "$flag" != "UNCHECKED" ] && [ "$project" != "$DOCKER_MOUNTS_NO_PROJECT" ] &&
        [[ " ${hinted[*]} " != *" ${project} "* ]]; then
        hinted+=("$project")
      fi
    fi
    if $show_all || [ "$flag" != "ok" ]; then
      shown+=("$(printf '%s\t%s\t%s\t%s\t%s' "$name" "$dest" "$source" "$fstype" "$flag")")
    fi
  done <<< "$all_rows"

  if $json; then
    printf '%s\n' "${shown[@]}" | jq -R -s 'split("\n") | map(select(. != "") | split("\t")
      | {container: .[0], destination: .[1], source: .[2], fstype: .[3], flag: .[4]})'
  elif [ "${#shown[@]}" -gt 0 ]; then
    printf '%s\n' "${shown[@]}" | __mt_strip_control_chars
  fi
  for project in "${hinted[@]}"; do
    printf '%b💡 %s: recreate with docker-reboot %s once the drive is available.%b\n' \
      "$CB_YELLOW" "$project" "$project" "$C_RESET" >&2
  done
  echo "${flagged} of ${total} bind mounts flagged across ${#targets[@]} containers" >&2
  return 0
}

#######################################
# Docker: Diagnose an unhealthy container -- its health status and failing
# streak, the healthcheck's configured interval/timeout/retries, the
# recent probe log (exit code, duration, output) with slow probes flagged,
# and optionally the healthcheck command run once and timed. With no
# container, every currently unhealthy container is diagnosed.
# Usage: docker-health [-n <count>] [-t|--time] [-j|--json] [container]
# Options:
#   -n, --lines <count>  Number of recent probes to show
#                        (default: $DOCKER_HEALTH_LOG_ENTRIES or 5)
#   -t, --time           Run the container's healthcheck command via
#                        'docker exec' and time it against the timeout
#   -j, --json           Print the diagnosis as JSON (an array, one object
#                        per container) instead of the report
# Arguments:
#   container            Container name or ID (default: all unhealthy ones)
# Globals:
#   DOCKER_HEALTH_LOG_ENTRIES, DOCKER_HEALTH_WARN_RATIO
# Returns:
#   0 on success, 1 on bad arguments or an unknown container
#######################################
docker-health() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  __docker_ensure_running || return 1

  local max_probes="${DOCKER_HEALTH_LOG_ENTRIES:-5}" time_probe=false json=false target=""
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      -n | --lines)
        max_probes="$2"
        shift 2 || shift
        ;;
      -t | --time)
        time_probe=true
        shift
        ;;
      -j | --json)
        json=true
        shift
        ;;
      -*)
        echo "Usage: docker-health [-n <count>] [-t|--time] [-j|--json] [container]" >&2
        return 1
        ;;
      *)
        target="$1"
        shift
        ;;
    esac
  done
  if ! [[ "$max_probes" =~ ^[0-9]+$ ]] || [ "$max_probes" -eq 0 ]; then
    echo -e "${CB_RED}❌ --lines must be a positive integer.${C_RESET}" >&2
    return 1
  fi

  local containers=()
  if [ -n "$target" ]; then
    containers=("$target")
  else
    mapfile -t containers < <(docker ps --filter health=unhealthy --format '{{.Names}}')
    if [ "${#containers[@]}" -eq 0 ]; then
      $json && echo "[]" || echo -e "${CB_GREEN}✅ No unhealthy containers.${C_RESET}"
      return 0
    fi
  fi

  local jq_filter="$HOME/.bash.d/lib/jq/docker_health.jq"
  local default_timeout_sec=30 warn_ratio="${DOCKER_HEALTH_WARN_RATIO:-0.8}"
  local container inspect_json report
  local reports=()
  for container in "${containers[@]}"; do
    if ! inspect_json=$(docker inspect "$container" 2> /dev/null); then
      echo -e "${CB_RED}❌ No such container: ${container}${C_RESET}" >&2
      return 1
    fi
    report=$(jq -c --argjson default_timeout_sec "$default_timeout_sec" --argjson warn_ratio "$warn_ratio" --argjson max_probes "$max_probes" -f "$jq_filter" <<< "$inspect_json") || {
      echo -e "${CB_RED}❌ Could not parse the health data of ${container}.${C_RESET}" >&2
      return 1
    }
    if $json; then
      reports+=("$report")
    else
      __docker_health_print_report "$report"
      $time_probe && __docker_health_time_probe "$container" "$report"
    fi
  done
  $json && printf '%s\n' "${reports[@]}" | jq -s .
  return 0
}

#######################################
# Docker: Print one container's health diagnosis (a docker_health.jq
# object) as a colourised report; helper for docker-health.
# Arguments:
#   $1 - Diagnosis JSON for one container
#######################################
__docker_health_print_report() {
  local report="$1"
  if [ "$(jq -r '.has_healthcheck' <<< "$report")" != "true" ]; then
    echo -e "${CB_YELLOW}⚠️  $(jq -r '.name' <<< "$report") has no healthcheck configured.${C_RESET}"
    return 0
  fi

  local status_color="${CB_GREEN}" status
  status=$(jq -r '.status' <<< "$report")
  [ "$status" != "healthy" ] && status_color="${CB_RED}"

  echo -e "\n${CB_BLUE}🩺 $(jq -r '.name' <<< "$report")${C_RESET}"
  echo -e "  Status         : ${status_color}${status}${C_RESET} (failing streak: $(jq -r '.failing_streak' <<< "$report"))"
  jq -r '.config | "  Test           : \(.test | join(" "))", "  Interval       : \(.interval_sec)s (0 = default)", "  Timeout        : \(.timeout_sec)s", "  Retries        : \(.retries) (0 = default)", "  Start period   : \(.start_period_sec)s"' <<< "$report"

  echo -e "  ${CB_CYAN}Recent probes (oldest first):${C_RESET}"
  jq -r '.probes[] | "  \(if .exit_code == 0 then "✅" else "❌" end) \(.start) exit=\(.exit_code) took \(.duration_sec)s\(if .near_timeout then "  ⚠️  near timeout" else "" end)\(if .output != "" then "\n       " + (.output | gsub("\n"; "\n       ")) else "" end)"' <<< "$report"

  if [ "$(jq -r '[.probes[] | select(.near_timeout)] | length > 0' <<< "$report")" = "true" ]; then
    echo -e "  ${CB_YELLOW}💡 Probes are taking close to the ${CB_CYAN}$(jq -r '.config.timeout_sec' <<< "$report")s${CB_YELLOW} timeout -- raise the healthcheck timeout or fix the slow endpoint.${C_RESET}"
  fi
}

#######################################
# Docker: Run a container's healthcheck command once via 'docker exec' and
# report its exit code and wall time against the configured timeout;
# helper for docker-health --time.
# Arguments:
#   $1 - Container name or ID
#   $2 - Diagnosis JSON for that container
#######################################
__docker_health_time_probe() {
  local container="$1" report="$2"
  local kind test_args=()
  kind=$(jq -r '.config.test[0] // "NONE"' <<< "$report")

  case "$kind" in
    CMD) mapfile -t test_args < <(jq -r '.config.test[1:][]' <<< "$report") ;;
    CMD-SHELL) test_args=(sh -c "$(jq -r '.config.test[1]' <<< "$report")") ;;
    *)
      echo -e "  ${CB_YELLOW}⚠️  Cannot time this healthcheck (test type: ${kind}).${C_RESET}"
      return 0
      ;;
  esac

  local timeout_sec started_us elapsed_us exit_code
  timeout_sec=$(jq -r '.config.timeout_sec' <<< "$report")
  echo -e "  ${CB_CYAN}⏱️  Timing the healthcheck command...${C_RESET}"
  started_us=${EPOCHREALTIME/./}
  __mt_run_with_timeout "$((${timeout_sec%.*} * 3))" docker exec "$container" "${test_args[@]}" > /dev/null 2>&1
  exit_code=$?
  elapsed_us=$((${EPOCHREALTIME/./} - started_us))

  local elapsed_disp
  elapsed_disp=$(awk -v us="$elapsed_us" 'BEGIN { printf "%.2f", us / 1000000 }')
  local color="${CB_GREEN}"
  [ "$exit_code" -ne 0 ] && color="${CB_RED}"
  echo -e "  ${color}exit=${exit_code}${C_RESET} in ${elapsed_disp}s (timeout ${timeout_sec}s)"
}

#######################################
# Docker: List each Compose service's container_name, restart policy,
# and whether it declares a healthcheck at all -- a quick inventory
# before deciding what needs an external monitor (Uptime Kuma,
# Prometheus, ...) versus what already self-reports via Docker's own
# health status. Reads the Compose file's YAML directly (not 'docker
# compose config'), so it works without a running project.
# Usage: docker-compose-inspect [-f <compose-file>]
# Options:
#   -f, --file <path>   Compose file to inspect (default: ./docker-compose.yml)
#######################################
docker-compose-inspect() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local compose_file="./docker-compose.yml"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -f | --file)
        compose_file="$2"
        shift 2 || shift
        ;;
      *)
        echo "Usage: docker-compose-inspect [-f <compose-file>]" >&2
        return 1
        ;;
    esac
  done

  if ! command -v yq > /dev/null 2>&1; then
    echo -e "${CB_RED}❌ yq is required by docker-compose-inspect but was not found.${C_RESET}"
    return 1
  fi

  if [ ! -f "$compose_file" ]; then
    echo -e "${CB_RED}❌ Compose file not found: $compose_file${C_RESET}"
    return 1
  fi

  printf "${CB_BLUE}%-20s %-20s %-16s %-12s${C_RESET}\n" "SERVICE" "CONTAINER_NAME" "RESTART" "HEALTHCHECK"
  echo "-----------------------------------------------------------------"

  local service container restart has_health health_disp
  while IFS='|' read -r service container restart has_health; do
    [ -z "$service" ] && continue
    health_disp="none"
    [ "$has_health" = "true" ] && health_disp="yes"
    printf "%-20s %-20s %-16s %-12s\n" "$service" "$container" "$restart" "$health_disp"
  done < <(yq -r '.services | to_entries[] | "\(.key)|\(.value.container_name // .key)|\(.value.restart // "no")|\((.value.healthcheck != null))"' "$compose_file")
}

#######################################
# Docker: Interactive fuzzy-finder to exec into a running container
# Usage: docker-shell
#######################################
docker-shell() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  __docker_ensure_running || return 1

  local target
  target=$(docker ps --format "{{.Names}}" | fzf --prompt="🐳 Select Container > " --height=~10 --layout=reverse --border)

  if [ -z "$target" ]; then
    echo -e "${CB_YELLOW}⚠️  Selection cancelled.${C_RESET}"
    return 0
  fi

  echo -e "${CB_GREEN}🚀 Entering sandbox for: ${target}...${C_RESET}"
  # Try bash first, fallback to standard sh if bash isn't installed in the container
  docker exec -it "$target" /bin/bash || docker exec -it "$target" /bin/sh
}

#######################################
# Docker: Stop a running container
# Arguments:
#   $1 - Container name or ID
#######################################
__docker_container_stop() {
  local target="$1"
  echo -e "${CB_YELLOW}🛑 Stopping ${target}...${C_RESET}"
  if docker stop "$target" > /dev/null; then
    echo -e "${CB_GREEN}✅ Stopped: ${target}${C_RESET}"
  else
    echo -e "${CB_RED}❌ Failed to stop: ${target}${C_RESET}"
  fi
}

#######################################
# Docker: Start a stopped container
# Arguments:
#   $1 - Container name or ID
#######################################
__docker_container_start() {
  local target="$1"
  echo -e "${CB_BLUE}🚀 Starting ${target}...${C_RESET}"
  if docker start "$target" > /dev/null; then
    echo -e "${CB_GREEN}✅ Started: ${target}${C_RESET}"
  else
    echo -e "${CB_RED}❌ Failed to start: ${target}${C_RESET}"
  fi
}

#######################################
# Docker: Restart a single container in place via 'docker restart' --
# a lightweight, container-level bounce, distinct from docker-reboot's
# Compose-level down/up of an entire project.
# Arguments:
#   $1 - Container name or ID
#######################################
__docker_container_restart() {
  local target="$1"
  echo -e "${CB_BLUE}🔄 Restarting ${target}...${C_RESET}"
  if docker restart "$target" > /dev/null; then
    echo -e "${CB_GREEN}✅ Restarted: ${target}${C_RESET}"
  else
    echo -e "${CB_RED}❌ Failed to restart: ${target}${C_RESET}"
  fi
}

#######################################
# Docker: Exec an interactive shell into a container, falling back to
# sh if bash isn't installed
# Arguments:
#   $1 - Container name or ID
#######################################
__docker_container_shell() {
  local target="$1"
  echo -e "${CB_GREEN}🚀 Entering shell for: ${target}...${C_RESET}"
  docker exec -it "$target" /bin/bash || docker exec -it "$target" /bin/sh
}

#######################################
# Docker: Follow a single container's logs until interrupted
# Arguments:
#   $1 - Container name or ID
#######################################
__docker_container_logs() {
  local target="$1"
  echo -e "${C_DIM}(Press Ctrl+C to stop)${C_RESET}\n"
  docker logs -f --tail 100 "$target"
}

#######################################
# Docker: Show a live, single-sample resource usage snapshot for a
# container -- CPU, memory, network and block I/O
# Arguments:
#   $1 - Container name or ID
#######################################
__docker_container_stats() {
  local target="$1"
  docker stats --no-stream "$target"
}

#######################################
# Docker: Page through the full 'docker inspect' output for a container
# Arguments:
#   $1 - Container name or ID
#######################################
__docker_container_inspect() {
  local target="$1"
  docker inspect "$target" | less
}

#######################################
# Docker: Permanently remove a container after confirmation
# (force-removes if it's still running)
# Arguments:
#   $1 - Container name or ID
#######################################
__docker_container_remove() {
  local target="$1"
  echo -e "${CB_RED}⚠️  This will permanently remove container: ${target}${C_RESET}"
  local reply
  read -r -p "Proceed? [y/N] " -n 1 reply < /dev/tty
  echo
  if [[ ! "$reply" =~ ^[Yy]$ ]]; then
    echo -e "${CB_YELLOW}🛑 Aborted.${C_RESET}"
    return 0
  fi
  if docker rm -f "$target" > /dev/null; then
    echo -e "${CB_GREEN}✅ Removed: ${target}${C_RESET}"
  else
    echo -e "${CB_RED}❌ Failed to remove: ${target}${C_RESET}"
  fi
}

#######################################
# Docker: Interactive container management console -- fzf-pick any
# container (running or stopped), then choose an action to run against
# it (logs, shell, stop/start/restart, stats, inspect, remove). The
# action list adapts to the container's current state (e.g. Start only
# appears for a stopped container), and the console loops back to the
# container list after each action until backed out.
# Usage: docker-containers
#######################################
docker-containers() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  __docker_ensure_running || return 1

  while true; do
    local picked
    picked=$(docker ps -a --format "{{.Names}}\t{{.Image}}\t{{.Status}}" |
      fzf --delimiter=$'\t' --with-nth=1,2,3 --prompt="🐳 Select Container > " --height=~15 --layout=reverse --border)

    [ -z "$picked" ] && return 0

    local target status running
    target=$(cut -f1 <<< "$picked")
    status=$(cut -f3 <<< "$picked")
    running=false
    [[ "$status" == Up* ]] && running=true

    local -a labels=() commands=()
    labels+=("Show Logs (follow)")
    commands+=("__docker_container_logs")

    if $running; then
      labels+=("Shell Into Container")
      commands+=("__docker_container_shell")
      labels+=("Show Live Stats")
      commands+=("__docker_container_stats")
      labels+=("Restart")
      commands+=("__docker_container_restart")
      labels+=("Stop")
      commands+=("__docker_container_stop")
    else
      labels+=("Start")
      commands+=("__docker_container_start")
    fi

    labels+=("Inspect (full details)")
    commands+=("__docker_container_inspect")
    labels+=("⚠️  Remove Container")
    commands+=("__docker_container_remove")

    local -a options=("${labels[@]}" "⬅  Back to Container List")
    local choice
    choice=$(printf '%s\n' "${options[@]}" | fzf --prompt="🐳 ${target} (${status}) > " --height=~15 --layout=reverse --border)

    [ -z "$choice" ] && continue
    [ "$choice" = "⬅  Back to Container List" ] && continue

    local i
    for i in "${!labels[@]}"; do
      if [ "${labels[$i]}" = "$choice" ]; then
        "${commands[$i]}" "$target"
        echo -e "\n${C_DIM}Press Enter to continue...${C_RESET}"
        read -r < /dev/tty
        break
      fi
    done
  done
}

#######################################
# Docker: Aggressive cleanup of all unused containers, images, and volumes
# Usage: docker-nuke [--dry-run]
# Options:
#   --dry-run  Show what would be removed without actually deleting anything
#######################################
docker-nuke() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  __docker_ensure_running || return 1

  if [[ "$1" == "--dry-run" ]]; then
    echo "🔍 Simulating destruction of unused Docker resources..."
    docker system prune -a --volumes
    return 0
  fi

  echo -e "${CB_RED}⚠️  WARNING: This will destroy all stopped containers, unused networks, dangling images, and unused volumes.${C_RESET}"
  read -r -p "Are you sure you want to proceed? [y/N] " -n 1 < /dev/tty || REPLY="n"
  echo

  if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    echo -e "${CB_YELLOW}🛑 Aborted.${C_RESET}"
    return 0
  fi

  echo "💥 Nuking unused Docker resources..."
  docker system prune -a --volumes -f
  mt-log SUCCESS "Docker environment sanitized."
}

#######################################
# Docker: Spin up a temporary, throwaway container sandbox
# Usage: docker-sandbox [image]
# Arguments:
#   $1 - Target image (default: debian)
#######################################
docker-sandbox() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  __docker_ensure_running || return 1

  local image="${1:-debian}"
  echo -e "${CB_BLUE}🚀 Launching temporary ${image} sandbox...${C_RESET}"
  docker run --rm -it "$image" /bin/bash || docker run --rm -it "$image" /bin/sh
}

#######################################
# Docker: Kill every backgrounded 'docker logs' stream started by
# docker-tail and clear its interrupt trap
# Globals (read):
#   pids
#######################################
__docker_tail_cleanup() {
  echo -e "\n${CB_YELLOW}🛑 Stopping all log streams...${C_RESET}"
  kill "${pids[@]}" 2> /dev/null || true
}

#######################################
# Docker: Concurrently tail logs from multiple selected containers
# Usage: docker-tail
# Globals:
#   OS_FAMILY
#######################################
docker-tail() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi
  __docker_ensure_running || return 1

  local selected
  selected=$(docker ps --format "{{.Names}}" | fzf --multi --prompt="🐳 Select Containers (TAB to multi-select) > " --height=~15 --layout=reverse --border)

  if [ -z "$selected" ]; then
    echo -e "${CB_YELLOW}⚠️  No containers selected.${C_RESET}"
    return 0
  fi

  local flat_selected
  flat_selected=$(echo "$selected" | tr '\n' ' ')
  echo -e "${CB_GREEN}🚀 Tailing logs for: ${flat_selected}${C_RESET}"
  echo -e "${C_DIM}(Press Ctrl+C to stop)${C_RESET}\n"

  local colors=("$CB_CYAN" "$CB_GREEN" "$CB_YELLOW" "$CB_BLUE" "$CB_MAGENTA" "$CB_RED")
  local pids=()
  trap __docker_tail_cleanup SIGINT

  local sed_buf="-u"
  [ "$OS_FAMILY" = "macos" ] && sed_buf="-l"

  local i=0 container
  for container in $selected; do
    local color="${colors[$((i % ${#colors[@]}))]}"
    docker logs -f --tail 50 "$container" 2>&1 | sed "$sed_buf" "s/^/${color}[$container]${C_RESET} /" &
    pids+=($!)
    ((i++))
  done

  wait "${pids[@]}" 2> /dev/null || true
  trap - SIGINT
}
