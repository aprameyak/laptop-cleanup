#!/usr/bin/env bash
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
S="$HERE/../laptop-cleanup/scripts"
SANDBOX=$(mktemp -d)
trap '[ -n "${KEEP:-}" ] || rm -rf "$SANDBOX"' EXIT
[ -n "${KEEP:-}" ] && echo "sandbox: $SANDBOX"
export HOME="$SANDBOX/home"
mkdir -p "$HOME"
pass=0
fail=0

check() {
  if eval "$2"; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1"
  fi
}

old() { touch -t 202001010000 "$@"; }
export MIN_ARTIFACT_KB=0
export MIN_AGED_KB=0

mkdir -p "$HOME/.cache/app" "$HOME/Documents" "$HOME/Downloads" "$HOME/code/web/node_modules/x" "$HOME/code/live/node_modules/y"
echo data > "$HOME/.cache/app/blob"
echo secret > "$HOME/.cache/id_rsa"
echo keep > "$HOME/Documents/thesis.txt"
ln -s "$HOME/Documents" "$HOME/.cache/link-to-docs"
echo x > "$HOME/Downloads/installer.dmg"
echo x > "$HOME/Downloads/report.pdf"
old "$HOME/Downloads/installer.dmg" "$HOME/Downloads/report.pdf"
echo '{}' > "$HOME/code/web/package.json"
echo '{}' > "$HOME/code/web/package-lock.json"
echo '{}' > "$HOME/code/live/package.json"
echo '{}' > "$HOME/code/live/package-lock.json"
old "$HOME/code/web/node_modules/x" "$HOME/code/web/node_modules" "$HOME/code/web/package.json" "$HOME/code/web/package-lock.json" "$HOME/code/web"
old "$HOME/code/live/node_modules/y" "$HOME/code/live/node_modules"

C="$S/cleanup.sh"

"$C" scan > "$SANDBOX/scan.tsv"
check "scan lists the cache" 'grep -q "User cache" "$SANDBOX/scan.tsv"'
check "scan lists idle artifact" 'grep -q "code/web/node_modules" "$SANDBOX/scan.tsv"'

"$C" --dry-run --quiet > "$SANDBOX/dry.txt"
check "dry run deletes nothing" '[ -e "$HOME/.cache/app/blob" ] && [ -e "$HOME/code/web/node_modules" ]'
check "dry run reports would clear" 'grep -q "Would clear" "$SANDBOX/dry.txt"'

"$C" --yes > "$SANDBOX/apply.txt" 2>&1
check "cache blob removed" '[ ! -e "$HOME/.cache/app/blob" ]'
check "symlink removed without following" '[ ! -e "$HOME/.cache/link-to-docs" ] && [ -f "$HOME/Documents/thesis.txt" ]'
check "credential file kept" '[ -e "$HOME/.cache/id_rsa" ]'
check "document kept" '[ -f "$HOME/Documents/thesis.txt" ]'
check "unapproved download kept" '[ -e "$HOME/Downloads/installer.dmg" ]'
check "old document kept" '[ -e "$HOME/Downloads/report.pdf" ]'
check "active project kept" '[ -e "$HOME/code/live/node_modules" ]'
check "audit log written" '[ -s "$HOME/.laptop-cleanup/log.tsv" ]'
check "held items are listed" 'grep -q "Held for approval" "$SANDBOX/apply.txt"'
check "lock released" '[ ! -e "$HOME/.laptop-cleanup/lock" ]'

printf '%s\n' "$HOME/Downloads/installer.dmg" > "$SANDBOX/approve.txt"
"$C" --yes --quiet --approve-file "$SANDBOX/approve.txt" > /dev/null 2>&1
check "approved download removed" '[ ! -e "$HOME/Downloads/installer.dmg" ]'
check "unapproved document still kept" '[ -e "$HOME/Downloads/report.pdf" ]'

mkdir -p "$HOME/.cache/again" && echo x > "$HOME/.cache/again/f"
printf '%s\n' "$HOME/.cache/again" > "$SANDBOX/veto.txt"
"$C" --yes --quiet --veto-file "$SANDBOX/veto.txt" > /dev/null 2>&1
check "veto blocks deletion" '[ -e "$HOME/.cache/again/f" ]'

mkdir -p "$HOME/.cache/gone" && echo x > "$HOME/.cache/gone/f"
"$C" --yes --quiet > /dev/null 2>&1
check "second run clears new cache files" '[ ! -e "$HOME/.cache/gone/f" ]'

mkdir -p "$HOME/Library/Application Support/App" && echo x > "$HOME/Library/Application Support/App/data"
"$C" --yes --quiet > /dev/null 2>&1
check "application support untouched" '[ -e "$HOME/Library/Application Support/App/data" ]'

mkdir -p "$HOME/.laptop-cleanup/lock" && echo 999999 > "$HOME/.laptop-cleanup/lock/pid"
"$C" --yes --quiet > /dev/null 2>&1
check "stale lock is recovered" '[ $? -eq 0 ]'

"$C" --bogus > /dev/null 2>&1
check "bad flag exits 2" '[ $? -eq 2 ]'
"$C" --stale-days abc > /dev/null 2>&1
check "bad number exits 2" '[ $? -eq 2 ]'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
