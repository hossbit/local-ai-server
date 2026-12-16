# shellcheck shell=bash disable=SC2154

reload_model_ids() {
  local file="$1"

  [ -f "$file" ] || return 0
  sed -n 's/^  "\(.*\)":$/\1/p' "$file" | LC_ALL=C sort
}

reload_report_model_diff() {
  local old_file="$1" new_file="$2"
  local old_ids new_ids added removed

  old_ids="$(reload_model_ids "$old_file")"
  new_ids="$(reload_model_ids "$new_file")"

  # LC_ALL=C keeps comm's ordering check consistent with the LC_ALL=C sort
  # above; locale-aware collation (e.g. en_US.UTF-8) can order mixed-case
  # model names in a way comm's own locale-aware check then rejects as
  # "not in sorted order".
  added="$(LC_ALL=C comm -13 <(grep -v '^$' <<<"$old_ids") <(grep -v '^$' <<<"$new_ids"))"
  removed="$(LC_ALL=C comm -23 <(grep -v '^$' <<<"$old_ids") <(grep -v '^$' <<<"$new_ids"))"

  if [ -n "$added" ]; then
    echo "  Added:"
    while IFS= read -r model; do
      [ -n "$model" ] && echo "    + $model"
    done <<<"$added"
  fi
  if [ -n "$removed" ]; then
    echo "  Removed:"
    while IFS= read -r model; do
      [ -n "$model" ] && echo "    - $model"
    done <<<"$removed"
  fi
}

reload_cmd() {
  local rebuild candidate candidate_keys config_same=0 keys_same=0

  [ "$#" -eq 0 ] || usage_error reload "unexpected argument: $1"

  rebuild="$BIN_DIR/rebuild-config.sh"
  [ -x "$rebuild" ] || fail "missing helper: $rebuild"

  candidate="$(mktemp "${TMPDIR:-/tmp}/localai-reload.XXXXXX")"
  candidate_keys="$(mktemp "${TMPDIR:-/tmp}/localai-reload-keys.XXXXXX")"
  # shellcheck disable=SC2064
  trap "rm -f '$candidate' '$candidate_keys'" EXIT

  "$rebuild" "$candidate" "$candidate_keys" >/dev/null

  [ -f "$CONFIG" ] && diff -q "$CONFIG" "$candidate" >/dev/null 2>&1 && config_same=1
  if [ -f "$KEYS_FILE" ] || [ -f "$candidate_keys" ]; then
    [ -f "$KEYS_FILE" ] && [ -f "$candidate_keys" ] &&
      diff -q "$KEYS_FILE" "$candidate_keys" >/dev/null 2>&1 && keys_same=1
  else
    keys_same=1
  fi

  if [ "$config_same" -eq 1 ] && [ "$keys_same" -eq 1 ]; then
    echo "No model changes detected in $MODELS_DIR; config.yaml is already up to date."
    echo "LocalAI was not restarted."
    return 0
  fi

  local model_diff
  model_diff="$(reload_report_model_diff "$CONFIG" "$candidate")"
  if [ -n "$model_diff" ]; then
    echo "Model changes detected:"
    printf '%s\n' "$model_diff"
  elif [ "$config_same" -eq 0 ]; then
    echo "Configuration changes detected (model settings or LocalAI settings; no models added or removed)."
  else
    echo "API key changes detected."
  fi
  echo
  # A stopped service stays stopped: write the new configuration so the next
  # start uses it, instead of `restart` starting it unasked.
  if ! localai_service_running; then
    "$rebuild" >/dev/null
    echo "LocalAI is not running; the configuration was updated."
    echo "Start it with: localai start"
    return 0
  fi
  service_cmd restart
}

update_cmd() {
  if [ "${1:-}" = "--rollback" ]; then
    shift
    rollback_cmd "$@"
    return
  fi
  local updater="$BIN_DIR/update-local-ai.sh"
  [ -x "$updater" ] || updater="$SCRIPT_DIR/update-local-ai.sh"
  [ -x "$updater" ] || fail "missing updater: $BIN_DIR/update-local-ai.sh"
  "$updater" "$@"
}

version_cmd() {
  local backend="" version_tag=""

  echo "LocalAI: $LOCALAI_VERSION"
  echo "Install directory: $AI_DIR"

  [ -f "$CONF_DIR/$LOCALAI_BACKEND_FILE" ] && backend="$(<"$CONF_DIR/$LOCALAI_BACKEND_FILE")"

  if [ -x "$BIN_DIR/llama-server" ]; then
    # Show the canonical installed build tag (e.g. b11223) rather than
    # llama-server's raw "version: 0.5.0-dev (build N, commit ...)" label.
    # Fall back to the raw line only if the tag can't be derived (e.g. a
    # missing backend marker), so this never regresses to printing nothing.
    version_tag="$(llama_cpp_display_tag "$backend")"
    [ -n "$version_tag" ] || version_tag="$(llama_cpp_display_version "$backend")"
    echo "llama.cpp: $version_tag"
  else
    echo "llama.cpp: not installed"
  fi

  if [ -n "$backend" ]; then
    echo "llama.cpp backend: $backend"
  fi

  if [ -x "$LLAMA_SWAP_BIN" ]; then
    "$LLAMA_SWAP_BIN" --version 2>&1 | awk 'NR == 1 {sub(/^version: /, ""); print "llama-swap: " $0; exit}' || true
  else
    echo "llama-swap: not installed"
  fi

  if [ -f "$CONF_DIR/${LOCALAI_MANIFEST_FILE:-installed.json}" ]; then
    echo "Install record: $CONF_DIR/${LOCALAI_MANIFEST_FILE:-installed.json}"
  fi
  if localai_snapshot_has_content "$(localai_previous_dir)"; then
    echo "Rollback: available ('localai update --rollback')"
  fi
}

localai_service_running() {
  pid_file_matches_process "$PID_FILE" "$PID_START_FILE" && return 0
  has_user_service && systemctl --user is-active --quiet "$SERVICE_UNIT"
}

# rollback_cmd: swap the llama.cpp backend(s) and llama-swap kept by the last
# successful `localai update` with the live ones. Swapping means running it
# again returns to the newer versions. If an update was interrupted before
# it could finish, its snapshot (the exact pre-update state) is used instead.
rollback_cmd() {
  local snap pending was_running=0

  [ "$#" -eq 0 ] || usage_error rollback "unexpected argument: $1"
  snap="$(localai_previous_dir)"
  pending="$snap.pending"
  if [ -d "$pending" ]; then
    echo "An earlier update did not finish; restoring the versions from before it."
    snap="$pending"
  fi
  if ! localai_snapshot_has_content "$snap"; then
    fail "no previous version is available to roll back to.
A rollback point is kept after each successful 'localai update' that replaced
llama.cpp or llama-swap (unless LOCALAI_KEEP_PREVIOUS=0)."
  fi

  echo "Current versions:"
  localai_describe_install | sed 's/^/  /'
  if [ -f "$snap/info" ]; then
    echo "Restoring versions saved $(sed -n 's/^created=//p' "$snap/info" | head -n1):"
    sed -n 's/^component=/  /p' "$snap/info"
  else
    echo "Restoring the saved versions."
  fi
  echo

  if localai_service_running; then
    was_running=1
    service_cmd stop
  fi

  localai_snapshot_swap "$snap" ||
    fail "some components could not be restored; the saved files remain in $snap"

  if [ "$was_running" -eq 1 ] && ! service_cmd start; then
    echo "Error: LocalAI did not become ready with the restored versions; switching back." >&2
    service_cmd stop >/dev/null 2>&1 || true
    localai_snapshot_swap "$snap" || true
    service_cmd start || true
    fail "rollback failed; the versions that were active before are running again"
  fi

  if [ "$snap" = "$pending" ]; then
    # It now holds the half-installed components of the interrupted update.
    rm -rf -- "$pending"
    echo "Recovered the installation from before the interrupted update."
  else
    echo "Rollback complete. Run 'localai update --rollback' again to return to the newer versions."
  fi
  echo
  version_cmd
}

uninstall_cmd() {
  local uninstaller="$BIN_DIR/uninstall-local-ai.sh"
  [ -x "$uninstaller" ] || uninstaller="$SCRIPT_DIR/uninstall-local-ai.sh"
  [ -x "$uninstaller" ] || fail "missing uninstaller: $BIN_DIR/uninstall-local-ai.sh"
  "$uninstaller" "$@"
}
