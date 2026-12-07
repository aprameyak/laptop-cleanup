# laptop-cleanup

A [Claude Code](https://claude.com/claude-code) skill that finds and safely reclaims disk space on macOS.

It scans for caches, old downloads, developer leftovers, and container data, then clears them on its own and reports what it freed. No prompts.

## Features

- Read-only scan with a clear size breakdown
- Fully autonomous: scans, cleans, verifies, and reports in one run
- Three tiers: safe, clean by default, protected
- Developer-aware: Xcode, Homebrew, npm, pip, Docker, stale `node_modules`
- Before and after comparison of free space
- Never uses `sudo` or deletes personal folders on its own

## Requirements

- macOS
- Claude Code
- Optional: Docker, Homebrew, Xcode (checked only if installed)

## Install

Personal, available in every project:

```sh
git clone https://github.com/aprameyak/laptop-cleanup.git
cp -r laptop-cleanup/laptop-cleanup ~/.claude/skills/
```

Per project:

```sh
cp -r laptop-cleanup/laptop-cleanup .claude/skills/
```

## Usage

Ask in plain language:

> My laptop is almost full, can you clean it up?

Claude scans, deletes everything in the safe and clean-by-default tiers, and reports the space freed.

You can also run the scan on its own:

```sh
~/.claude/skills/laptop-cleanup/scripts/scan.sh
```

| Variable | Default | Purpose |
| --- | --- | --- |
| `STALE_DAYS` | `90` | Age threshold for old downloads and `node_modules` |
| `SEARCH_DEPTH` | `5` | How deep to look for `node_modules` under `~` |

## What gets scanned

| Area | Examples |
| --- | --- |
| Caches | `~/Library/Caches`, npm, pip, Homebrew |
| Developer | Xcode DerivedData, simulators, archives |
| Storage | Downloads, Trash, iOS backups |
| Projects | Stale `node_modules` |
| System | Docker usage, Time Machine snapshots |

## Safety

This skill deletes files without asking. It will not touch `Documents`, `Desktop`, `Pictures`, `Mail`, SSH keys, or `.env` files, never uses `sudo`, and refuses paths outside your home directory. Everything it removes is cache or regenerable data, but old downloads and the Trash are not recoverable. Use at your own risk.

## Contributing

Issues and pull requests are welcome. Keep changes small and focused.

## License

[MIT](LICENSE)
