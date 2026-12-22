# shellcheck shell=bash disable=SC2153,SC2154
# localai connect and localai menu: easier ways into the server.

connect_usage() {
  cat <<'USAGE'
Usage: localai connect [curl|python|opencode] [--model MODEL]

Print the API address and ready-to-paste client setup. Without a client name,
all three are shown. Your API key is never printed; the examples read it from
the LOCALAI_API_KEY environment variable.
USAGE
}

# The printed examples keep $ names literal on purpose.
# shellcheck disable=SC2016,SC1003
connect_cmd() {
  local client="" model="" base id type auth=0 registry first=1
  local -a chat=()

  while [ "$#" -gt 0 ]; do
    case "$1" in
      curl|python|opencode)
        [ -z "$client" ] || usage_error connect "choose one client"
        client="$1"
        ;;
      --model)
        [ "$#" -ge 2 ] || usage_error connect "missing value for --model"
        model="$2"
        shift
        ;;
      *) usage_error connect "unexpected argument: $1" ;;
    esac
    shift
  done

  if [ -n "$model" ]; then
    id="$(model_entry "$model")" || fail "model not found: $model"
    model="${id%%$'\t'*}"
  fi
  while IFS=$'\t' read -r id _; do
    [ -n "$id" ] || continue
    type="$(localai_model_type "$id")"
    [ "$type" != chat ] || chat+=("$id")
  done < <(localai_model_entries "$MODELS_DIR" 2>/dev/null)
  [ -n "$model" ] || model="${chat[0]:-MODEL_ID}"
  [ "${#chat[@]}" -gt 0 ] || chat=("$model")

  base="$(api_base_url)/v1"
  registry="$(api_key_registry_path)"
  if [ -f "$registry" ] && api_key_active_secrets "$registry" | grep . >/dev/null; then
    auth=1
  fi

  echo "API address: $base"
  echo "Model:       $model"
  if [ "$auth" -eq 1 ]; then
    echo "API key:     required. Put yours in LOCALAI_API_KEY"
    echo "             ('localai key create NAME' makes a new one)"
  else
    echo "API key:     not needed; clients that insist on one accept any text"
  fi

  if [ -z "$client" ] || [ "$client" = curl ]; then
    echo
    echo "# curl"
    echo "curl $base/chat/completions \\"
    [ "$auth" -eq 0 ] || echo '  -H "Authorization: Bearer $LOCALAI_API_KEY" \'
    echo "  -H 'Content-Type: application/json' \\"
    echo "  -d '{\"model\": \"$model\", \"messages\": [{\"role\": \"user\", \"content\": \"Hello\"}]}'"
  fi

  if [ -z "$client" ] || [ "$client" = python ]; then
    echo
    echo "# Python (pip install openai)"
    [ "$auth" -eq 0 ] || echo "import os"
    echo "from openai import OpenAI"
    echo
    if [ "$auth" -eq 1 ]; then
      echo "client = OpenAI(base_url=\"$base\", api_key=os.environ[\"LOCALAI_API_KEY\"])"
    else
      echo "client = OpenAI(base_url=\"$base\", api_key=\"none\")"
    fi
    echo "reply = client.chat.completions.create("
    echo "    model=\"$model\", messages=[{\"role\": \"user\", \"content\": \"Hello\"}])"
    echo "print(reply.choices[0].message.content)"
  fi

  if [ -z "$client" ] || [ "$client" = opencode ]; then
    echo
    echo "# OpenCode (opencode.json)"
    echo '{'
    echo '  "$schema": "https://opencode.ai/config.json",'
    echo '  "provider": {'
    echo '    "localai": {'
    echo '      "npm": "@ai-sdk/openai-compatible",'
    echo '      "name": "LocalAI",'
    if [ "$auth" -eq 1 ]; then
      echo "      \"options\": { \"baseURL\": \"$base\", \"apiKey\": \"{env:LOCALAI_API_KEY}\" },"
    else
      echo "      \"options\": { \"baseURL\": \"$base\" },"
    fi
    echo '      "models": {'
    for id in "${chat[@]}"; do
      [ "$first" -eq 1 ] || printf ',\n'
      printf '        "%s": { "name": "%s" }' "$id" "$id"
      first=0
    done
    printf '\n      }\n    }\n  }\n}\n'
  fi
}

menu_usage() {
  cat <<'USAGE'
Usage: localai menu

A numbered menu of the common tasks, so you can pick a command and a model
instead of typing their names. Needs an interactive terminal.
USAGE
}

# menu_pick_model: ask for a model by number and print its ID on stdout.
menu_pick_model() {
  local id choice i
  local -a ids=()

  while IFS=$'\t' read -r id _; do
    [ -z "$id" ] || ids+=("$id")
  done < <(localai_model_entries "$MODELS_DIR" 2>/dev/null)
  if [ "${#ids[@]}" -eq 0 ]; then
    echo "No models yet; add one first." >&2
    return 1
  fi
  for ((i = 0; i < ${#ids[@]}; i++)); do
    printf '  %2d) %s\n' "$((i + 1))" "${ids[i]}" >&2
  done
  read -r -p "Model number (Enter to cancel): " choice || return 1
  [[ "$choice" =~ ^[0-9]{1,4}$ ]] && ((10#$choice >= 1 && 10#$choice <= ${#ids[@]})) || return 1
  printf '%s\n' "${ids[10#$choice - 1]}"
}

menu_cmd() {
  local choice model value
  local -a run

  [ "$#" -eq 0 ] || usage_error menu "unexpected argument: $1"
  [ -t 0 ] || fail "localai menu needs an interactive terminal; see 'localai help'"

  while true; do
    cat <<'MENU'

LocalAI menu
  Models    1) List       2) Add        3) Settings   4) Remove
            5) Load       6) Unload    16) Search    17) Keep loaded
  Server    7) Status     8) Start      9) Stop      10) Reload
           11) Logs
  Connect  12) Client setup            13) Web dashboard
  System   14) Doctor    15) Update check
            q) Quit
MENU
    read -r -p "Choose: " choice || break
    run=()
    case "$choice" in
      1) run=(models) ;;
      2)
        read -r -p "File, folder or ORG/REPO:QUANT: " value || break
        [ -z "$value" ] || run=(add "$value")
        ;;
      3)
        if model="$(menu_pick_model)"; then
          "$SCRIPT_PATH" config "$model" || true
          read -r -p "Setting to change as key=value (Enter to skip): " value || break
          [ -z "$value" ] || run=(config "$model" "$value")
        fi
        ;;
      4) if model="$(menu_pick_model)"; then run=(remove "$model"); fi ;;
      5) if model="$(menu_pick_model)"; then run=(load "$model"); fi ;;
      6) if model="$(menu_pick_model)"; then run=(unload "$model"); fi ;;
      7) run=(status) ;;
      8) run=(start) ;;
      9) run=(stop) ;;
      10) run=(reload) ;;
      11) run=(logs --no-follow) ;;
      12) run=(connect) ;;
      13) run=(ui) ;;
      14) run=(doctor) ;;
      15) run=(update --check) ;;
      16)
        read -r -p "Search for: " value || break
        [ -z "$value" ] || run=(search "$value")
        ;;
      17) if model="$(menu_pick_model)"; then run=(config "$model" keep_loaded=1); fi ;;
      q|Q) break ;;
      '') ;;
      *) echo "No such choice: $choice" ;;
    esac
    # A separate process, so a failed command returns to the menu.
    if [ "${#run[@]}" -gt 0 ]; then
      echo
      "$SCRIPT_PATH" "${run[@]}" || true
    fi
  done
}
