# laptop-cleanup

A [Claude Code](https://claude.com/claude-code) skill and standalone script that frees disk space on macOS and Linux.

Run one command. Safe things are removed right away, uncertain things are grouped into a single question, and personal folders are never touched.

```sh
scripts/cleanup.sh
```

```
Cleared 11.6 GB
  8.7 GB    User caches
  2.9 GB    npm cache

Needs your OK:
  1) 6.6 GB   Old download (12)
  2) 1.4 GB   Project node_modules (3)
Delete which? [1,3 / +N always / !N never / a / Enter=skip]
```

## What makes it different

- **Discovers instead of hardcoding.** Finds caches through the standard `CACHEDIR.TAG` marker and XDG paths, and finds rebuildable project folders (`node_modules`, `target`, virtualenvs, build output, and more) by checking manifests and whether git ignores them.
- **Scores every item.** Confidence comes from evidence: project recently edited, no lockfile, document file types, Trash. 90 and up is removed, 50 to 89 is asked about, below 50 is left alone.
- **Reviews itself.** A second pass checks for open files, recent writes, and uncommitted changes before anything is deleted.
- **Asks once.** One grouped question per run. Answer `+N` to always auto-approve a kind of item, or `!N` to never be asked about it again.
- **Guards in code.** Refuses paths outside your home, credential files, git-tracked files, and anything in or above `Documents`, `Desktop`, `Pictures`, `.ssh`, cloud sync folders and similar. Never follows symlinks, never runs as root.
- **Quiet.** Grouped totals, not a wall of paths. `--verbose` if you want the list.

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

Ask Claude in plain language:

> My laptop is almost full, can you clean it up?

Or run the script directly:

```sh
scripts/cleanup.sh              # clean, ask once about the uncertain items
scripts/cleanup.sh --dry-run    # preview only
scripts/cleanup.sh --yes        # never prompt, remove only the safe items
scripts/cleanup.sh --target-gb 50
```

| Option | Purpose |
| --- | --- |
| `--dry-run` | Show what would be removed, delete nothing |
| `--yes` | Never ask. Remove only the safe items |
| `--approve-file FILE` | Paths approved from the ask group |
| `--veto-file FILE` | Paths that must never be deleted |
| `--target-gb N` | Keep cleaning until N GB are free |
| `--stale-days N` | Age threshold, default 90 |
| `--verbose`, `--quiet` | Control output |

Every deletion is logged to `~/.laptop-cleanup/log.tsv`. Remembered answers live in `~/.laptop-cleanup/always.txt` and `never.txt`.

## Tests

```sh
tests/test.sh
```

Runs the full pipeline against a throwaway home directory. Nothing outside it is touched.

## Requirements

macOS, Linux or another Unix, with Bash 3.2 or later. Windows users can run it under WSL.

## Contributing

Issues and pull requests are welcome. Keep changes small and focused.

## License

[MIT](LICENSE)
