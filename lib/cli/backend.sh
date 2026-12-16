# shellcheck shell=bash disable=SC2154

backend_usage() {
  cat <<EOF
Usage: localai backend COMMAND

Commands:
  list             List installed backends -- version, disk size, and which
                   one is active
  use BACKEND      Switch to a backend, installing it first if needed
  install BACKEND  Install a backend without switching to it (cpu, vulkan,
                   rocm, openvino, sycl-fp16, sycl-fp32, cuda, auto)
  help             Show this help
EOF
}

backend_cmd() {
  local sub="${1:-help}"

  [ "$#" -eq 0 ] || shift

  # `localai backend use --help` shows the overview rather than treating
  # "--help" as a backend name.
  case "${1:-}" in
    -h|--help) backend_usage; return 0 ;;
  esac

  case "$sub" in
    list) backend_list_cmd "$@" ;;
    use) switch_cmd "$@" ;;
    install) backend_install_cmd "$@" ;;
    help|-h|--help) backend_usage ;;
    *)
      echo "Error: unknown backend command: $sub" >&2
      backend_usage >&2
      return 2
      ;;
  esac
}

backend_list_cmd() {
  local active="" backend dir size version details

  [ "$#" -eq 0 ] || usage_error backend "unexpected argument: $1"

  [ -f "$CONF_DIR/$LOCALAI_BACKEND_FILE" ] && active="$(<"$CONF_DIR/$LOCALAI_BACKEND_FILE")"

  if [ ! -d "$BIN_DIR/llama.cpp.d" ] ||
    [ -z "$(find "$BIN_DIR/llama.cpp.d" -mindepth 1 -maxdepth 1 -type d -print -quit)" ]; then
    echo "No backends installed."
    return 0
  fi

  # The build tag (what `localai version` and `localai update` compare) keeps
  # the columns aligned; the raw "version: 1.0.0-dev (build N, commit ...)"
  # line was wider than its column.
  printf '%-3s %-10s %-12s %-6s %s\n' "" "BACKEND" "BUILD" "SIZE" "DETAILS"
  while IFS= read -r dir; do
    backend="$(basename "$dir")"
    version="$(llama_cpp_display_tag "$backend")"
    size="$(du -sh "$dir" 2>/dev/null | awk '{print $1}')"
    details=""
    if [ "$backend" = "cuda" ] && command -v cuda_installed_method >/dev/null 2>&1; then
      if [ "$(cuda_installed_method)" = "prebuilt" ]; then
        details="prebuilt, CUDA $(cuda_meta_value cuda_runtime)"
      else
        details="source build"
      fi
    fi
    printf '%-3s %-10s %-12s %-6s %s\n' \
      "$([ "$backend" = "$active" ] && printf '*' || printf '')" \
      "$backend" \
      "${version:-unknown}" \
      "${size:-?}" \
      "$details"
  done < <(find "$BIN_DIR/llama.cpp.d" -mindepth 1 -maxdepth 1 -type d | sort)
}

# backend_install_cmd: installs a backend into its own slot
# ($BIN_DIR/llama.cpp.d/<backend>) without switching to it -- unlike
# `localai switch`, which activates whatever it installs. Reuses the normal
# update flow (same fallback `switch` uses for a not-yet-cached backend),
# then explicitly restores whichever backend was active before, and only
# restarts the service if it was actually running before this started.
backend_install_cmd() {
  local requested="${1:-}" resolved original_backend was_running=0 status=0

  if [ -z "$requested" ] || [ "$#" -ne 1 ]; then
    usage_error backend "backend install needs one backend: cpu, vulkan, rocm, openvino, sycl-fp16, sycl-fp32, cuda or auto"
  fi
  case "$requested" in
    auto|cpu|vulkan|rocm|openvino|sycl-fp16|sycl-fp32|cuda) ;;
    *) usage_error backend "unknown backend: $requested (use cpu, vulkan, rocm, openvino, sycl-fp16, sycl-fp32, cuda or auto)" ;;
  esac

  resolved="$requested"
  [ "$requested" = "auto" ] && resolved="$(cuda_resolve_auto_backend)"

  if [ -x "$BIN_DIR/llama.cpp.d/$resolved/llama-server" ]; then
    echo "$resolved backend is already installed."
    return 0
  fi

  [ -f "$CONF_DIR/$LOCALAI_BACKEND_FILE" ] && original_backend="$(<"$CONF_DIR/$LOCALAI_BACKEND_FILE")"
  pid_file_matches_process "$PID_FILE" "$PID_START_FILE" && was_running=1

  echo "Installing $resolved backend without switching to it"
  LLAMA_CPP_BACKEND="$requested" update_cmd --no-start || status=$?

  if [ -n "$original_backend" ]; then
    LLAMA_CPP_BACKEND="$original_backend" activate_llama_cpp_backend
  fi
  [ "$was_running" -eq 1 ] && service_cmd restart

  return "$status"
}
