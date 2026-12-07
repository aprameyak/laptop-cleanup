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

"$S/scan.sh" > "$SANDBOX/scan.tsv"
"$S/plan.sh" < "$SANDBOX/scan.tsv" > "$SANDBOX/plan.tsv"

gate() { awk -F'\t' -v p="$1" '$5 == p {print $7}' "$SANDBOX/plan.tsv"; }

check "cache contents are auto" '[ "$(gate "$HOME/.cache")" = auto ]'
check "old installer needs approval" '[ "$(gate "$HOME/Downloads/installer.dmg")" = ask ]'
check "old document is never auto" '[ "$(gate "$HOME/Downloads/report.pdf")" != auto ]'
check "stale idle project artifact is auto" '[ "$(gate "$HOME/code/web/node_modules")" = auto ]'
check "active project artifact is held back" '[ "$(gate "$HOME/code/live/node_modules")" != auto ]'
check "unknown folders are never" '[ "$(awk -F"\t" "\$2==\"unknown\" && \$7!=\"never\"" "$SANDBOX/plan.tsv" | wc -l | tr -d " ")" = 0 ]'

"$S/clean.sh" < "$SANDBOX/plan.tsv" > "$SANDBOX/dry.txt"
check "dry run deletes nothing" '[ -e "$HOME/.cache/app/blob" ]'

"$S/clean.sh" --apply < "$SANDBOX/plan.tsv" > "$SANDBOX/apply.txt"
check "cache blob removed" '[ ! -e "$HOME/.cache/app/blob" ]'
check "symlink to Documents removed without following" '[ ! -e "$HOME/.cache/link-to-docs" ] && [ -f "$HOME/Documents/thesis.txt" ]'
check "credential file skipped" '[ -e "$HOME/.cache/id_rsa" ]'
check "unapproved download kept" '[ -e "$HOME/Downloads/installer.dmg" ]'
check "idle node_modules removed" '[ ! -e "$HOME/code/web/node_modules" ]'
check "active node_modules kept" '[ -e "$HOME/code/live/node_modules" ]'
check "audit log written" '[ -s "$HOME/.laptop-cleanup/log.tsv" ]'

printf '%s\n' "$HOME/Downloads/installer.dmg" > "$SANDBOX/approve.txt"
"$S/plan.sh" --approve "$SANDBOX/approve.txt" < "$SANDBOX/scan.tsv" | "$S/clean.sh" --apply > /dev/null
check "approved download removed" '[ ! -e "$HOME/Downloads/installer.dmg" ]'
check "unapproved document still kept" '[ -e "$HOME/Downloads/report.pdf" ]'

printf '%s\tveto\ttest\n' "$HOME/.cache" > "$SANDBOX/critic.tsv"
mkdir -p "$HOME/.cache/again" && echo x > "$HOME/.cache/again/f"
"$S/scan.sh" | "$S/plan.sh" --critic "$SANDBOX/critic.tsv" | "$S/clean.sh" --apply > /dev/null
check "critic veto blocks deletion" '[ -e "$HOME/.cache/again/f" ]'

printf '%s\t95\tlooks safe\n' "$HOME/code" > "$SANDBOX/override.tsv"
"$S/scan.sh" | "$S/plan.sh" --override "$SANDBOX/override.tsv" | awk -F'\t' '$5 == ENVIRON["HOME"] "/code" && $7 == "auto" {bad=1} END {exit bad}'
check "override cannot self-promote to auto" '[ $? -eq 0 ]'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
