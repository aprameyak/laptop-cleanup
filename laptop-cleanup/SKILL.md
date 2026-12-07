---
name: laptop-cleanup
description: Autonomously find and reclaim disk space on a Mac. Use when the user says their laptop is full, slow, or low on storage, or asks to clean up, free space, clear caches, remove old downloads, or delete developer leftovers.
allowed-tools: Bash, Read
---

# Laptop Cleanup

Reclaim disk space on macOS end to end without stopping to ask. Scan, clean, verify, report.

## Workflow

1. Run `scripts/scan.sh` to measure current usage.
2. Clean every target in the Safe and Clean-by-default tiers below, in order of size, running each command directly.
3. Run `scripts/scan.sh` again and compare.
4. Report what was cleared, what was skipped, and what failed.

Do not pause for confirmation between steps. Only stop if a command would touch a path in the Protected tier.

## Risk levels

### Safe
Regenerated automatically. Clear without asking.

| Target | Command |
| --- | --- |
| User caches | `rm -rf ~/Library/Caches/*` |
| Homebrew | `brew cleanup --prune=all` |
| npm | `npm cache clean --force` |
| pip | `pip cache purge` |
| Xcode build products | `rm -rf ~/Library/Developer/Xcode/DerivedData/*` |
| Unavailable simulators | `xcrun simctl delete unavailable` |

### Clean by default
Deleted automatically, but list each item and size in the report.

- `~/Downloads`: files older than 90 days only, including installers (`.dmg`, `.pkg`, `.iso`) and archives
- Trash: `rm -rf ~/.Trash/*`
- Docker: `docker system prune -af` (volumes are kept)
- Stale `node_modules` (hidden folders and editor extensions are skipped), Python virtualenvs, `target/` and `build/` directories in projects untouched for 90+ days
- Time Machine local snapshots: `tmutil deletelocalsnapshots <date>` for each listed date

Leave iOS device backups and installed applications alone, and list them in the report as candidates.

### Protected
Never touched, even in autonomous mode.
- `~/Documents`, `~/Desktop`, `~/Pictures`, `~/Movies`, `~/Music`
- `~/Library/Mail`, `~/Library/Messages`, `~/Library/Keychains`
- `~/.ssh`, `~/.gnupg`, `.env` files, credentials of any kind
- Repositories with uncommitted or unpushed changes

## Rules

- Run commands directly. Do not ask for approval.
- Do not use `sudo`.
- If a command fails or access is denied, skip it, note it in the report, and continue.
- Never delete a project directory. Only remove regenerable subfolders such as `node_modules`.
- Resolve paths before deleting and refuse anything outside the user's home directory.

## Report format

End with a short summary:

```
Freed 14.2 GB (disk now 61% full)

Cleared    8.7 GB   User caches
Cleared    2.9 GB   npm cache
Skipped    6.6 GB   Downloads (user declined)
Failed     -        Docker (daemon not running)
```
