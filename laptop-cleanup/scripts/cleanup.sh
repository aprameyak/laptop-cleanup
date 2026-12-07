#!/usr/bin/env bash
set -uo pipefail

VERSION="1.0.0"
TAB=$(printf '\t')

APPLY=1
YES=0
VERBOSE=0
MIN_ARTIFACT_KB="${MIN_ARTIFACT_KB:-20480}"
MIN_AGED_KB="${MIN_AGED_KB:-1024}"
STALE_DAYS="${STALE_DAYS:-90}"
SEARCH_DEPTH="${SEARCH_DEPTH:-5}"
AGED_LIMIT="${AGED_LIMIT:-200}"
RECENT_DAYS="${RECENT_DAYS:-7}"
TARGET_GB=0
MAX_PASSES=3
APPROVE_FILE=""
VETO_FILE=""
QUIET=0
CMD="run"

usage() {
  cat <<'USAGE'
usage: cleanup.sh [command] [options]

Frees disk space by removing caches, trash, old downloads and rebuildable
project folders. Safe items are removed right away. Uncertain ones are
grouped into a single question. Personal folders are never touched.

commands
  run      scan, review, and clean (default)
  scan     print cleanup candidates as TSV
  help     show this message

options
  --dry-run            show what would be removed, delete nothing
  --yes                never ask; remove only the safe items
  --approve-file FILE  paths (one per line) approved from the ask group
  --veto-file FILE     paths (one per line) that must never be deleted
  --target-gb N        keep cleaning until N GB are free
  --max-passes N       cap on passes when a target is set (default 3)
  --stale-days N       age threshold for downloads and project folders (default 90)
  --depth N            how deep to look for project folders (default 5)
  --verbose            list every item removed
  --quiet              print one summary line
  --version            print version

At the question: 1,3 deletes those once, +1 deletes and remembers the kind as
safe, !2 never asks about it again, a deletes everything, Enter skips.
USAGE
}

die() {
  local code="$1"
  shift
  echo "cleanup: $*" >&2
  exit "$code"
}

say() {
  [ "$QUIET" -eq 1 ] || echo "$@"
}

is_int() {
  case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
  return 0
}

parse_args() {
  case "${1:-}" in
    run|scan|help) CMD="$1"; shift ;;
  esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run) APPLY=0 ;;
      --verbose) VERBOSE=1 ;;
      --yes) YES=1 ;;
      --quiet) QUIET=1 ;;
      --approve-file) shift; APPROVE_FILE="${1:-}" ;;
      --veto-file) shift; VETO_FILE="${1:-}" ;;
      --target-gb) shift; TARGET_GB="${1:-}" ;;
      --max-passes) shift; MAX_PASSES="${1:-}" ;;
      --stale-days) shift; STALE_DAYS="${1:-}" ;;
      --depth) shift; SEARCH_DEPTH="${1:-}" ;;
      --version) echo "$VERSION"; exit 0 ;;
      -h|--help) CMD=help ;;
      *) usage >&2; exit 2 ;;
    esac
    shift
  done
  for v in TARGET_GB MAX_PASSES STALE_DAYS SEARCH_DEPTH AGED_LIMIT RECENT_DAYS; do
    is_int "${!v}" || die 2 "$v must be a non-negative integer"
  done
  [ "$MAX_PASSES" -ge 1 ] || die 2 "--max-passes must be at least 1"
  [ -z "$APPROVE_FILE" ] || [ -r "$APPROVE_FILE" ] || die 2 "cannot read $APPROVE_FILE"
  [ -z "$VETO_FILE" ] || [ -r "$VETO_FILE" ] || die 2 "cannot read $VETO_FILE"
}

preflight() {
  case "$(uname -s)" in
    Darwin) OS=mac ;;
    MINGW*|MSYS*|CYGWIN*) die 2 "native Windows is not supported. Use WSL." ;;
    *) OS=unix ;;
  esac
  [ "$(id -u)" -ne 0 ] || die 2 "refusing to run as root"
  [ -n "${HOME:-}" ] && [ -d "$HOME" ] || die 2 "HOME is not set to a directory"
  HOME_R=$(cd -P "$HOME" 2>/dev/null && pwd) || die 2 "cannot resolve HOME"
  [ "$HOME_R" != "/" ] || die 2 "HOME resolves to /"
  local c
  for c in find du df awk sort tr dirname basename date mkdir rm; do
    command -v "$c" >/dev/null 2>&1 || die 2 "missing required tool: $c"
  done
}

release() {
  rm -rf "$LOCK" 2>/dev/null
}

acquire_lock() {
  local pid
  STATE="$HOME_R/.laptop-cleanup"
  mkdir -p "$STATE" || die 1 "cannot create $STATE"
  LOCK="$STATE/lock"
  if ! mkdir "$LOCK" 2>/dev/null; then
    pid=$(cat "$LOCK/pid" 2>/dev/null || true)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      die 1 "another run is active (pid $pid)"
    fi
    rm -rf "$LOCK"
    mkdir "$LOCK" 2>/dev/null || die 1 "cannot take lock"
  fi
  echo $$ > "$LOCK/pid"
  trap release EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

make_workdir() {
  WORK="$STATE/runs/$(date +%Y%m%d-%H%M%S)-$$"
  mkdir -p "$WORK" || die 1 "cannot create $WORK"
  ls -1dt "$STATE"/runs/*/ 2>/dev/null | tail -n +11 | while IFS= read -r old; do
    rm -rf -- "$old"
  done
}

hr() {
  awk -v k="$1" 'BEGIN {
    if (k >= 1048576) printf "%.1f GB", k / 1048576
    else if (k >= 1024) printf "%.0f MB", k / 1024
    else printf "%d KB", k
  }'
}

free_kb() {
  df -k "$HOME_R" | awk 'NR==2 {print $4}'
}

kb_of() {
  du -sk "$1" 2>/dev/null | cut -f1
}

emit() {
  local class="$1" mode="$2" label="$3" path="$4" size
  [ -e "$path" ] || return 0
  case "$path" in *"$TAB"*) return 0 ;; esac
  size=$(kb_of "$path")
  [ -n "$size" ] || return 0
  printf '%s\t%s\t%s\t%s\t%s\n' "$size" "$class" "$mode" "$label" "$path"
}

ART_NAMES=(node_modules __pycache__ .pytest_cache .mypy_cache .tox .venv venv .gradle .dart_tool .turbo .parcel-cache .next .nuxt .svelte-kit .angular .terraform Pods DerivedData target build dist out)

is_ignored() {
  command -v git >/dev/null 2>&1 || return 1
  git -C "$(dirname "$1")" check-ignore -q -- "$(basename "$1")" 2>/dev/null
}

artifact_eligible() {
  local d="$1" base parent
  base=$(basename "$d")
  parent=$(dirname "$d")
  case "$base" in
    node_modules) [ -f "$parent/package.json" ] || is_ignored "$d" ;;
    .venv|venv) [ -f "$d/pyvenv.cfg" ] ;;
    target) has_any "$parent/Cargo.toml" "$parent/pom.xml" || is_ignored "$d" ;;
    .gradle) has_any "$parent"/build.gradle* "$parent"/settings.gradle* || is_ignored "$d" ;;
    Pods) [ -f "$parent/Podfile" ] ;;
    .next|.nuxt|.svelte-kit|.angular) [ -f "$parent/package.json" ] || is_ignored "$d" ;;
    .terraform) is_ignored "$d" || has_any "$parent"/*.tf ;;
    build|dist|out) is_ignored "$d" ;;
    *) return 0 ;;
  esac
}

collect() {
  local xdg="${XDG_CACHE_HOME:-$HOME_R/.cache}"
  emit safe contents "npm cache" "$HOME_R/.npm/_cacache"
  emit safe contents "Gradle caches" "$HOME_R/.gradle/caches"
  emit safe contents "Cargo registry cache" "$HOME_R/.cargo/registry/cache"
  emit safe contents "Go module cache" "$HOME_R/go/pkg/mod/cache"
  emit safe contents "User cache" "$xdg"
  emit safe contents "Trash" "$HOME_R/.Trash"
  emit safe contents "Trash" "$HOME_R/.local/share/Trash/files"
  emit safe contents "Thumbnails" "$HOME_R/.thumbnails"
  if [ "$OS" = mac ]; then
    emit safe contents "User caches" "$HOME_R/Library/Caches"
    emit safe contents "User logs" "$HOME_R/Library/Logs"
    emit safe contents "Xcode DerivedData" "$HOME_R/Library/Developer/Xcode/DerivedData"
  fi

  local tag
  find "$HOME_R" -maxdepth 6 -name CACHEDIR.TAG -type f -not -path '*/.Trash/*' 2>/dev/null | head -n 100 | while IFS= read -r tag; do
    emit safe self "Tagged cache" "$(dirname "$tag")"
  done

  if [ -d "$HOME_R/Downloads" ]; then
    find "$HOME_R/Downloads" -mindepth 1 -maxdepth 1 -mtime +"$STALE_DAYS" 2>/dev/null | head -n "$AGED_LIMIT" | while IFS= read -r f; do
      local fk
      fk=$(kb_of "$f")
      [ "${fk:-0}" -ge "$MIN_AGED_KB" ] && emit aged self "Old download" "$f"
    done
  fi

  local excl=( -name '.*' ) art=() n first=1
  for n in "${ART_NAMES[@]}"; do
    case "$n" in .*) excl+=( ! -name "$n" ) ;; esac
    if [ "$first" -eq 1 ]; then art+=( -name "$n" ); first=0; else art+=( -o -name "$n" ); fi
  done

  find "$HOME_R" -maxdepth "$SEARCH_DEPTH" \
    \( -type d \( "${excl[@]}" -o -name Library -o -name Applications -o -name AppData -o -name snap \) -prune \) -o \
    \( -type d \( "${art[@]}" \) -mtime +"$STALE_DAYS" -print -prune \) 2>/dev/null |
  head -n 200 | while IFS= read -r d; do
    artifact_eligible "$d" || continue
    local dk
    dk=$(kb_of "$d")
    [ "${dk:-0}" -ge "$MIN_ARTIFACT_KB" ] || continue
    emit artifact self "Project $(basename "$d")" "$d"
  done

  local d
  for d in "$HOME_R"/* "$HOME_R"/.[!.]*; do
    [ -d "$d" ] && [ ! -L "$d" ] && emit unknown none "Large folder" "$d"
  done | sort -rn | head -n 10
}

scan() {
  df -k "$HOME_R" | awk 'NR==2 {printf "#disk\ttotal_kb=%s\tused_kb=%s\tfree_kb=%s\n", $2, $3, $4}'
  collect | awk -F'\t' '
    { row[NR] = $0; p[NR] = $5; c[NR] = $2 }
    END {
      for (i = 1; i <= NR; i++) {
        drop = 0
        for (j = 1; j <= NR; j++) {
          if (j == i || c[j] == "unknown") continue
          if (p[i] == p[j]) { if (c[i] == "unknown" || j < i) drop = 1 }
          else if (index(p[i], p[j] "/") == 1) drop = 1
        }
        if (!drop) print row[i]
      }
    }' | sort -t "$TAB" -k1,1 -rn
}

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

critic() {
  local class="$1" path="$2" parent
  case "$class" in artifact|aged) ;; *) echo ok; return ;; esac
  parent=$(dirname "$path")
  if [ -f "$path" ] && command -v lsof >/dev/null 2>&1 && lsof -- "$path" >/dev/null 2>&1; then
    echo veto
    return
  fi
  if [ -d "$path" ] && [ -n "$(find "$path" -maxdepth 3 -mmin -60 -print -quit 2>/dev/null)" ]; then
    echo downgrade
    return
  fi
  if [ "$class" = artifact ] && command -v git >/dev/null 2>&1 \
    && git -C "$parent" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
    && [ -n "$(git -C "$parent" status --porcelain 2>/dev/null | head -n 1)" ]; then
    echo downgrade
    return
  fi
  echo ok
}

build_plan() {
  local scanned="$1" scored size class mode label path conf verdict empty
  scored="$WORK/scored.tsv"
  : > "$scored"
  while IFS="$TAB" read -r size class mode label path; do
    case "$size" in '#'*|'') continue ;; esac
    conf=$(score "$class" "$label" "$path")
    verdict=$(critic "$class" "$path")
    case "$verdict" in
      veto) conf=0 ;;
      downgrade) [ "$conf" -gt 89 ] && conf=89 ;;
    esac
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$size" "$class" "$mode" "$label" "$path" "$conf" "$verdict" >> "$scored"
  done < "$scanned"

  empty="$WORK/empty"
  : > "$empty"
  touch "$STATE/always.txt" "$STATE/never.txt"
  awk -F'\t' -v OFS='\t' -v vf="${VETO_FILE:-$empty}" -v af="${APPROVE_FILE:-$empty}" -v alw="$STATE/always.txt" -v nev="$STATE/never.txt" '
  BEGIN {
    while ((getline l < vf) > 0) veto[l] = 1
    while ((getline l < af) > 0) ok[l] = 1
    while ((getline l < alw) > 0) always[l] = 1
    while ((getline l < nev) > 0) never[l] = 1
  }
  {
    conf = $6 + 0
    if ($2 == "unknown") conf = (conf > 49 ? 49 : conf)
    else if (($5 in veto) || ($4 in never)) conf = 0
    else if (($4 in always) && $7 == "ok" && conf >= 50) conf = 90
    gate = conf >= 90 ? "auto" : (conf >= 50 ? "ask" : "never")
    approved = (gate == "ask" && ($5 in ok)) ? "yes" : ""
    print $1, $2, $3, $4, $5, conf, gate, approved
  }' "$scored"
}

PROTECTED="Documents Desktop Pictures Movies Music Public Library/Mail Library/Messages Library/Keychains Library/Application\ Support Library/Mobile\ Documents Library/CloudStorage Library/Safari .ssh .gnupg .aws .kube .docker .config/gcloud .local/share/keyrings Dropbox Google\ Drive OneDrive iCloud"

REASON=""
allowed() {
  local item="$1" parent base full rel p
  parent=$(cd -P "$(dirname "$item")" 2>/dev/null && pwd) || { REASON="unresolvable"; return 1; }
  base=$(basename "$item")
  full="$parent/$base"

  case "$full" in "$HOME_R"/*) ;; *) REASON="outside home"; return 1 ;; esac
  rel="${full#"$HOME_R"/}"
  case "$rel" in */*) ;; *) REASON="too close to home root"; return 1 ;; esac

  case "$base" in
    .env|.env.*|*.pem|*.key|id_rsa*|id_ed25519*|*.kdbx) REASON="credential file"; return 1 ;;
  esac

  if [ -n "$VETO_FILE" ]; then
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      case "$full/" in "$p"/*) REASON="vetoed"; return 1 ;; esac
    done < "$VETO_FILE"
  fi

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

N_DONE=0
N_SKIP=0
N_FAIL=0
KB_DONE=0
CUR_LABEL=""

remove() {
  local item="$1" size
  REASON=""
  if ! allowed "$item"; then
    [ "$VERBOSE" -eq 1 ] && echo "skip   $item  (${REASON:-unresolvable})"
    N_SKIP=$((N_SKIP + 1))
    return
  fi
  size=$(kb_of "$item")
  size="${size:-0}"
  if [ "$APPLY" -eq 1 ]; then
    if ! { rm -rf -- "$item" 2>/dev/null && [ ! -e "$item" ]; }; then
      [ "$VERBOSE" -eq 1 ] && echo "fail   $item"
      N_FAIL=$((N_FAIL + 1))
      return
    fi
    printf '%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$size" "$item" >> "$STATE/log.tsv" 2>/dev/null
  fi
  [ "$VERBOSE" -eq 1 ] && echo "$([ "$APPLY" -eq 1 ] && echo gone || echo would)   $item  ($(hr "$size"))"
  N_DONE=$((N_DONE + 1))
  KB_DONE=$((KB_DONE + size))
  printf '%s\t%s\n' "$CUR_LABEL" "$size" >> "$WORK/done.tsv"
}

apply_plan() {
  local plan="$1" size class mode label path conf gate approved child
  while IFS="$TAB" read -r size class mode label path conf gate approved; do
    [ -n "$path" ] || continue
    [ "$class" = unknown ] && continue
    case "$gate:$approved" in
      auto:*|ask:yes) ;;
      *) continue ;;
    esac
    [ -e "$path" ] || continue
    CUR_LABEL="$label"
    case "$mode" in
      self) remove "$path" ;;
      contents)
        [ -d "$path" ] && [ ! -L "$path" ] || continue
        while IFS= read -r -d '' child; do
          remove "$child"
        done < <(find "$path" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
        ;;
    esac
  done < "$plan"
}

held_groups() {
  awk -F'\t' '$7 == "ask" && $8 != "yes" {c[$4]++; s[$4] += $1} END {for (k in c) printf "%s\t%d\t%d\n", k, c[k], s[k]}' "$1" | sort -t "$TAB" -k3,3 -rn
}

prompt_asks() {
  local plan="$1" approved="$2" groups="$WORK/groups.tsv" i=0 label count kb reply tok n
  : > "$approved"
  held_groups "$plan" > "$groups"
  [ -s "$groups" ] || return 0
  echo >&2
  echo "Needs your OK:" >&2
  while IFS="$TAB" read -r label count kb; do
    i=$((i + 1))
    printf '  %d) %-8s %s (%s)\n' "$i" "$(hr "$kb")" "$label" "$count" >&2
  done < "$groups"
  printf 'Delete which? [1,3 / +N always / !N never / a / Enter=skip] ' >&2
  read -r reply < /dev/tty || return 0
  reply=$(printf '%s' "$reply" | tr ',' ' ')
  for tok in $reply; do
    case "$tok" in
      a|A)
        awk -F'\t' '$7 == "ask" {print $5}' "$plan" >> "$approved"
        ;;
      '+'[0-9]*|'!'[0-9]*|[0-9]*)
        n="${tok#[+!]}"
        is_int "$n" || continue
        label=$(awk -F'\t' -v n="$n" 'NR == n {print $1}' "$groups")
        [ -n "$label" ] || continue
        case "$tok" in
          !*) printf '%s\n' "$label" >> "$STATE/never.txt" ;;
          +*) printf '%s\n' "$label" >> "$STATE/always.txt"; awk -F'\t' -v l="$label" '$7 == "ask" && $4 == l {print $5}' "$plan" >> "$approved" ;;
          *) awk -F'\t' -v l="$label" '$7 == "ask" && $4 == l {print $5}' "$plan" >> "$approved" ;;
        esac
        ;;
    esac
  done
}

report() {
  local plan="$1" held free_start="$2" free_after="$3" verb="Cleared"
  [ "$APPLY" -eq 1 ] || verb="Would clear"
  if [ "$QUIET" -eq 1 ]; then
    echo "$verb $(hr "$KB_DONE") ($N_DONE items), free $(hr "$free_start") -> $(hr "$free_after")"
    return
  fi
  echo
  if [ "$N_DONE" -eq 0 ]; then
    echo "Nothing to clean."
  else
    echo "$verb $(hr "$KB_DONE")"
    awk -F'\t' '
      function hr(k) { return k >= 1048576 ? sprintf("%.1f GB", k / 1048576) : (k >= 1024 ? sprintf("%.0f MB", k / 1024) : sprintf("%d KB", k)) }
      { s[$1] += $2; c[$1]++ }
      END { for (k in s) printf "%d\t%s\n", s[k], k }' "$WORK/done.tsv" | sort -rn | while IFS="$TAB" read -r kb label; do
      printf '  %-9s %s\n' "$(hr "$kb")" "$label"
    done
  fi
  held=$(awk -F'\t' '$7 == "ask" && $8 != "yes" {c++; s += $1} END {printf "%d %d", c, s}' "$plan")
  if [ "${held%% *}" -gt 0 ]; then
    echo "Held for approval: ${held%% *} items ($(hr "${held##* }"))"
    awk -F'\t' '$7 == "ask" && $8 != "yes"' "$plan" > "$WORK/held.tsv"
    echo "  list: $WORK/held.tsv  (re-run with --approve-file to delete approved paths)"
  fi
  awk -F'\t' '$2 == "unknown" {printf "%s\t%s\n", $1, $5}' "$plan" | head -n 3 | while IFS="$TAB" read -r kb path; do
    echo "Not classified, left alone: $(hr "$kb")  $path"
  done
  [ "$N_FAIL" -eq 0 ] || echo "Could not remove $N_FAIL items (permissions or in use)"
  echo "Free space: $(hr "$free_start") -> $(hr "$free_after")"
}

run() {
  local pass=0 plan scanned approved free_start free_after prev_free held
  free_start=$(free_kb)
  prev_free="$free_start"
  : > "$WORK/done.tsv"
  [ "$QUIET" -eq 1 ] || echo "Scanning..." >&2

  while [ "$pass" -lt "$MAX_PASSES" ]; do
    pass=$((pass + 1))
    scanned="$WORK/scan.$pass.tsv"
    plan="$WORK/plan.$pass.tsv"
    scan > "$scanned"
    build_plan "$scanned" > "$plan"
    apply_plan "$plan"

    held=$(awk -F'\t' '$7 == "ask" && $8 != "yes" {c++} END {print c + 0}' "$plan")
    if [ "$held" -gt 0 ] && [ "$YES" -eq 0 ] && [ "$QUIET" -eq 0 ] && [ -t 0 ] && [ -r /dev/tty ]; then
      approved="$WORK/approved.$pass.txt"
      prompt_asks "$plan" "$approved"
      if [ -s "$approved" ]; then
        APPROVE_FILE="$approved" build_plan "$scanned" > "$plan"
        apply_plan "$plan"
      fi
    fi

    [ "$APPLY" -eq 1 ] || break
    free_after=$(free_kb)
    [ "$TARGET_GB" -gt 0 ] || break
    [ "$free_after" -lt $((TARGET_GB * 1048576)) ] || break
    [ $((free_after - prev_free)) -ge 51200 ] || break
    prev_free="$free_after"
  done

  free_after=$(free_kb)
  report "$plan" "$free_start" "$free_after"
}

canon_file() {
  local src="$1" out="$2" line parent
  : > "$out"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    parent=$(cd -P "$(dirname "$line")" 2>/dev/null && pwd) || continue
    printf '%s/%s\n' "$parent" "$(basename "$line")" >> "$out"
  done < "$src"
}

main() {
  parse_args "$@"
  [ "$CMD" = help ] && { usage; exit 0; }
  preflight
  if [ "$CMD" = scan ]; then
    scan
    exit 0
  fi
  acquire_lock
  make_workdir
  if [ -n "$APPROVE_FILE" ]; then
    canon_file "$APPROVE_FILE" "$WORK/approve.canon"
    APPROVE_FILE="$WORK/approve.canon"
  fi
  if [ -n "$VETO_FILE" ]; then
    canon_file "$VETO_FILE" "$WORK/veto.canon"
    VETO_FILE="$WORK/veto.canon"
  fi
  run
}

main "$@"
