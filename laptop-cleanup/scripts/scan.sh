#!/bin/bash
set -u

if [ "$(uname)" != "Darwin" ]; then
  echo "scan.sh supports macOS only" >&2
  exit 1
fi

STALE_DAYS="${STALE_DAYS:-90}"
SEARCH_DEPTH="${SEARCH_DEPTH:-5}"

size_of() {
  if [ ! -e "$1" ]; then
    echo "-"
    return
  fi
  local out
  out=$(du -sh "$1" 2>/dev/null | cut -f1)
  echo "${out:-denied}"
}

row() {
  printf "  %-8s %s\n" "$(size_of "$2")" "$1"
}

section() {
  printf "\n%s\n" "$1"
}

section "Disk"
df -h / | awk 'NR==2 {printf "  %s used of %s, %s free (%s)\n", $3, $2, $4, $5}'

section "Caches and trash"
row "User caches" "$HOME/Library/Caches"
row "Trash" "$HOME/.Trash"
row "npm cache" "$HOME/.npm/_cacache"
row "Homebrew cache" "$HOME/Library/Caches/Homebrew"
row "pip cache" "$HOME/Library/Caches/pip"
row "Generic ~/.cache" "$HOME/.cache"

section "Developer"
row "Xcode DerivedData" "$HOME/Library/Developer/Xcode/DerivedData"
row "Xcode archives" "$HOME/Library/Developer/Xcode/Archives"
row "CoreSimulator" "$HOME/Library/Developer/CoreSimulator"
row "iOS backups" "$HOME/Library/Application Support/MobileSync/Backup"

section "Downloads"
row "Downloads" "$HOME/Downloads"
old=$(find "$HOME/Downloads" -maxdepth 1 -type f -mtime +"$STALE_DAYS" 2>/dev/null | wc -l | tr -d ' ')
echo "  $old files older than $STALE_DAYS days"

section "Largest folders in home"
du -sh "$HOME"/* "$HOME"/.[!.]* 2>/dev/null | sort -rh | head -10 | awk '{s=$1; $1=""; printf "  %-8s%s\n", s, $0}'

section "Stale node_modules (untouched $STALE_DAYS+ days)"
found=0
while IFS= read -r dir; do
  found=1
  printf "  %-8s %s\n" "$(size_of "$dir")" "$dir"
done < <(find "$HOME" -maxdepth "$SEARCH_DEPTH" \( -name ".*" -o -name Library -o -name Applications \) -prune -o -name node_modules -type d -mtime +"$STALE_DAYS" -print -prune 2>/dev/null | head -20)
[ "$found" -eq 0 ] && echo "  none found"

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  section "Docker"
  docker system df 2>/dev/null | sed 's/^/  /'
fi

if command -v tmutil >/dev/null 2>&1; then
  section "Time Machine local snapshots"
  snaps=$(tmutil listlocalsnapshots / 2>/dev/null | grep -c com.apple)
  echo "  $snaps snapshots"
fi

echo
