# shellcheck shell=bash disable=SC2154

usage() {
  cat <<EOF
Usage: localai COMMAND

Models
  search      Find models on Hugging Face
  add         Add a model: a local GGUF file, or ORG/REPO:QUANT from Hugging Face
  models      List installed models
  config      Show or change one model's settings
  remove      Remove a model
Server
  start       Start LocalAI
  stop        Stop LocalAI
  status      Show service and API state
  logs        Follow the server log
Connect
  connect     Show the API address and client setup
  ui          Open the web dashboard or a model's chat page
System
  doctor      Find problems; --chat also tests a chat reply
  backend     List or choose the engine: cpu, vulkan, cuda, ...
  update      Update LocalAI and its engine
  help        Show this help; 'help --all' shows every command

Prefer picking from a list? Run: localai menu
First steps: localai add FILE.gguf, then localai start
EOF
}

usage_all() {
  cat <<EOF
Usage: localai COMMAND

Models
  search      Find GGUF models on Hugging Face
  add         Link a local GGUF file or folder, or download ORG/REPO:QUANT
              from Hugging Face ('localai add --help')
  models      List installed GGUF models
  config      Show or change one model's settings (context, TTL, aliases, ...)
  remove      Remove a model; linked files are kept, downloads are deleted
  load        Load one model, or all installed models
  unload      Unload one loaded model, or all loaded models
  suggest     Suggest settings; --apply MODEL saves them
              --benchmark MODEL measures speed; --history compares past results
Server
  start       Start the LocalAI service
  stop        Stop the LocalAI service
  restart     Restart the LocalAI service
  reload      Rescan models and restart only if config.yaml would change
  status      Show service status
  logs        Follow service logs
  autostart   Start at boot and keep running after logout (on, off, status)
Connect
  connect     Show the API address and setup for curl, Python and OpenCode
  ui          Print the llama-swap Web UI URL, or a model's llama.cpp chat
              UI URL with 'localai ui MODEL'; add --open to launch a browser
              Dashboard shortcuts: --chat/--models/--logs/--performance
              --hardware/--settings/--activity: jump directly to a dashboard section
  key         Manage API keys (create, list, revoke, rotate)
System
  menu        Pick common tasks and models from a numbered menu
  doctor      Diagnose the install, models, service and API
              Use --chat for a chat completion round-trip
  backend     Manage llama.cpp backends: list, use BACKEND, install BACKEND
              (cpu, vulkan, cuda, rocm, openvino, sycl-fp16, sycl-fp32, auto)
  update      Update llama.cpp, llama-swap, and helper scripts
              Use --all to update every installed backend, not just the active one
              Use --check to only report available updates (changes nothing)
              A failed restart restores the previous versions automatically
              Use --rollback to return to the versions the last update
              replaced (run again to return to the newer ones)
  version     Show LocalAI and component versions
  uninstall   Uninstall LocalAI
  help        Show the common commands; --all shows this list

Older names still work: check, switch, rollback.
EOF
}

help_cmd() {
  case "${1:-}" in
    '') usage ;;
    -a|--all|all) usage_all ;;
    *)
      # `localai help COMMAND` is the same as `localai COMMAND --help`.
      if [ "$#" -eq 1 ]; then
        case "$1" in
          add) add_usage; return 0 ;;
          search) search_usage; return 0 ;;
          remove) remove_usage; return 0 ;;
          config) config_usage; return 0 ;;
          connect) connect_usage; return 0 ;;
          menu) menu_usage; return 0 ;;
          ui) ui_usage; return 0 ;;
          suggest) suggest_cmd --help; return 0 ;;
          key) key_cmd help; return 0 ;;
          backend) backend_cmd help; return 0 ;;
        esac
        command_usage "$1" && return 0
      fi
      usage_error help "unknown help topic: $1"
      ;;
  esac
}

# Every command a user can type, for suggestions and for `help COMMAND`.
LOCALAI_COMMAND_NAMES="start stop restart reload status autostart doctor add search remove config connect menu logs models ui suggest load unload key backend update version uninstall help check switch rollback"

# command_usage NAME: print the usage of one command. Status 1 when NAME is
# not a command with its own page here (add, ui, suggest, key and backend
# print theirs themselves).
command_usage() {
  case "$1" in
    remove) remove_usage ;;
    search) search_usage ;;
    config) config_usage ;;
    connect) connect_usage ;;
    menu) menu_usage ;;
    start)
      cat <<'EOF'
Usage: localai start

Start the LocalAI service. Models load on first use; 'localai load all' loads
them right away.

See also: localai status, localai autostart on
EOF
      ;;
    stop)
      cat <<'EOF'
Usage: localai stop

Unload the loaded models, then stop the LocalAI service.
EOF
      ;;
    restart)
      cat <<'EOF'
Usage: localai restart

Stop and start the LocalAI service. Use 'localai reload' after adding models.
EOF
      ;;
    reload)
      cat <<'EOF'
Usage: localai reload

Rescan the models folder and per-model overrides, and list the models added or
removed. The service restarts only when its configuration would change.
EOF
      ;;
    status)
      cat <<'EOF'
Usage: localai status

Show the service, process, port and API health.

See also: localai doctor (finds problems), localai models (loaded models)
EOF
      ;;
    autostart)
      cat <<'EOF'
Usage: localai autostart [on|off|status]

Start LocalAI at boot and keep it running after you log out. With no argument,
show the current setting.
EOF
      ;;
    logs)
      cat <<'EOF'
Usage: localai logs [--no-follow] [-n, --lines N]

Follow the server log; press Ctrl+C to stop.

  --no-follow       Print the end of the log and exit
  -n, --lines N     Lines to show first (default 10, or 50 with --no-follow)
EOF
      ;;
    models)
      cat <<'EOF'
Usage: localai models [--json]

List the installed GGUF models with their type, size and whether they are loaded.

  --json    Print the list as JSON, for scripts
EOF
      ;;
    load)
      cat <<'EOF'
Usage: localai load MODEL|all

Load one model, or every installed model, without waiting for a request.
'localai models' shows the exact model names.
EOF
      ;;
    unload)
      cat <<'EOF'
Usage: localai unload MODEL|all

Unload one loaded model, or every loaded model, to free memory.
EOF
      ;;
    doctor|check)
      cat <<'EOF'
Usage: localai doctor [--chat]

Check the engine, GPU, models, disk space, autostart and the API, and say what
to fix.

  --chat    Also send a short chat request and check the reply
EOF
      ;;
    switch)
      cat <<'EOF'
Usage: localai backend use BACKEND

Switch the llama.cpp engine: cpu, vulkan, rocm, openvino, sycl-fp16, sycl-fp32,
cuda, or auto. (Older name: localai switch.)
EOF
      ;;
    rollback)
      cat <<'EOF'
Usage: localai update --rollback

Return to the versions the last update replaced. Run it again to return to the
newer ones. (Older name: localai rollback.)
EOF
      ;;
    version)
      cat <<'EOF'
Usage: localai version

Show the LocalAI, llama.cpp and llama-swap versions and the install location.
EOF
      ;;
    update)
      cat <<'EOF'
Usage: localai update [--check] [--no-start] [--all] [--rollback]

Update llama.cpp, llama-swap and the helper scripts, then restart LocalAI. If
the restarted service does not become ready, the previous versions come back.

  --check      Only report installed and latest versions; change nothing
  --no-start   Leave LocalAI stopped after updating
  --all        Update every installed backend, not just the active one
  --rollback   Return to the versions the last update replaced
EOF
      ;;
    uninstall)
      cat <<'EOF'
Usage: localai uninstall [--dir PATH] [--remove-models] [--remove-llama-swap] [--force]

Remove the LocalAI service and helper files. Models are kept unless you add
--remove-models; --force skips the confirmation.
EOF
      ;;
    *)
      return 1
      ;;
  esac
}

# command_wants_help COMMAND ARGS...: true when the user asked for the usage of
# COMMAND instead of running it. -h/--help always counts; a lone "help" counts
# for commands that take no free-text argument.
command_wants_help() {
  local command="$1"
  shift
  case "${1:-}" in
    -h|--help) return 0 ;;
    help)
      [ "$#" -eq 1 ] || return 1
      case "$command" in
        start|stop|restart|reload|status|autostart|logs|models|doctor|check|version|update|rollback|uninstall|connect|menu) return 0 ;;
      esac
      ;;
  esac
  return 1
}

# usage_error COMMAND MESSAGE: report a mistake in the arguments (exit status
# 2, like an unknown command) and point at the command's help.
usage_error() {
  echo "Error: $2" >&2
  echo "Try: localai $1 --help" >&2
  exit 2
}

# reject_extra_args COMMAND ARGS...: for commands that take no arguments.
reject_extra_args() {
  local command="$1"
  shift
  [ "$#" -eq 0 ] || usage_error "$command" "unexpected argument: $1"
}

# suggest_command WORD: print the command closest to a mistyped WORD (at most
# two edits away); status 1 when nothing is close.
suggest_command() {
  local word="$1" candidate distance best="" best_distance=3

  for candidate in $LOCALAI_COMMAND_NAMES; do
    distance="$(awk -v a="$word" -v b="$candidate" 'BEGIN {
      la = length(a); lb = length(b)
      for (i = 0; i <= la; i++) d[i, 0] = i
      for (j = 0; j <= lb; j++) d[0, j] = j
      for (i = 1; i <= la; i++)
        for (j = 1; j <= lb; j++) {
          cost = (substr(a, i, 1) == substr(b, j, 1)) ? 0 : 1
          m = d[i - 1, j] + 1
          if (d[i, j - 1] + 1 < m) m = d[i, j - 1] + 1
          if (d[i - 1, j - 1] + cost < m) m = d[i - 1, j - 1] + cost
          if (i > 1 && j > 1 && substr(a, i, 1) == substr(b, j - 1, 1) && substr(a, i - 1, 1) == substr(b, j, 1) && d[i - 2, j - 2] + 1 < m) m = d[i - 2, j - 2] + 1
          d[i, j] = m
        }
      print d[la, lb]
    }')"
    if [ "$distance" -lt "$best_distance" ]; then
      best="$candidate"
      best_distance="$distance"
    fi
  done
  [ -n "$best" ] || return 1
  printf '%s\n' "$best"
}

fail() {
  echo "Error: $*" >&2
  exit 1
}

print_service_details() {
  local method="$1"

  echo "LocalAI service details:"
  echo "  method: $method"
  echo "  service: $LOCALAI_SERVICE_NAME"
  echo "  service file: $SERVICE_FILE"
  echo "  install dir: $AI_DIR"
  echo "  API: http://${LOCALAI_LISTEN_HOST}:$([ -f "$PORT_FILE" ] && cat "$PORT_FILE" || printf '%s' "$LOCALAI_DEFAULT_PORT")"
  echo "  log: $LOG_FILE"
}

pid_status() {
  local pid command port

  port="$([ -f "$PORT_FILE" ] && cat "$PORT_FILE" || printf '%s' "$LOCALAI_DEFAULT_PORT")"
  if [ -f "$PID_FILE" ]; then
    pid="$(<"$PID_FILE")"
    if pid_file_matches_process "$PID_FILE" "$PID_START_FILE"; then
      command="$(ps -p "$pid" -o comm= 2>/dev/null || true)"
      if [[ "$command" == *llama-swap* ]]; then
        echo "LocalAI process: running (llama-swap PID $pid)"
      else
        echo "LocalAI process: stale PID file; PID $pid belongs to ${command:-another process}"
      fi
    else
      echo "LocalAI process: not running; stale PID file exists at $CONF_DIR/$LOCALAI_PID_FILE"
    fi
  else
    echo "LocalAI process: not running (no PID file)"
  fi
  echo "API: http://${LOCALAI_LISTEN_HOST}:$port"
  if port_is_listening "$port"; then
    echo "Port: listening"
  else
    echo "Port: not listening"
  fi
}

api_base_url() {
  api_base_url_for_port_file "$PORT_FILE"
}

# require_api_running: stop with a clear message instead of a curl error when
# the service is not up.
require_api_running() {
  api_responds || fail "LocalAI is not running (nothing answers at $(api_base_url)). Start it with 'localai start'."
}

require_api_tools() {
  command -v curl >/dev/null 2>&1 || fail "curl is required for model load/unload commands"
  command -v jq >/dev/null 2>&1 || fail "jq is required for model load/unload commands"
}
