# shellcheck shell=bash disable=SC2153,SC2154
# localai remove and localai config: manage one installed model.

# model_entry NAME: print "id<TAB>relative path<TAB>path" of an installed model.
model_entry() {
  local wanted="$1" id rel path

  while IFS=$'\t' read -r id rel path; do
    [ -n "$id" ] || continue
    if [ "$id" = "$wanted" ] || [ "${rel%.[gG][gG][uU][fF]}" = "$wanted" ]; then
      printf '%s\t%s\t%s\n' "$id" "$rel" "$path"
      return 0
    fi
  done < <(localai_model_entries "$MODELS_DIR" 2>/dev/null)

  return 1
}

remove_usage() {
  cat <<'USAGE'
Usage: localai remove MODEL [-y|--yes]

Remove a model from the models folder. For a linked model only the link is
removed and your files stay. Real files (downloads) are deleted, after asking.

  -y, --yes   Delete without asking
USAGE
}

remove_cmd() {
  local target="" yes=0 entry id rel path dir="" other others=0 file bytes=0 answer=""
  local prefix total i shard
  local -a files=()

  while [ "$#" -gt 0 ]; do
    case "$1" in
      -y|--yes) yes=1 ;;
      -*) usage_error remove "unexpected argument: $1" ;;
      *)
        [ -z "$target" ] || usage_error remove "unexpected argument: $1"
        target="$1"
        ;;
    esac
    shift
  done
  [ -n "$target" ] || usage_error remove "missing model name"

  entry="$(model_entry "$target")" || fail "model not found: $target (run 'localai models' for the names)"
  IFS=$'\t' read -r id rel path <<<"$entry"

  if [[ "$rel" == */* ]]; then
    dir="$MODELS_DIR/${rel%/*}"
    while IFS=$'\t' read -r _ other _; do
      [ "$other" = "$rel" ] || [ "${other%/*}" != "${rel%/*}" ] || others=$((others + 1))
    done < <(localai_model_entries "$MODELS_DIR" 2>/dev/null)
  fi

  if [ -n "$dir" ] && [ -L "$dir" ]; then
    # Deleting inside a linked folder would delete the originals.
    [ "$others" -eq 0 ] ||
      fail "$dir is a linked folder with other models; remove the link or the file yourself"
    files=("$dir")
  else
    if gguf_split_parts "${path##*/}"; then
      prefix="${BASH_REMATCH[1]}"
      total="${BASH_REMATCH[3]}"
      for ((i = 1; i <= 10#$total; i++)); do
        printf -v shard "%s/%s-%0${#total}d-of-%s.%s" "${path%/*}" "$prefix" "$i" "$total" "${BASH_REMATCH[4]#.}"
        if [ -e "$shard" ] || [ -L "$shard" ]; then files+=("$shard"); fi
      done
    else
      files=("$path")
    fi
    # The projector goes with the last model of its folder.
    if [ -n "$dir" ] && [ "$others" -eq 0 ]; then
      while IFS= read -r file; do
        ! gguf_model_file_is_mmproj "${file##*/}" || files+=("$file")
      done < <(find "$dir" -maxdepth 1 -iname '*.gguf' 2>/dev/null)
    fi
  fi

  for file in "${files[@]}"; do
    if [ ! -L "$file" ]; then
      bytes=$((bytes + $(stat -c %s "$file")))
    fi
  done

  if [ "$bytes" -gt 0 ] && [ "$yes" -ne 1 ]; then
    echo "This permanently deletes $(format_bytes_gib "$bytes"):"
    for file in "${files[@]}"; do
      [ -L "$file" ] || echo "  $file"
    done
    [ -t 0 ] || fail "not removed; add --yes to delete without asking"
    read -r -p "Delete? [y/N] " answer
    case "$answer" in y|Y|yes) ;; *) echo "Nothing removed."; return 0 ;; esac
  fi

  # Free the memory first; a stopped service is fine.
  if api_responds; then
    unload_one_model "$id" >/dev/null 2>&1 || true
  fi

  rm -f -- "${files[@]}"
  [ -z "$dir" ] || [ -L "$dir" ] || rmdir -- "$dir" 2>/dev/null || true

  if [ "$bytes" -gt 0 ]; then
    echo "Removed $id and freed $(format_bytes_gib "$bytes")."
  else
    echo "Removed the link for $id. The original files were not touched."
  fi
  file="$CONF_DIR/$LOCALAI_MODELS_OVERRIDE_SUBDIR/$id.conf"
  [ ! -f "$file" ] || echo "Its settings are kept in $file"
  echo "Apply it with: localai reload"
}

# Settings `localai config` can change, with the values each one accepts.
config_keys() {
  cat <<'KEYS'
CTX_SIZE         positive      Context length in tokens
N_GPU_LAYERS     layers        Layers on the GPU: a number, auto or all
TTL              number        Seconds idle before unloading (0 = never)
PARALLEL         positive      Requests served at once
THREADS          number        CPU threads (0 = automatic)
BATCH_SIZE       positive      Batch size
UBATCH_SIZE      positive      Physical batch size
FLASH_ATTN       bool          Flash attention: 0 or 1
CACHE_TYPE_K     word          KV cache type for keys, e.g. f16 or q8_0
CACHE_TYPE_V     word          KV cache type for values
SET_TEMPERATURE  temperature   Force this temperature (0 to 2)
SET_TOP_P        fraction      Force this top_p (0 to 1)
ALIASES          aliases       Other names for the model, comma separated
MODEL_TYPE       type          chat, completion, embedding or reranking
MMPROJ           file          Vision projector file
MLOCK            bool          Lock the model in RAM: 0 or 1
NO_MMAP          bool          Disable memory mapping: 0 or 1
KEEP_LOADED      bool          Stay loaded while other models load: 0 or 1
KEYS
}

config_usage() {
  cat <<'USAGE'
Usage: localai config MODEL                  Show the model's settings
       localai config MODEL KEY=VALUE ...    Change settings
       localai config MODEL KEY=             Back to the default
       localai config MODEL --reset          Remove all of the model's settings

Keys (upper or lower case):
USAGE
  config_keys | sed -E 's/^([A-Z_]+) +[a-z]+ +/\1\t/' | awk -F'\t' '{ printf "  %-16s %s\n", tolower($1), $2 }'
}

config_value_ok() {
  local kind="$1" value="$2"

  case "$kind" in
    number) [[ "$value" =~ ^[0-9]{1,9}$ ]] ;;
    positive) [[ "$value" =~ ^[1-9][0-9]{0,8}$ ]] ;;
    layers) [[ "$value" =~ ^([0-9]{1,9}|auto|all)$ ]] ;;
    bool) [[ "$value" =~ ^[01]$ ]] ;;
    word) [[ "$value" =~ ^[A-Za-z0-9_]+$ ]] ;;
    temperature) [[ "$value" =~ ^([01](\.[0-9]+)?|2(\.0+)?)$ ]] ;;
    fraction) [[ "$value" =~ ^(0(\.[0-9]+)?|1(\.0+)?)$ ]] ;;
    aliases) [[ "$value" =~ ^[A-Za-z0-9._:/,-]+$ ]] ;;
    type) [[ "$value" =~ ^(chat|completion|embedding|reranking)$ ]] ;;
    file) [ -f "$value" ] ;;
  esac
}

# config_show ID FILE: the saved settings, then what llama-swap will run.
config_show() {
  local id="$1" file="$2" block=""

  echo "$id"
  echo
  if [ -s "$file" ]; then
    echo "Your settings ($file):"
    sed 's/^/  /' "$file"
  else
    echo "Your settings: none; everything uses the defaults."
  fi
  if [ -f "$CONFIG" ]; then
    block="$(awk -v key="  \"$id\":" '
      $0 == key { found = 1; next }
      found && (/^  "/ || /^[^ ]/) { exit }
      found && !/# localai-model-type:/ && !/^[[:space:]]*(proxy:|$)/ { print }
    ' "$CONFIG")"
  fi
  if [ -n "$block" ]; then
    echo
    echo "In use (from $CONFIG):"
    printf '%s\n' "$block"
  fi
  echo
  echo "Change with: localai config $id ctx_size=8192   (keys: localai config --help)"
}

config_cmd() {
  local entry id file arg key value kind tmp backup="" candidate candidate_keys error=""

  [ "$#" -gt 0 ] || usage_error config "missing model name"
  entry="$(model_entry "$1")" || fail "model not found: $1 (run 'localai models' for the names)"
  id="${entry%%$'\t'*}"
  shift
  file="$CONF_DIR/$LOCALAI_MODELS_OVERRIDE_SUBDIR/$id.conf"

  if [ "$#" -eq 0 ]; then
    config_show "$id" "$file"
    return 0
  fi

  # Check every argument before touching the file.
  if [ "$1" != "--reset" ] || [ "$#" -ne 1 ]; then
    for arg; do
      [[ "$arg" == *=* ]] || usage_error config "expected KEY=VALUE, got: $arg"
      key="${arg%%=*}"
      key="${key^^}"
      value="${arg#*=}"
      kind="$(config_keys | awk -v k="$key" '$1 == k { print $2 }')"
      [ -n "$kind" ] || usage_error config "unknown setting: ${arg%%=*}"
      [ -z "$value" ] || config_value_ok "$kind" "$value" ||
        usage_error config "invalid value for ${key,,}: $value"
    done
  fi

  mkdir -p "$(dirname "$file")"
  if [ -f "$file" ]; then
    backup="$(mktemp "$file.XXXXXX")"
    cp -p -- "$file" "$backup"
  fi

  if [ "$1" = "--reset" ]; then
    rm -f -- "$file"
  else
    for arg; do
      key="${arg%%=*}"
      key="${key^^}"
      value="${arg#*=}"
      tmp="$(mktemp "$file.XXXXXX")"
      [ ! -f "$file" ] || grep -vE "^[[:space:]]*$key=" "$file" > "$tmp" || true
      # The file is sourced by bash, so the value is quoted.
      [ -z "$value" ] || printf '%s=%q\n' "$key" "$value" >> "$tmp"
      mv -f -- "$tmp" "$file"
    done
    [ -s "$file" ] || rm -f -- "$file"
  fi

  # Let the config generator judge the result before it can break a restart.
  if [ -x "$BIN_DIR/rebuild-config.sh" ]; then
    candidate="$(mktemp "${TMPDIR:-/tmp}/localai-config.XXXXXX")"
    candidate_keys="$(mktemp "${TMPDIR:-/tmp}/localai-config-keys.XXXXXX")"
    if ! error="$("$BIN_DIR/rebuild-config.sh" "$candidate" "$candidate_keys" 2>&1 >/dev/null)"; then
      if [ -n "$backup" ]; then mv -f -- "$backup" "$file"; else rm -f -- "$file"; fi
      rm -f -- "$candidate" "$candidate_keys"
      printf '%s\n' "$error" >&2
      fail "settings not changed"
    fi
    rm -f -- "$candidate" "$candidate_keys"
  fi
  [ -z "$backup" ] || rm -f -- "$backup"

  echo "Saved settings for $id."
  echo "Apply them with: localai reload"
}
