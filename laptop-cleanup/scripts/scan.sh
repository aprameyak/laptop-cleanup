#!/usr/bin/env bash
set -u

STALE_DAYS="${STALE_DAYS:-90}"
SEARCH_DEPTH="${SEARCH_DEPTH:-5}"
AGED_LIMIT="${AGED_LIMIT:-200}"

case "$(uname -s)" in
  Darwin) OS=mac ;;
  Linux) OS=linux ;;
  *)
    echo "unsupported system: $(uname -s). Use WSL on Windows." >&2
    exit 2
    ;;
esac

[ "$(id -u)" -eq 0 ] && { echo "refusing to run as root" >&2; exit 2; }
[ -n "${HOME:-}" ] && [ -d "$HOME" ] || { echo "HOME is not set" >&2; exit 2; }

kb() {
  du -sk "$1" 2>/dev/null | cut -f1
}

emit() {
  local class="$1" mode="$2" label="$3" path="$4" size
  [ -e "$path" ] || return 0
  size=$(kb "$path")
  [ -n "$size" ] || return 0
  printf '%s\t%s\t%s\t%s\t%s\n' "$size" "$class" "$mode" "$label" "$path"
}

collect() {
  emit safe contents "npm cache" "$HOME/.npm/_cacache"
  emit safe contents "Gradle caches" "$HOME/.gradle/caches"
  emit safe contents "Cargo registry cache" "$HOME/.cargo/registry/cache"
  emit safe contents "User cache" "$HOME/.cache"
  emit safe contents "Go module cache" "$HOME/go/pkg/mod/cache"

  if [ "$OS" = mac ]; then
    emit safe contents "User caches" "$HOME/Library/Caches"
    emit safe contents "User logs" "$HOME/Library/Logs"
    emit safe contents "Xcode DerivedData" "$HOME/Library/Developer/Xcode/DerivedData"
    emit safe contents "Trash" "$HOME/.Trash"
  else
    emit safe contents "Trash" "$HOME/.local/share/Trash/files"
    emit safe contents "Thumbnails" "$HOME/.thumbnails"
  fi

  if [ -d "$HOME/Downloads" ]; then
    find "$HOME/Downloads" -mindepth 1 -maxdepth 1 -mtime +"$STALE_DAYS" 2>/dev/null | head -n "$AGED_LIMIT" | while IFS= read -r f; do
      emit aged self "Old download" "$f"
    done
  fi

  find "$HOME" -maxdepth "$SEARCH_DEPTH" -type d \
    \( \( -name '.*' ! -name '.venv' \) -o -name Library -o -name Applications -o -name AppData -o -name snap \) -prune -o \
    -type d \( -name node_modules -o -name .venv -o -name venv -o -name target \) -mtime +"$STALE_DAYS" -print -prune 2>/dev/null |
  head -n 100 | while IFS= read -r d; do
    base=$(basename "$d")
    parent=$(dirname "$d")
    case "$base" in
      node_modules) [ -f "$parent/package.json" ] || continue ;;
      .venv|venv) [ -f "$d/pyvenv.cfg" ] || continue ;;
      target) [ -f "$parent/Cargo.toml" ] || [ -f "$parent/pom.xml" ] || continue ;;
    esac
    emit artifact self "Project $base" "$d"
  done

  for d in "$HOME"/* "$HOME"/.[!.]*; do
    [ -d "$d" ] && [ ! -L "$d" ] && emit unknown none "Large folder" "$d"
  done | sort -rn | head -n 10
}

df -k "$HOME" | awk 'NR==2 {printf "#disk\ttotal_kb=%s\tused_kb=%s\tfree_kb=%s\n", $2, $3, $4}'
collect | awk -F'\t' '$2 != "unknown" { seen[$5] = 1 } { row[NR] = $0; cls[NR] = $2; pth[NR] = $5 } END { for (i = 1; i <= NR; i++) if (!(cls[i] == "unknown" && pth[i] in seen)) print row[i] }' | sort -t "$(printf '\t')" -k1,1 -rn
