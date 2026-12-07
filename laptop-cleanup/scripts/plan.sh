#!/usr/bin/env bash
set -u

OVERRIDE=""
CRITIC=""
APPROVE=""
RECENT_DAYS="${RECENT_DAYS:-7}"

while [ $# -gt 0 ]; do
  case "$1" in
    --override) shift; OVERRIDE="${1:-}" ;;
    --critic) shift; CRITIC="${1:-}" ;;
    --approve) shift; APPROVE="${1:-}" ;;
    *) echo "usage: plan.sh [--override f] [--critic f] [--approve f] < scan-output" >&2; exit 2 ;;
  esac
  shift
done

has_any() {
  local f
  for f in "$@"; do
    [ -e "$f" ] && return 0
  done
  return 1
}

score() {
  local class="$1" label="$2" path="$3" c base parent lower
  base=$(basename "$path")
  parent=$(dirname "$path")
  case "$class" in
    safe)
      c=95
      [ "$label" = "Trash" ] && c=80
      ;;
    artifact)
      c=92
      case "$base" in
        node_modules) has_any "$parent/package-lock.json" "$parent/yarn.lock" "$parent/pnpm-lock.yaml" "$parent/bun.lockb" || c=$((c - 15)) ;;
        .venv|venv) has_any "$parent"/requirements*.txt "$parent/pyproject.toml" "$parent/Pipfile" "$parent/poetry.lock" || c=$((c - 15)) ;;
        target) has_any "$parent/Cargo.lock" "$parent/pom.xml" || c=$((c - 15)) ;;
      esac
      if [ -n "$(find "$parent" -maxdepth 2 -type f -mtime -"$RECENT_DAYS" -not -path "$path/*" -not -path '*/node_modules/*' -not -path '*/.git/*' -print -quit 2>/dev/null)" ]; then
        c=$((c - 30))
      fi
      ;;
    aged)
      c=60
      lower=$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')
      case "$lower" in
        *.dmg|*.pkg|*.iso|*.deb|*.rpm|*.exe|*.msi|*.appimage) c=80 ;;
        *.pdf|*.doc|*.docx|*.xls|*.xlsx|*.ppt|*.pptx|*.key|*.pages|*.numbers|*.psd|*.sketch|*.fig|*.md|*.txt|*.csv|*.json|*.sql) c=35 ;;
      esac
      [ -d "$path" ] && c=$((c - 15))
      ;;
    *) c=20 ;;
  esac
  [ "$c" -lt 0 ] && c=0
  echo "$c"
}

TAB=$(printf '\t')
SCORED=$(mktemp)
OV=$(mktemp)
CR=$(mktemp)
AP=$(mktemp)
trap 'rm -f "$SCORED" "$OV" "$CR" "$AP"' EXIT

[ -n "$OVERRIDE" ] && [ -f "$OVERRIDE" ] && cp "$OVERRIDE" "$OV"
[ -n "$CRITIC" ] && [ -f "$CRITIC" ] && cp "$CRITIC" "$CR"
[ -n "$APPROVE" ] && [ -f "$APPROVE" ] && cp "$APPROVE" "$AP"

while IFS="$TAB" read -r size class mode label path; do
  case "$size" in '#'*) printf '%s\n' "$size${class:+$TAB$class}${mode:+$TAB$mode}${label:+$TAB$label}${path:+$TAB$path}"; continue ;; '') continue ;; esac
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$size" "$class" "$mode" "$label" "$path" "$(score "$class" "$label" "$path")"
done > "$SCORED"

awk -F'\t' -v OFS='\t' -v ov="$OV" -v cr="$CR" -v ap="$AP" '
BEGIN {
  while ((getline l < ov) > 0) { split(l, a, "\t"); oc[a[1]] = a[2] + 0 }
  while ((getline l < cr) > 0) { split(l, a, "\t"); cv[a[1]] = a[2] }
  while ((getline l < ap) > 0) { split(l, a, "\t"); ok[a[1]] = 1 }
}
/^#/ { print; next }
{
  path = $5; conf = $6 + 0
  if (path in oc) conf = oc[path]
  if (conf > 89 && ($2 == "unknown" || path in oc)) conf = 89
  if (path in cv) {
    if (cv[path] == "veto") conf = 0
    else if (cv[path] == "downgrade" && conf > 89) conf = 89
  }
  gate = conf >= 90 ? "auto" : (conf >= 50 ? "ask" : "never")
  approved = (gate == "ask" && (path in ok)) ? "yes" : ""
  print $1, $2, $3, $4, $5, conf, gate, approved
}' "$SCORED"
