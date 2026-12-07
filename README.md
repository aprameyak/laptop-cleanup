# laptop-cleanup

A [Claude Code](https://claude.com/claude-code) skill that frees disk space on macOS and Linux with a scored, reviewed, gated process.

Safe deletions run on their own. Uncertain ones go to you. Unsafe ones never run.

## How it works

```
scan -> plan (score + gate) -> critic -> gate
                                          |-- auto  -> dry run -> apply -> verify --+
                                          |-- ask   -> your approval --> apply -----+
                                          |-- never -> report only                  |
                                          '---------------- loop if target unmet <--'
```

1. **Scan** finds caches, trash, old downloads, stale project dependencies, and large unknown folders.
2. **Plan** gives every item a confidence score from evidence (project recently edited, no lockfile, document file type) and sorts it into `auto` (90+), `ask` (50-89), or `never` (under 50).
3. **Investigate** loops on unknown folders. Claude can only raise them to `ask`, never `auto`.
4. **Critic** is a separate read-only agent that tries to prove each deletion is wrong. It can only lower a gate.
5. **Gates** run `auto` items after a dry run, batch `ask` items into one question for you, and report `never` items.
6. **Verify** rescans, loops up to three passes if a space target is unmet, and writes an audit log.

## Safety is in code

`scripts/clean.sh` enforces the rules regardless of what Claude decides. It refuses paths outside your home directory, credential files, git-tracked files, and anything in or above `Documents`, `Desktop`, `Pictures`, `.ssh`, cloud sync folders and similar. It never follows symlinks and never runs as root.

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

Claude runs the pipeline, deletes only high-confidence items, asks you about the rest, and reports the space freed.

You can also run the scan on its own:

```sh
~/.claude/skills/laptop-cleanup/scripts/scan.sh
```

Preview what a cleanup would remove:

```sh
scripts/scan.sh | scripts/plan.sh | scripts/clean.sh
```

| Variable | Default | Purpose |
| --- | --- | --- |
| `STALE_DAYS` | `90` | Age threshold for old downloads and `node_modules` |
| `SEARCH_DEPTH` | `5` | How deep to look for `node_modules` under `~` |

## Scripts

| Script | Purpose |
| --- | --- |
| `scan.sh` | Read-only discovery, prints a TSV of candidates |
| `plan.sh` | Scores confidence and assigns gates, merges critic verdicts and approvals |
| `clean.sh` | Dry-runs by default, deletes with `--apply`, enforces all guards, logs to `~/.laptop-cleanup/log.tsv` |

## Tests

```sh
tests/test.sh
```

Runs the full pipeline against a throwaway home directory. Nothing outside it is touched.

## Requirements

macOS or Linux, Bash 3.2 or later. Windows users can run it under WSL.

## Contributing

Issues and pull requests are welcome. Keep changes small and focused.

## License

[MIT](LICENSE)
