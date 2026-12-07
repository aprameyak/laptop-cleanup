---
name: laptop-cleanup
description: Find and safely reclaim disk space on a Mac. Use when the user says their laptop is full, slow, or asks to clean up, free space, or clear caches, old downloads, dev junk, or unused apps.
---

# Laptop Cleanup

Reclaim disk space without deleting anything the user needs. Scan first, report, get approval, then delete.

## Workflow

1. Run `scripts/scan.sh` and read the output. It is read-only.
2. Present findings as a table: category, size, path, risk (safe, review, or keep).
3. Ask which categories to clean. Never delete anything the user has not approved.
4. Run the approved cleanups using the commands below.
5. Run `scripts/scan.sh` again and report how much space was freed.

## Categories

Safe, regenerated automatically:
- `~/Library/Caches`: delete contents, not the folder
- `~/.npm/_cacache`, `~/Library/Caches/Homebrew`, `~/.cache`, `~/Library/Caches/pip`
- `~/.Trash`: confirm with the user before emptying
- Xcode `DerivedData`: `~/Library/Developer/Xcode/DerivedData`
- Old simulators: `xcrun simctl delete unavailable`

Review with the user first:
- `~/Downloads`: list files older than 90 days and large installers (`.dmg`, `.pkg`, `.zip`)
- Docker: `docker system df`, then `docker system prune` (add `-a --volumes` only with explicit approval)
- Stale `node_modules` in projects untouched for 90+ days
- Python virtualenvs, `target/` and `build/` directories in old projects
- iOS device backups in `~/Library/Application Support/MobileSync/Backup`
- Unused apps in `/Applications` that have not been opened in a year
- Time Machine local snapshots: `tmutil listlocalsnapshots /`

Never touch without being asked by name:
- `~/Documents`, `~/Desktop`, `~/Pictures`, `~/Library/Mail`, `~/Library/Keychains`
- Anything under version control with uncommitted changes
- `.ssh`, `.gnupg`, `.env` files

## Commands

```sh
brew cleanup --prune=all
npm cache clean --force
rm -rf ~/Library/Developer/Xcode/DerivedData/*
find ~/Downloads -type f -mtime +90 -maxdepth 1
find ~/code -name node_modules -type d -prune -mtime +90
```

## Rules

- Prefer moving to Trash over `rm -rf` for anything in the user's own folders.
- Show the exact paths and total size before deleting.
- Skip a category if a command fails, and say so in the report.
- Do not run `sudo` unless the user asks.
