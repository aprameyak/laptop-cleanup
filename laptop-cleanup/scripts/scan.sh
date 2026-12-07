#!/bin/bash

size() {
  [ -e "$1" ] && du -sh "$1" 2>/dev/null | cut -f1 || echo "-"
}

row() {
  printf "%-10s %s\n" "$(size "$2")" "$1"
}

echo "Disk"
df -h / | tail -1
echo

echo "Caches and trash"
row "User caches" ~/Library/Caches
row "Trash" ~/.Trash
row "npm cache" ~/.npm/_cacache
row "Homebrew cache" ~/Library/Caches/Homebrew
row "pip cache" ~/Library/Caches/pip
row "Xcode DerivedData" ~/Library/Developer/Xcode/DerivedData
row "iOS backups" ~/Library/Application\ Support/MobileSync/Backup
echo

echo "Downloads"
row "Downloads" ~/Downloads
find ~/Downloads -maxdepth 1 -type f -mtime +90 2>/dev/null | wc -l | xargs echo "files older than 90 days:"
echo

echo "Largest folders in home"
du -sh ~/* ~/.[!.]* 2>/dev/null | sort -rh | head -15
echo

echo "Stale node_modules"
find ~ -maxdepth 5 -name node_modules -type d -prune -mtime +90 2>/dev/null | head -20 | while read -r d; do
  printf "%-10s %s\n" "$(du -sh "$d" 2>/dev/null | cut -f1)" "$d"
done
echo

if command -v docker >/dev/null 2>&1; then
  echo "Docker"
  docker system df 2>/dev/null
fi
