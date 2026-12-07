#!/usr/bin/env bash
set -u

APPLY=0
CLASSES="safe,aged,artifact"

while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --classes) shift; CLASSES="${1:-}" ;;
    *) echo "usage: clean.sh [--apply] [--classes safe,aged,artifact] < scan-output" >&2; exit 2 ;;
  esac
  shift
done

[ "$(id -u)" -eq 0 ] && { echo "refusing to run as root" >&2; exit 2; }
HOME_R=$(cd -P "${HOME:-/nonexistent}" 2>/dev/null && pwd) || { echo "HOME is not valid" >&2; exit 2; }

PROTECTED="Documents Desktop Pictures Movies Music Public Library/Mail Library/Messages Library/Keychains Library/Application\ Support Library/Mobile\ Documents Library/CloudStorage Library/Safari .ssh .gnupg .aws .kube .docker .config/gcloud .local/share/keyrings Dropbox Google\ Drive OneDrive iCloud"

cleared_kb=0
cleared=0
skipped=0
failed=0
held=0
LOG_DIR="$HOME_R/.laptop-cleanup"

deny() {
  echo "skip   $1  ($2)"
  skipped=$((skipped + 1))
}

allowed() {
  local item="$1" parent base full rel p
  parent=$(cd -P "$(dirname "$item")" 2>/dev/null && pwd) || return 1
  base=$(basename "$item")
  full="$parent/$base"

  case "$full" in "$HOME_R"/*) ;; *) REASON="outside home"; return 1 ;; esac
  rel="${full#"$HOME_R"/}"
  case "$rel" in */*) ;; *) REASON="too close to home root"; return 1 ;; esac

  case "$base" in
    .env|.env.*|*.pem|*.key|id_rsa*|id_ed25519*|*.kdbx) REASON="credential file"; return 1 ;;
  esac

  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$rel/" in "$p"/*) REASON="protected: $p"; return 1 ;; esac
    case "$p/" in "$rel"/*) REASON="contains protected: $p"; return 1 ;; esac
  done <<PROT
$(eval "printf '%s\n' $PROTECTED")
PROT

  if command -v git >/dev/null 2>&1 && git -C "$parent" ls-files --error-unmatch -- "$base" >/dev/null 2>&1; then
    REASON="tracked by git"
    return 1
  fi
  return 0
}

remove() {
  local item="$1" size
  REASON=""
  if ! allowed "$item"; then
    deny "$item" "${REASON:-unresolvable}"
    return
  fi
  size=$(du -sk "$item" 2>/dev/null | cut -f1)
  size="${size:-0}"
  if [ "$APPLY" -eq 0 ]; then
    echo "would  $item  (${size} KB)"
    cleared_kb=$((cleared_kb + size))
    cleared=$((cleared + 1))
    return
  fi
  if rm -rf -- "$item" 2>/dev/null && [ ! -e "$item" ]; then
    echo "gone   $item  (${size} KB)"
    mkdir -p "$LOG_DIR" 2>/dev/null && printf '%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$size" "$item" >> "$LOG_DIR/log.tsv"
    cleared_kb=$((cleared_kb + size))
    cleared=$((cleared + 1))
  else
    echo "fail   $item"
    failed=$((failed + 1))
  fi
}

TAB=$(printf '\t')
while IFS="$TAB" read -r size class mode label path conf gate approved; do
  case "$size" in '#'*|'') continue ;; esac
  [ -n "$path" ] || continue
  case ",$CLASSES," in *",$class,"*) ;; *) continue ;; esac
  [ "$class" = unknown ] && continue
  case "$gate:$approved" in
    auto:*|ask:yes) ;;
    *) held=$((held + 1)); continue ;;
  esac
  [ -e "$path" ] || continue

  case "$mode" in
    self)
      remove "$path"
      ;;
    contents)
      [ -d "$path" ] && [ ! -L "$path" ] || continue
      while IFS= read -r -d '' child; do
        remove "$child"
      done < <(find "$path" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
      ;;
  esac
done

verb="would clear"
[ "$APPLY" -eq 1 ] && verb="cleared"
echo "#summary	$verb $cleared items, $cleared_kb KB; held $held; skipped $skipped; failed $failed"
