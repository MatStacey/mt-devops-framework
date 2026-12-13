# shellcheck shell=bash
# ------------------------------------------
# LLM Context & Export Utilities
# ------------------------------------------
# ~/.bash.d/03-mytools/06-llm-exports.sh

#######################################
# LLM: Compute the next free versioned output filename for an export
# Globals (read/write, set by mt-export):
#   dest_dir, date_prefix, safe_dir_name, zip_out
#   out_ext, v_num, base_out_name (written)
#######################################
__mt_export_calc_output_name() {
  out_ext="txt"
  [ "$zip_out" = true ] && out_ext="zip"
  v_num=1
  while [[ -f "${dest_dir}/${date_prefix}_${safe_dir_name}_${v_num}.${out_ext}" ]]; do
    ((v_num++))
  done
  base_out_name="${date_prefix}_${safe_dir_name}_${v_num}"
}

#######################################
# LLM: Resolve the active export schema and build the filtered file list
# Globals (read, set by mt-export):
#   schemas_dir, schema_query, target_dir, user_exclude -- comma-separated
#   folder/file path segments (see mt-export's --exclude) matched anywhere
#   in a file's path, exclude_ext -- comma-separated file extensions (see
#   mt-export's --exclude-ext) matched only at the end of a file's name,
#   on top of whatever the schema's own exclude_patterns,
#   EXPORT_BLOCKLIST (filename-based secret patterns), and
#   EXPORT_IGNORE_DIRS (llm_exports.dir_ignore_glob -- vendored/build
#   directories excluded unconditionally, e.g. node_modules/.venv) already
#   filter out
# Globals (written):
#   schema_file, s_name, s_inc, s_exc, all_files, file_list
#######################################
__mt_export_build_file_lists() {
  if command -v python3 > /dev/null 2>&1; then
    schema_file=$(python3 "$HOME/.bash.d/lib/python/resolve_export_schema.py" "$schemas_dir" "$schema_query")
  fi

  if [ -z "$schema_file" ] || [ ! -f "$schema_file" ]; then
    schema_file="$schemas_dir/default.yaml"
  fi

  if command -v yq > /dev/null 2>&1; then
    s_name=$(yq -r '.name // "Code Export"' "$schema_file")
    s_inc=$(yq -r '.include_extensions // ".*"' "$schema_file")
    s_exc=$(yq -r '.exclude_patterns // ""' "$schema_file")
  fi

  find "$target_dir" -type f 2> /dev/null | sort > "$all_files"

  grep -E -vi "(${EXPORT_BLOCKLIST})" < "$all_files" |
    grep -E -i "\.(${s_inc})$" > "$file_list"

  local combined_exc="$s_exc"
  [ "$combined_exc" = "null" ] || [ "$combined_exc" = '""' ] && combined_exc=""

  # EXPORT_IGNORE_DIRS (llm_exports.dir_ignore_glob in config.yaml, e.g.
  # ".git|node_modules|.venv|.terraform|target") was documented and
  # exported by config_manager.py but never actually consumed here --
  # every real export silently included vendored/build directories in
  # full. Applied unconditionally, same as EXPORT_BLOCKLIST above, since
  # config.yaml already documents this as the framework's own default
  # ignore list, not an opt-in.
  if [ -n "$EXPORT_IGNORE_DIRS" ]; then
    local -a ignore_dirs=()
    IFS='|' read -ra ignore_dirs <<< "$EXPORT_IGNORE_DIRS"
    local dir_glob
    local -a ignore_patterns=()
    for dir_glob in "${ignore_dirs[@]}"; do
      [ -n "$dir_glob" ] && ignore_patterns+=("(^|/)${dir_glob//\*/.*}(/|$)")
    done
    if [ "${#ignore_patterns[@]}" -gt 0 ]; then
      local ignore_regex
      ignore_regex=$(
        IFS='|'
        echo "${ignore_patterns[*]}"
      )
      combined_exc="${combined_exc:+$combined_exc|}$ignore_regex"
    fi
  fi

  if [ -n "$user_exclude" ]; then
    local -a exclude_dirs=()
    IFS=',' read -ra exclude_dirs <<< "$user_exclude"
    local dir_name
    local -a exc_patterns=()
    for dir_name in "${exclude_dirs[@]}"; do
      [ -n "$dir_name" ] && exc_patterns+=("(^|/)${dir_name}(/|$)")
    done
    if [ "${#exc_patterns[@]}" -gt 0 ]; then
      local user_exc_regex
      user_exc_regex=$(
        IFS='|'
        echo "${exc_patterns[*]}"
      )
      combined_exc="${combined_exc:+$combined_exc|}$user_exc_regex"
    fi
  fi

  if [ -n "$combined_exc" ]; then
    grep -E -vi "(${combined_exc})" "$file_list" > "${file_list}.filtered"
    mv "${file_list}.filtered" "$file_list"
  fi

  if [ -n "$exclude_ext" ]; then
    local -a exts=()
    IFS=',' read -ra exts <<< "$exclude_ext"
    local ext
    local -a ext_patterns=()
    for ext in "${exts[@]}"; do
      ext="${ext#.}"
      [ -n "$ext" ] && ext_patterns+=("\\.${ext}\$")
    done
    if [ "${#ext_patterns[@]}" -gt 0 ]; then
      local ext_regex
      ext_regex=$(
        IFS='|'
        echo "${ext_patterns[*]}"
      )
      grep -E -vi "(${ext_regex})" "$file_list" > "${file_list}.filtered"
      mv "${file_list}.filtered" "$file_list"
    fi
  fi
}

#######################################
# LLM: Print the export plan summary (target, size estimate, extensions)
# Globals (read, set by mt-export):
#   file_list, target_dir, dest_dir, base_out_name, schema_query, s_name, out_ext
#######################################
__mt_export_print_plan() {
  local total_files
  total_files=$(wc -l < "$file_list")
  local total_bytes=0
  if [ "$total_files" -gt 0 ]; then
    total_bytes=$(tr < "$file_list" '\n' '\0' | xargs -0 wc -c 2> /dev/null | tail -n 1 | awk '{print $1}')
  fi
  [ -z "$total_bytes" ] && total_bytes=0
  local estimated_kb=$((total_bytes / 1024))

  local ext_list
  ext_list=$(awk -F. '{if (NF>1) print $NF}' "$file_list" | sort -u | tr '\n' ', ' | sed 's/, $//')
  [ -z "$ext_list" ] && ext_list="None/Unknown"

  echo -e "${CB_BLUE}==========================================================${C_RESET}"
  echo -e "${CB_CYAN} 📊 MT DevOps Export Plan${C_RESET}"
  echo -e "${CB_BLUE}==========================================================${C_RESET}"
  echo -e " ${CB_YELLOW}📁 Target Dir    :${C_RESET} $(realpath "$target_dir")"
  echo -e " ${CB_YELLOW}📤 Export Dir    :${C_RESET} $dest_dir"
  echo -e " ${CB_YELLOW}📄 Export File   :${C_RESET} ${base_out_name}.${out_ext}"
  echo -e " ${CB_YELLOW}📋 Schema Applied:${C_RESET} $schema_query ($s_name)"
  echo -e " ${CB_YELLOW}💾 Output Format :${C_RESET} ${out_ext^^}"
  echo -e " ${CB_YELLOW}📦 Est. Size     :${C_RESET} ~${estimated_kb} KB ${C_DIM}(Estimate based on file byte sum)${C_RESET}"
  echo -e " ${CB_YELLOW}📄 Total Files   :${C_RESET} $total_files"
  echo -e " ${CB_YELLOW}🗂️  Extensions   :${C_RESET} $ext_list"
  echo -e "${CB_BLUE}----------------------------------------------------------${C_RESET}"
}

#######################################
# LLM: Print the export plan as a single JSON object instead of the
# colorized summary -- headless equivalent of __mt_export_print_plan, for
# a caller (the VS Code extension's export wizard) that wants the same
# numbers without a terminal to render them in. Never writes the export
# itself; the caller re-invokes mt-export without -p/--plan once the
# user confirms.
# Globals (read, set by mt-export):
#   file_list, target_dir, dest_dir, base_out_name, schema_query, s_name, out_ext
#######################################
__mt_export_print_plan_json() {
  local total_files
  total_files=$(wc -l < "$file_list")
  local total_bytes=0
  if [ "$total_files" -gt 0 ]; then
    total_bytes=$(tr < "$file_list" '\n' '\0' | xargs -0 wc -c 2> /dev/null | tail -n 1 | awk '{print $1}')
  fi
  [ -z "$total_bytes" ] && total_bytes=0

  local extensions_json
  extensions_json=$(awk -F. '{if (NF>1) print $NF}' "$file_list" | sort -u | jq -R . | jq -s .)
  [ -z "$extensions_json" ] && extensions_json="[]"

  jq -n \
    --arg target_dir "$(realpath "$target_dir")" \
    --arg export_dir "$dest_dir" \
    --arg output_file "${base_out_name}.${out_ext}" \
    --arg schema "$schema_query" \
    --arg schema_name "$s_name" \
    --arg format "$out_ext" \
    --argjson total_files "$total_files" \
    --argjson total_bytes "$total_bytes" \
    --argjson extensions "$extensions_json" \
    '{status: "ok", target_dir: $target_dir, export_dir: $export_dir, output_file: $output_file, schema: $schema, schema_name: $schema_name, format: $format, total_files: $total_files, total_bytes: $total_bytes, extensions: $extensions}'
}

#######################################
# LLM: Print the included/excluded file lists side by side
# Globals (read, set by mt-export):
#   file_list, all_files
#######################################
__mt_export_print_inclusion_diff() {
  local excluded_files="/tmp/mt_export_excluded_${RANDOM}.txt"
  grep -v -F -x -f "$file_list" "$all_files" > "$excluded_files"

  echo -e "\n${CB_RED}The following files will be EXCLUDED (-):${C_RESET}"
  while IFS= read -r f; do [ -n "$f" ] && echo -e "  ${C_RED}- $f${C_RESET}"; done < "$excluded_files"

  echo -e "\n${CB_GREEN}The following files will be INCLUDED (+):${C_RESET}"
  while IFS= read -r f; do [ -n "$f" ] && echo -e "  ${C_GREEN}+ $f${C_RESET}"; done < "$file_list"
  rm -f "$excluded_files"
}

#######################################
# LLM: Run the interactive review/adjust menu loop for mt-export
# Usage: __mt_export_interactive_menu; then check $__mt_export_aborted
# Globals (read/write, set by mt-export):
#   file_list, all_files, tmp_file, zip_out, schema_query, schemas_dir,
#   verbose_mode, target_dir, user_exclude
# Globals (written):
#   __mt_export_aborted -- set to "true" if the user cancelled
#######################################
__mt_export_interactive_menu() {
  __mt_export_aborted=false
  while true; do
    __mt_export_print_plan
    echo -e "\n${CB_CYAN}Interactive Menu:${C_RESET}"
    echo "  1) Review & Remove Files (fzf multi-select)"
    echo "  2) Change Output Format (Toggle TXT/ZIP)"
    echo "  3) Change Schema"
    echo "  4) Exclude a Directory (path + subdirectories)"
    echo "  5) View Detailed Exclusions/Inclusions (-v)"
    echo "  6) Proceed with Export"
    echo "  7) Cancel"
    read -p "Select an option [1-7] > " -r < /dev/tty

    case "$REPLY" in
      1)
        local to_remove
        to_remove=$(fzf < "$file_list" -m --prompt="Select files to EXCLUDE (Tab to multi-select) > ")
        if [ -n "$to_remove" ]; then
          grep -v -F -x "$to_remove" "$file_list" > "${file_list}.tmp"
          mv "${file_list}.tmp" "$file_list"
          echo -e "${CB_GREEN}✅ Updated file list.${C_RESET}"
        fi
        ;;
      2)
        if [ "$zip_out" = true ]; then zip_out=false; else zip_out=true; fi
        __mt_export_calc_output_name
        echo -e "${CB_GREEN}✅ Format toggled.${C_RESET}"
        ;;
      3)
        local new_schema
        new_schema=$(find "$schemas_dir" -name "*.yaml" -exec basename {} .yaml \; | fzf --prompt="Select Schema > ")
        if [ -n "$new_schema" ]; then
          schema_query="$new_schema"
          __mt_export_build_file_lists
          echo -e "${CB_GREEN}✅ Schema updated to $schema_query.${C_RESET}"
        fi
        ;;
      4)
        local exclude_path
        read -r -p "Relative path to exclude (directory + all subdirectories, relative to ${target_dir}): " exclude_path < /dev/tty
        exclude_path="${exclude_path#./}"
        exclude_path="${exclude_path%/}"
        if [ -z "$exclude_path" ]; then
          echo -e "${CB_YELLOW}⚠️  No path given -- nothing excluded.${C_RESET}"
        else
          if [ ! -d "${target_dir}/${exclude_path}" ]; then
            echo -e "${CB_YELLOW}⚠️  '${target_dir}/${exclude_path}' doesn't exist -- excluding anyway in case it matches elsewhere.${C_RESET}"
          fi
          # Reuses mt-export's own --exclude mechanism (comma-separated,
          # each segment matched anywhere in a file's path) -- a
          # multi-segment relative path like "src/legacy" works the same
          # way a single folder name does, since '/' in the input is
          # just a literal character in the resulting regex.
          user_exclude="${user_exclude:+$user_exclude,}$exclude_path"
          __mt_export_build_file_lists
          echo -e "${CB_GREEN}✅ Excluded '$exclude_path' and its subdirectories.${C_RESET}"
        fi
        ;;
      5)
        verbose_mode=true
        __mt_export_print_plan
        __mt_export_print_inclusion_diff
        read -p "Press Enter to return to menu..." -r < /dev/tty
        verbose_mode=false
        ;;
      6) break ;;
      7 | *)
        echo -e "${CB_RED}🛑 Aborted.${C_RESET}"
        rm -f "$file_list" "$all_files" "$tmp_file"
        __mt_export_aborted=true
        return 0
        ;;
    esac
  done
}

#######################################
# LLM: Show the dry-run plan and prompt to proceed
# Usage: __mt_export_plan_mode; then check $__mt_export_aborted
# Globals (read, set by mt-export):
#   file_list, all_files, tmp_file, verbose_mode
# Globals (written):
#   __mt_export_aborted -- set to "true" if the user declined to proceed
#######################################
__mt_export_plan_mode() {
  __mt_export_aborted=false
  __mt_export_print_plan
  if [ "$verbose_mode" = true ]; then
    __mt_export_print_inclusion_diff
  else
    echo -e "\n${CB_CYAN}Included Directory Tree:${C_RESET}"
    awk -F'/' '{for(i=1;i<NF;i++){printf "  |   "} print "  |-- "$NF}' "$file_list" | head -n 50
    local total_files
    total_files=$(wc -l < "$file_list")
    if [ "$total_files" -gt 50 ]; then
      echo -e "${C_DIM}  ...and $((total_files - 50)) more files. Run with -v for full lists.${C_RESET}"
    fi
    echo -e "\n${C_DIM}Run with --plan --verbose to see exact file inclusion/exclusion lists.${C_RESET}"
  fi

  echo ""
  read -p "🚀 Proceed with export? [Y/n] " -n 1 -r < /dev/tty
  echo
  if [[ ! $REPLY =~ ^[Yy]$ && -n $REPLY ]]; then
    echo -e "${CB_RED}🛑 Aborted.${C_RESET}"
    rm -f "$file_list" "$all_files" "$tmp_file"
    __mt_export_aborted=true
  fi
}

#######################################
# LLM: Enforce file-count safety limits before running a full export
# Usage: __mt_export_check_file_count_guards; then check $? (1 = abort)
# Globals (read, set by mt-export):
#   file_list, all_files, target_dir, schema_query, plan_mode,
#   interactive_mode, json_mode -- a json_mode caller has no /dev/tty to
#   prompt on, so it skips the warn-threshold confirmation and proceeds
#   automatically (the GUI/script driving it is expected to have shown
#   its own plan and gotten explicit confirmation already); the hard
#   max_files killswitch below still applies unconditionally either way
# Returns:
#   0 to proceed, 1 if the export should be aborted
#######################################
__mt_export_check_file_count_guards() {
  local total_files
  total_files=$(wc -l < "$file_list")
  if [ "$total_files" -eq 0 ]; then
    echo -e "${CB_YELLOW}⚠️ No files matched the schema '${schema_query}' in ${target_dir}.${C_RESET}"
    rm -f "$file_list" "$all_files"
    return 1
  fi

  local max_files="${EXPORT_MAX_FILE_THRESHOLD:-2000}"
  local warn_files="${EXPORT_WARN_FILE_THRESHOLD:-500}"
  if [ "$total_files" -gt "$max_files" ]; then
    echo -e "${CB_RED}🚨 KILLSWITCH: $total_files files detected. Export aborted to prevent system lockup and LLM overload.${C_RESET}"
    rm -f "$file_list" "$all_files"
    return 1
  elif [ "$total_files" -gt "$warn_files" ] && [ "$plan_mode" = false ] && [ "$interactive_mode" = false ] && [ "$json_mode" = false ]; then
    echo -e "${CB_YELLOW}⚠️ Warning: $total_files files detected. This may exceed AI context limits.${C_RESET}"
    read -r -p "Proceed anyway? [y/N] " -n 1 < /dev/tty
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
      echo -e "${CB_RED}🛑 Aborted.${C_RESET}"
      rm -f "$file_list" "$all_files"
      return 1
    fi
  fi
  return 0
}

#######################################
# LLM: Write the header, directory tree, and file contents into the export
# Globals (read, set by mt-export):
#   tmp_file, s_name, target_dir, schema_query, file_list
#######################################
__mt_export_write_context_file() {
  {
    echo "=== MT DevOps Export: $s_name ==="
    echo "Generated: $(date)"
    echo "Directory: $(realpath "$target_dir")"
    echo "Schema: $schema_query"
    echo "-----------------------------------"
    echo "Directory Tree:"
  } > "$tmp_file"

  if command -v tree > /dev/null 2>&1; then
    tree -a -I '.git|.dev|.vscode|.idea|node_modules|__pycache__|.terraform|venv|.venv|.mt_cache*' "$target_dir" >> "$tmp_file" 2> /dev/null
  else
    find "$target_dir" -print | grep -E -v '/(\.git|\.dev|\.vscode|\.idea|node_modules|__pycache__|\.terraform|venv|\.venv)/' | sed -e 's;[^/]*/;|____;g;s;____|; |;g' >> "$tmp_file" 2> /dev/null
  fi
  echo "-----------------------------------" >> "$tmp_file"

  while IFS= read -r file; do
    [ -z "$file" ] && continue
    echo -e "\n==> $file <==" >> "$tmp_file"
    cat "$file" >> "$tmp_file" 2> /dev/null || echo "[Unreadable File]" >> "$tmp_file"
  done < "$file_list"
}

#######################################
# LLM: Write the final export artifact (zip or plain copy) and open its folder
# Globals (read, set by mt-export):
#   zip_out, dest_dir, base_out_name, out_ext, tmp_file, file_list, all_files,
#   quiet_mode, target_dir, json_mode
#######################################
__mt_export_finalize() {
  local final_out="${dest_dir}/${base_out_name}.${out_ext}"
  if [ "$zip_out" = true ]; then
    zip -qj "$final_out" "$tmp_file" > /dev/null 2>&1
  else
    cp "$tmp_file" "$final_out"
  fi

  if [ "$json_mode" = true ]; then
    local total_files total_bytes
    total_files=$(wc -l < "$file_list")
    total_bytes=$(wc -c < "$final_out" 2> /dev/null || echo 0)
    jq -n --arg output_file "$final_out" --argjson total_files "$total_files" --argjson total_bytes "$total_bytes" \
      '{status: "ok", output_file: $output_file, total_files: $total_files, total_bytes: $total_bytes}'
  else
    echo -e "${CB_GREEN}✅ Export saved to $final_out${C_RESET}"
    echo -e "${CB_YELLOW}📂 Target Dir    :${C_RESET} $(realpath "$target_dir")"
  fi

  rm -f "$tmp_file" "$file_list" "$all_files"

  # A json_mode caller (the extension's export wizard) shows its own
  # "View Exports" affordance -- popping the OS file browser open here
  # too would just be a surprise window on top of the webview.
  if [ "$quiet_mode" = false ] && [ "$json_mode" = false ] && type __open_path_gui > /dev/null 2>&1; then
    __open_path_gui "$dest_dir" 2> /dev/null || true
  fi
}

#######################################
# LLM: Export codebase to text/zip for LLM context window using dynamic schemas
# Usage: mt-export [-d dir] [-s schema] [-e folder[,folder...]] [-x ext[,ext...]] [-z] [-q] [-p] [-v] [-i] [-j]
# Options:
#   -d, --dir <path>     Target directory to export (default: current directory)
#   -s, --schema <name>  Export schema to apply (default, terraform, shell, python, springboot, cloudrun)
#   -e, --exclude <folder>[,<folder>...]  Extra folder/file path(s) to exclude, on top of
#                        the schema's own exclude_patterns and EXPORT_BLOCKLIST
#                        (repeatable, and/or comma-separated; matched anywhere in
#                        a file's path, e.g. -e vendor,test-fixtures)
#   -x, --exclude-ext <ext>[,<ext>...]  Extra file extension(s) to exclude (e.g. log,tmp,map),
#                        matched only at the end of a file's name -- unlike -e, this
#                        excludes an extension everywhere it appears, not one specific path
#   -z, --zip            Compress output into a .zip file
#   -q, --quiet          Do not automatically open the output directory
#   -p, --plan           Dry-run: show estimated size and included files, prompt to proceed
#   -v, --verbose        Show detailed terraform-style plan of inclusions/exclusions
#   -i, --interactive    Open an interactive menu to adjust export files, format, schema, and exclusions
#   -j, --json           Headless JSON output, for a caller with no /dev/tty to prompt on
#                        (e.g. the VS Code extension's export wizard). Combined with
#                        --plan, prints one JSON plan object and exits without writing
#                        anything -- no prompts, not even the file-count warning.
#                        Without --plan, runs the export for real and prints a JSON
#                        result object instead of the colorized summary.
#######################################
mt-export() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local target_dir="."
  local schema_query="default"
  local user_exclude=""
  local exclude_ext=""
  local zip_out=false
  local quiet_mode=false
  local plan_mode=false
  local verbose_mode=false
  local interactive_mode=false
  local json_mode=false

  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      -d | --dir)
        target_dir="$2"
        shift
        ;;
      -s | --schema)
        schema_query="$2"
        shift
        ;;
      -e | --exclude)
        user_exclude="${user_exclude:+$user_exclude,}$2"
        shift
        ;;
      -x | --exclude-ext)
        exclude_ext="${exclude_ext:+$exclude_ext,}$2"
        shift
        ;;
      -z | --zip) zip_out=true ;;
      -q | --quiet) quiet_mode=true ;;
      -p | --plan) plan_mode=true ;;
      -v | --verbose) verbose_mode=true ;;
      -i | --interactive) interactive_mode=true ;;
      -j | --json) json_mode=true ;;
      *) target_dir="$1" ;;
    esac
    shift
  done

  if [ ! -d "$target_dir" ]; then
    echo -e "${CB_RED}🚨 Error: Directory '$target_dir' not found.${C_RESET}"
    return 1
  fi

  local schemas_dir="$HOME/.bash.d/config/export/schemas"
  local schema_file=""
  local s_name="Code Export"
  local s_inc=".*"
  local s_exc=""

  local tmp_file="/tmp/mt_export_${RANDOM}.txt"
  local file_list="/tmp/mt_export_files_${RANDOM}.txt"
  local all_files="/tmp/mt_export_all_${RANDOM}.txt"

  local date_prefix
  date_prefix=$(date +"%Y%m%d")

  local safe_dir_name
  safe_dir_name=$(basename "$(realpath "$target_dir")" | tr '.' '_')

  local dest_dir="${EXPORT_DIR:-/tmp/exports}/${safe_dir_name}"
  mkdir -p "$dest_dir"
  local out_ext="txt"
  local v_num=1
  local base_out_name=""

  __mt_export_calc_output_name
  __mt_export_build_file_lists

  local __mt_export_aborted=false
  if [ "$interactive_mode" = true ]; then
    __mt_export_interactive_menu
    [ "$__mt_export_aborted" = true ] && return 0
  elif [ "$plan_mode" = true ]; then
    if [ "$json_mode" = true ]; then
      __mt_export_print_plan_json
      rm -f "$tmp_file" "$file_list" "$all_files"
      return 0
    fi
    __mt_export_plan_mode
    [ "$__mt_export_aborted" = true ] && return 0
  fi

  __mt_export_check_file_count_guards || return 1

  if [ "$plan_mode" = false ] && [ "$interactive_mode" = false ] && [ "$json_mode" = false ]; then
    echo -e "${CB_BLUE}📦 Running: $s_name${C_RESET}"
  fi

  __mt_export_write_context_file
  __mt_export_finalize
}

#######################################
# LLM: Copy a file or directory tree to clipboard with headers and extension filters
# Usage: mt-copy [-e <extensions>] <file-or-directory>
#######################################
mt-copy() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local ext_list="" target=""
  local OPTIND opt
  while getopts "e:" opt; do
    case ${opt} in
      e) ext_list="$OPTARG" ;;
      *)
        echo "Usage: mt-copy [-e <extensions>] <file-or-directory>" >&2
        return 1
        ;;
    esac
  done
  shift $((OPTIND - 1))

  target="${1:-.}"
  if [ ! -e "$target" ]; then
    echo -e "${CB_RED}🚨 Error: '$target' missing.${C_RESET}"
    return 1
  fi

  local clip_cmd=""
  if command -v clip.exe > /dev/null 2>&1; then
    clip_cmd="clip.exe"
  elif command -v pbcopy > /dev/null 2>&1; then
    clip_cmd="pbcopy"
  elif command -v xclip > /dev/null 2>&1; then
    clip_cmd="xclip -selection clipboard"
  else
    echo "🚨 No clipboard utility."
    return 1
  fi

  echo -e "${CB_BLUE}🔍 Scanning '$target'...${C_RESET}"

  local temp_file
  temp_file=$(mktemp)

  local blocklist_regex="${EXPORT_BLOCKLIST:-(secret|token|credential|pass|key|rsa|env|lock\.hcl|__pycache__)}"

  local filter_ext=".*"
  if [ -n "$ext_list" ]; then
    local ext_fmt
    ext_fmt=$(echo "$ext_list" | sed 's/,/|/g; s/ //g')
    filter_ext="\.(${ext_fmt})$"
    echo -e "${C_DIM}   (Filtering for: $ext_list)${C_RESET}"
  fi

  local prune_dirs=(-name .git -o -name node_modules -o -name .terraform -o -name __pycache__ -o -name .venv)

  if [ -d "$target" ]; then
    find "$target" -type d \( "${prune_dirs[@]}" \) -prune -o -type f -print | grep -E -v "$blocklist_regex" | grep -Ei "$filter_ext" | while IFS= read -r file; do
      if file -b --mime-encoding "$file" | grep -qv "binary"; then
        echo -e "\n==> $file <==" >> "$temp_file"
        cat "$file" >> "$temp_file"
      fi
    done
  elif [ -f "$target" ]; then
    echo -e "==> $target <==" >> "$temp_file"
    cat "$target" >> "$temp_file"
  fi

  local bytes
  bytes=$(wc -c < "$temp_file")
  if [ "$bytes" -eq 0 ]; then
    echo -e "${CB_YELLOW}⚠️ Nothing copied.${C_RESET}"
  else
    eval "$clip_cmd" < "$temp_file"
    local lines
    lines=$(wc -l < "$temp_file")
    echo -e "${CB_GREEN}✅ Copied $lines lines to clipboard!${C_RESET}"
  fi
  rm -f "$temp_file"
}

#######################################
# LLM: Resolve which EXPORT_DIR subdirectories a cleanup run should target.
# Rejects any target that would resolve outside EXPORT_DIR.
# Arguments:
#   $1 - EXPORT_DIR (parent of all per-project export subdirectories)
#   $2 - Optional single subdirectory name/path to scope to (empty = all)
# Outputs:
#   Prints one resolved absolute directory path per line
# Returns:
#   1 if a specific target was requested but does not exist or escapes
#   EXPORT_DIR
#######################################
__mt_export_cleanup_resolve_targets() {
  local export_dir="$1" target_filter="$2"

  if [ -z "$target_filter" ]; then
    find "$export_dir" -mindepth 1 -maxdepth 1 -type d 2> /dev/null | sort
    return 0
  fi

  local candidate="$target_filter"
  [[ "$candidate" != /* ]] && candidate="${export_dir}/${candidate}"

  local resolved export_dir_resolved
  # Both must exist, so symlinks and .. can be resolved by entering them
  resolved=$(CDPATH='' cd -- "$candidate" 2> /dev/null && pwd -P)
  export_dir_resolved=$(CDPATH='' cd -- "$export_dir" 2> /dev/null && pwd -P)

  if [ -z "$export_dir_resolved" ] || [[ "$resolved" != "$export_dir_resolved"/* ]]; then
    echo -e "${CB_RED}🚨 Error: '$target_filter' is not a valid subdirectory of EXPORT_DIR ($export_dir).${C_RESET}" >&2
    return 1
  fi

  echo "$resolved"
}

#######################################
# LLM: Scan a single export subdirectory and classify its files against the
# mt-export naming convention (YYYYMMDD_name_N.txt|zip) and the retention
# window. Never recurses and never touches anything but plain files.
# Arguments:
#   $1 - Absolute path to one EXPORT_DIR subdirectory
# Globals (read):
#   retention_days
# Globals (written, expected pre-declared local by the caller):
#   scan_dir_name, scan_remove_count, scan_keep_count, scan_remove_bytes,
#   scan_oldest, scan_newest, scan_exts, scan_remove_list
#######################################
__mt_export_cleanup_scan_dir() {
  local dir="$1"
  scan_dir_name=$(basename "$dir")
  scan_remove_count=0
  scan_keep_count=0
  scan_remove_bytes=0
  scan_oldest=""
  scan_newest=""
  scan_remove_list=$(mktemp)

  local now_epoch exts_seen=""
  now_epoch=$(date +%s)

  local file
  while IFS= read -r -d '' file; do
    local base="${file##*/}"

    if [[ ! "$base" =~ ^[0-9]{8}_.+_[0-9]+\.(txt|zip)$ ]]; then
      ((scan_keep_count++))
      continue
    fi

    local file_date="${base:0:8}"
    local file_epoch
    file_epoch=$(date -d "$file_date" +%s 2> /dev/null || date -j -f "%Y%m%d" "$file_date" +%s 2> /dev/null)
    if [ -z "$file_epoch" ]; then
      ((scan_keep_count++))
      continue
    fi

    local age_days=$(((now_epoch - file_epoch) / 86400))
    if [ "$age_days" -lt "$retention_days" ]; then
      ((scan_keep_count++))
      continue
    fi

    ((scan_remove_count++))
    echo "$file" >> "$scan_remove_list"

    local bytes
    bytes=$(wc -c < "$file" 2> /dev/null || echo 0)
    scan_remove_bytes=$((scan_remove_bytes + bytes))

    if [ -z "$scan_oldest" ] || [ "$file_date" -lt "$scan_oldest" ]; then
      scan_oldest="$file_date"
    fi
    if [ -z "$scan_newest" ] || [ "$file_date" -gt "$scan_newest" ]; then
      scan_newest="$file_date"
    fi

    local ext="${base##*.}"
    [[ ",$exts_seen," == *",$ext,"* ]] || exts_seen="${exts_seen:+$exts_seen,}$ext"
  done < <(find "$dir" -maxdepth 1 -type f -print0 2> /dev/null)

  scan_exts="${exts_seen:-none}"
}

#######################################
# LLM: Scan every candidate directory, print the pre-flight cleanup table,
# and record a dir->file-list plan for the delete step
# Arguments:
#   $@ - Absolute paths of EXPORT_DIR subdirectories to scan
# Globals (read):
#   retention_days
# Globals (written, expected pre-declared local by the caller):
#   total_remove_count, total_remove_bytes, cleanup_dir_list
#######################################
__mt_export_cleanup_render_table() {
  local scan_dir_name scan_remove_count scan_keep_count scan_remove_bytes
  local scan_oldest scan_newest scan_exts scan_remove_list
  total_remove_count=0
  total_remove_bytes=0
  cleanup_dir_list=$(mktemp)

  printf "\n${CB_BLUE}%-20s %8s %8s %10s %-12s %-12s %-10s${C_RESET}\n" \
    "DIRECTORY" "REMOVE" "KEEP" "FREED" "OLDEST" "NEWEST" "EXT"
  echo -e "${CB_BLUE}---------------------------------------------------------------------------------${C_RESET}"

  local dir
  for dir in "$@"; do
    __mt_export_cleanup_scan_dir "$dir"

    if [ "$scan_remove_count" -eq 0 ]; then
      rm -f "$scan_remove_list"
      continue
    fi

    echo -e "${dir}\t${scan_remove_list}" >> "$cleanup_dir_list"
    total_remove_count=$((total_remove_count + scan_remove_count))
    total_remove_bytes=$((total_remove_bytes + scan_remove_bytes))

    local freed_human oldest_fmt newest_fmt
    freed_human=$(__mt_clone_human_size "$scan_remove_bytes")
    oldest_fmt="${scan_oldest:0:4}-${scan_oldest:4:2}-${scan_oldest:6:2}"
    newest_fmt="${scan_newest:0:4}-${scan_newest:4:2}-${scan_newest:6:2}"

    printf "%-20s ${CB_RED}%8s${C_RESET} ${CB_CYAN}%8s${C_RESET} %10s %-12s %-12s %-10s\n" \
      "$scan_dir_name" "$scan_remove_count" "$scan_keep_count" "$freed_human" "$oldest_fmt" "$newest_fmt" "$scan_exts"
  done

  echo -e "${CB_BLUE}---------------------------------------------------------------------------------${C_RESET}"
  if [ "$total_remove_count" -eq 0 ]; then
    echo -e "${C_DIM}(nothing eligible for removal)${C_RESET}"
  else
    local total_freed
    total_freed=$(__mt_clone_human_size "$total_remove_bytes")
    echo -e "${CB_YELLOW}TOTAL: ${total_remove_count} file(s), ${total_freed} to be freed${C_RESET}"
  fi
}

#######################################
# LLM: Prompt the user to confirm before deleting the planned files
# Returns:
#   0 to proceed, 1 if the user declined
#######################################
__mt_export_cleanup_confirm() {
  echo ""
  read -r -p "🗑️  Proceed with deletion? [y/N] " -n 1 < /dev/tty
  echo ""
  [[ "$REPLY" =~ ^[Yy]$ ]]
}

#######################################
# LLM: Discard a pending cleanup plan's temp file lists without deleting
# any real files (used when the user declines the confirmation prompt)
# Globals (read):
#   cleanup_dir_list
#######################################
__mt_export_cleanup_discard_plan() {
  local plan_dir plan_list
  while IFS=$'\t' read -r plan_dir plan_list; do
    rm -f "$plan_list"
  done < "$cleanup_dir_list"
  rm -f "$cleanup_dir_list"
}

#######################################
# LLM: Delete every file recorded in a scan's removal list, logging each
# outcome individually so one bad file (in use, permission denied) does not
# abort the rest of the batch
# Arguments:
#   $1 - Path to a newline-delimited file list (from __mt_export_cleanup_scan_dir)
# Globals (written, expected pre-declared local by the caller):
#   cleanup_deleted_count, cleanup_failed_count
#######################################
__mt_export_cleanup_delete_files() {
  local list_file="$1"
  local file err
  while IFS= read -r file; do
    [ -z "$file" ] && continue
    if err=$(rm -f -- "$file" 2>&1); then
      ((cleanup_deleted_count++))
      mt-log INFO "Removed export: $file"
    else
      ((cleanup_failed_count++))
      mt-log ERROR "Failed to remove '$file': ${err:-unknown error}"
    fi
  done < "$list_file"
  rm -f "$list_file"
}

#######################################
# LLM: Core cleanup worker -- scans, previews, confirms, backs up, and
# deletes stale mt-export output. Shared by the foreground and
# --background code paths so behavior is identical either way (invoked
# directly, or via __mt_bg_run's eval of this same function name).
# Arguments:
#   $1 - EXPORT_DIR
#   $2 - Optional target subdirectory name/path (empty = all)
#   $3 - force (true/false)
#   $4 - quiet (true/false)
#   $5 - backup (true/false)
#   $6 - background (true/false) -- when true, the pre-flight table and
#        summary still print even though --background always forces
#        quiet=true, since that output is what __mt_bg_run captures into
#        the job's log file for later viewing via mt-jobs -i
# Globals:
#   AUTO_CLEANUP_DAYS
# Returns:
#   0 on success (including "nothing to do"), 1 on validation/lock failure
#######################################
__mt_export_cleanup_run() {
  local export_dir="$1" target_filter="$2" force="$3" quiet="$4" backup="$5" background="$6"
  local retention_days="${AUTO_CLEANUP_DAYS:-7}"

  if ! [[ "$retention_days" =~ ^[0-9]+$ ]]; then
    echo -e "${CB_RED}🚨 Error: 'auto_cleanup_days' in config.yaml is invalid ('$retention_days'). It must be a whole number.${C_RESET}"
    return 1
  fi

  local verbose_ok=true
  [ "$quiet" = true ] && [ "$background" = false ] && verbose_ok=false

  local lock_dir="$CACHE_DIR/.mt_export_cleanup.lock"
  mkdir -p "$(dirname "$lock_dir")"
  if ! mkdir "$lock_dir" 2> /dev/null; then
    echo -e "${CB_YELLOW}⚠️ Another export cleanup is already running.${C_RESET}"
    mt-log WARN "mt-export-cleanup skipped: lock held at $lock_dir"
    return 1
  fi
  # shellcheck disable=SC2064
  trap "rmdir '$lock_dir' 2> /dev/null" RETURN

  local -a targets=()
  local t
  while IFS= read -r t; do
    [ -n "$t" ] && targets+=("$t")
  done < <(__mt_export_cleanup_resolve_targets "$export_dir" "$target_filter")

  if [ "${#targets[@]}" -eq 0 ]; then
    [ -n "$target_filter" ] && return 1
    [ "$verbose_ok" = true ] && echo -e "${C_DIM}No export directories found under ${export_dir}.${C_RESET}"
    return 0
  fi

  local total_remove_count total_remove_bytes cleanup_dir_list
  if [ "$verbose_ok" = true ]; then
    __mt_export_cleanup_render_table "${targets[@]}"
  else
    __mt_export_cleanup_render_table "${targets[@]}" > /dev/null
  fi

  if [ "$total_remove_count" -eq 0 ]; then
    mt-log INFO "mt-export-cleanup: nothing eligible for removal in $export_dir"
    rm -f "$cleanup_dir_list"
    return 0
  fi

  if [ "$force" = false ] && ! __mt_export_cleanup_confirm; then
    echo -e "${CB_RED}🛑 Aborted.${C_RESET}"
    __mt_export_cleanup_discard_plan
    return 0
  fi

  local -a backup_failed=()
  if [ "$backup" = true ]; then
    local bdir
    while IFS=$'\t' read -r bdir _; do
      if (cd "$bdir" && mt-backup -f > /dev/null 2>&1); then
        mt-log SUCCESS "Backed up '$bdir' before export cleanup."
      else
        mt-log ERROR "Backup FAILED for '$bdir'; skipping its deletion."
        backup_failed+=("$bdir")
      fi
    done < "$cleanup_dir_list"
  fi

  local cleanup_deleted_count=0 cleanup_failed_count=0
  local plan_dir plan_list
  while IFS=$'\t' read -r plan_dir plan_list; do
    if [[ " ${backup_failed[*]} " == *" ${plan_dir} "* ]]; then
      rm -f "$plan_list"
      continue
    fi
    __mt_export_cleanup_delete_files "$plan_list"
  done < "$cleanup_dir_list"
  rm -f "$cleanup_dir_list"

  local freed_human
  freed_human=$(__mt_clone_human_size "$total_remove_bytes")
  if [ "$verbose_ok" = true ]; then
    echo -e "${CB_GREEN}✅ Removed ${cleanup_deleted_count} file(s), freed ~${freed_human}.${C_RESET}"
    [ "$cleanup_failed_count" -gt 0 ] && echo -e "${CB_RED}⚠️ ${cleanup_failed_count} file(s) failed to delete — see mt-log for details.${C_RESET}"
  fi
  mt-log SUCCESS "mt-export-cleanup: removed ${cleanup_deleted_count} file(s) (~${freed_human}), ${cleanup_failed_count} failure(s)."
}

#######################################
# LLM: Interactive fzf menu to pick a target export directory and toggle
# force/backup flags, then run the cleanup non-interactively
# Globals:
#   EXPORT_DIR
#######################################
__mt_export_cleanup_interactive() {
  local export_dir="${EXPORT_DIR:-/tmp/exports}"

  local -a dir_choices=("(all directories)")
  local d
  while IFS= read -r d; do
    [ -n "$d" ] && dir_choices+=("$(basename "$d")")
  done < <(find "$export_dir" -mindepth 1 -maxdepth 1 -type d 2> /dev/null | sort)

  if [ "${#dir_choices[@]}" -eq 1 ]; then
    echo -e "${CB_YELLOW}⚠️ No export directories found under ${export_dir}.${C_RESET}"
    return 0
  fi

  local chosen
  chosen=$(printf '%s\n' "${dir_choices[@]}" | fzf --prompt="🗑️  Select export directory to clean > ")
  if [ -z "$chosen" ]; then
    echo -e "${CB_RED}🛑 Aborted.${C_RESET}"
    return 0
  fi

  local target=""
  [ "$chosen" != "(all directories)" ] && target="$chosen"

  local toggles
  toggles=$(printf '%s\n' "Force (skip confirmation)" "Backup before delete" | fzf --multi --prompt="⚙️  Toggle options (TAB to select, ENTER to confirm) > ")

  local force=false backup=false
  [[ "$toggles" == *"Force"* ]] && force=true
  [[ "$toggles" == *"Backup"* ]] && backup=true

  __mt_export_cleanup_run "$export_dir" "$target" "$force" false "$backup" false
}

#######################################
# LLM: Safely remove stale mt-export output from EXPORT_DIR
# Usage: mt-export-cleanup [-f] [-q] [-b] [-B] [-i] [target_dir]
# Options:
#   -f, --force        Skip the pre-flight table and confirmation prompt
#   -q, --quiet        Suppress terminal output (implies --force)
#   -b, --backup       Zip each target directory to BACKUP_DIR before
#                      deleting (reuses mt-backup); a failed backup skips
#                      deletion for that directory only
#   -B, --background   Run as a background job (implies force and quiet);
#                      track and view its result via mt-jobs -i
#   -i, --interactive  Pick a target directory and toggle flags via fzf
#   target_dir         Optional: scope to one EXPORT_DIR subdirectory
#                      (name or path; defaults to all of EXPORT_DIR)
# Globals:
#   EXPORT_DIR, AUTO_CLEANUP_DAYS, LOG_DIR
#######################################
mt-export-cleanup() {
  if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    mt-help "${FUNCNAME[0]}"
    return 0
  fi

  local force=false quiet=false backup=false background=false interactive=false
  local target=""

  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      -f | --force) force=true ;;
      -q | --quiet)
        quiet=true
        force=true
        ;;
      -b | --backup) backup=true ;;
      -B | --background) background=true ;;
      -i | --interactive) interactive=true ;;
      -*)
        echo -e "${CB_RED}🚨 Unknown option: $1${C_RESET}"
        return 1
        ;;
      *) target="$1" ;;
    esac
    shift
  done

  if [ "$interactive" = true ] && [ "$background" = true ]; then
    echo -e "${CB_RED}🚨 Error: --interactive and --background cannot be combined.${C_RESET}"
    return 1
  fi

  local export_dir="${EXPORT_DIR:-/tmp/exports}"

  if [ "$interactive" = true ]; then
    __mt_export_cleanup_interactive
    return $?
  fi

  if [ "$background" = true ]; then
    force=true
    quiet=true
    local log_out
    log_out="$LOG_DIR/export_cleanup_$(date +%s).log"
    local cmd_str
    printf -v cmd_str '__mt_export_cleanup_run %q %q %q %q %q %q' \
      "$export_dir" "$target" "$force" "$quiet" "$backup" "$background"
    __mt_bg_run "mt-export-cleanup" "$log_out" "$cmd_str"
    return 0
  fi

  __mt_export_cleanup_run "$export_dir" "$target" "$force" "$quiet" "$backup" "$background"
}
