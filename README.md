# laptop-cleanup

[![test](https://github.com/aprameyak/laptop-cleanup/actions/workflows/test.yml/badge.svg)](https://github.com/aprameyak/laptop-cleanup/actions/workflows/test.yml)

Finds disk space you can free on macOS, Linux, or Windows, shows you the list, and deletes only what you pick.

Works from the terminal, and with any AI agent that can run a shell command (Claude, Codex, Cursor, Gemini, and others).

```
Found 14.2 GB you can free. Nothing is deleted until you choose.

Caches (rebuild themselves automatically)
    1  8.7 GB   User caches
    2  2.9 GB   npm cache

Project folders (reinstall or rebuild with the project's tools)
    3  1.4 GB   Project node_modules  ~/code/web/node_modules
    4  900 MB   Project node_modules  ~/code/live/node_modules
           ! project edited in the last 7 days

Old downloads (files you may still want)
    5  1.2 GB   Old download  ~/Downloads/installer.dmg
    6  300 MB   Old download  ~/Downloads/thesis-final.pdf
           ! looks like a personal document

Trash (already deleted once)
    7  3.0 GB   Trash
           ! cannot be recovered once emptied

Delete which? [numbers like 1,3,5-7 / s = everything without a warning / Enter = none]
```

> **Disclaimer: this tool deletes files, and deletions are permanent.**
> When an AI agent runs it for you, you are trusting that agent to show you the real list, pass on every warning, and delete only what you chose. AI agents make mistakes.
> Read the list yourself before you approve anything, try `--dry-run` first, keep backups of anything you care about, and never run it unattended. The safeguards below reduce risk but do not remove it. The software is provided as is, without warranty (see [LICENSE](LICENSE)).

## How it works

- **Automatic discovery.** Finds caches through standard locations and the `CACHEDIR.TAG` marker, and rebuildable project folders (`node_modules`, `target`, virtualenvs, build output and more) by checking manifests and whether git ignores them. Nothing is configured.
- **You decide.** Every finding is listed. Only the ids you choose are deleted.
- **Clear warnings.** Obvious risks are called out on the item: Trash can't be recovered, a project was edited recently, uncommitted changes, no lockfile, a file that looks like a personal document, a file open in another program.
- **Hard limits.** The tool will not delete anything outside your home folder, credential files, git-tracked files, or anything in or above `Documents`, `Desktop`, `Pictures`, `.ssh`, cloud sync folders and similar. It never follows symlinks and refuses to run as root, even if you ask.

## Safeguards

- **Nothing is deleted until you choose.** `scan` is read-only. `delete` only acts on ids you name.
- **Warnings need a second yes.** Items with a risk are never included in `--all-safe`. Deleting one from a script requires `--allow-risky`, which an agent should pass only after you confirmed that specific item. In the interactive session you are asked again.
- **Protected paths are refused at delete time**, even if the scan file is edited: anything outside your home folder, credential files, git-tracked files, and anything in or above `Documents`, `Desktop`, `Pictures`, `.ssh`, cloud sync folders and similar.
- **Stale or changed items are skipped.** Ids expire after 24 hours, and an item modified since the scan is skipped until you scan again.
- **Symlinks are never followed**, and the tool refuses to run as root.
- **You can opt things out** with `--exclude-file`, or permanently by listing paths in `~/.laptop-cleanup/exclude.txt`.
- **Everything deleted is logged** to `~/.laptop-cleanup/log.tsv`.
- **Tested on Linux, macOS and Windows** in CI against a throwaway home folder.

## Install

```sh
git clone https://github.com/aprameyak/laptop-cleanup.git
cd laptop-cleanup
python3 laptop-cleanup/scripts/cleanup.py
```

Needs Python 3.9 or newer and nothing else. The examples use `python3` on macOS, Linux, and other Unix systems; on Windows use `python` or the `py` launcher instead.

For Claude Code, copy the skill folder so Claude can run it for you:

```sh
cp -r laptop-cleanup ~/.claude/skills/
```

## Usage

On Windows, `python3` is often not on PATH: use `python` (or the `py` launcher) in place of `python3` in the commands below, including the test command under [Tests](#tests).

Interactive, in a terminal:

```sh
python3 laptop-cleanup/scripts/cleanup.py
```

Scripted or from an agent:

```sh
cleanup.py scan --json                 # list findings, delete nothing
cleanup.py delete --ids 1,3,5-7        # delete the ids you chose
cleanup.py delete --all-safe           # delete everything without a warning
cleanup.py delete --ids 4 --allow-risky   # delete an item that has warnings, after you confirmed it
cleanup.py delete --ids 2 --dry-run    # preview
```

| Option | Purpose |
| --- | --- |
| `--json` | Machine-readable output |
| `--stale-days N` | Age threshold for old downloads and project folders, default 90 |
| `--depth N` | How deep to search for project folders, default 5 |
| `--exclude-file FILE` | Paths (one per line) that are never listed or deleted |
| `--dry-run` | With `delete`, show what would go |
| `--allow-risky` | With `delete`, also delete chosen items that have warnings |

Every deletion is logged to `~/.laptop-cleanup/log.tsv`.

## Using it from an AI agent

See [AGENTS.md](AGENTS.md) for the agent protocol and [SKILL.md](laptop-cleanup/SKILL.md) for the assistant integration guide. The agent scans, shows you the list with risks, asks which to delete, then deletes only those.

## Tests

```sh
python3 -m unittest discover -s tests -v
```

Runs against a throwaway home folder, so nothing on your machine is touched. CI runs the suite on Linux, macOS and Windows.

## Requirements

Python 3.9 or newer. macOS, Linux, other Unix, or Windows.

## Contributing

Issues and pull requests are welcome. Keep changes small and focused.

## License

[MIT](LICENSE)
