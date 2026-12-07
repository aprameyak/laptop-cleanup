---
name: laptop-cleanup
description: Free disk space on a Mac or Linux machine with a gated, self-checking process. Use when the user says their laptop is full, slow, or low on storage, or asks to clean up, free space, clear caches, remove old downloads, or delete developer leftovers.
allowed-tools: Bash, Read, Agent, AskUserQuestion
---

# Laptop Cleanup

Frees space by running a scored, reviewed, gated pipeline. High-confidence deletions run on their own. Anything uncertain goes to the user. Anything unsafe never runs.

All safety is enforced in code by `scripts/`, not only by these instructions. Do not delete anything with raw `rm`. Every deletion goes through `scripts/clean.sh`.

## Flow

```
scan -> plan (score + gate) -> critic -> gate
                                          |-- auto  -> dry run -> apply -> verify --+
                                          |-- ask   -> user approval --> apply -----+
                                          |-- never -> report only                  |
                                          '---------------- loop if target unmet <--'
```

## Stages

### 1. Recon
```sh
scripts/scan.sh > "$WORK/scan.tsv"
```
Columns: `size_kb, class, mode, label, path`. Classes are `safe`, `artifact`, `aged`, and `unknown`. A `#disk` line reports free space. Record it as the baseline.

### 2. Plan
```sh
scripts/plan.sh < "$WORK/scan.tsv" > "$WORK/plan.tsv"
```
Adds `confidence` (0-100), `gate`, and `approved`:

| Confidence | Gate | Meaning |
| --- | --- | --- |
| 90-100 | `auto` | Regenerable, nothing suggests it is in use |
| 50-89 | `ask` | Probably fine, but a human should decide |
| 0-49 | `never` | Report only |

Confidence drops for evidence of use or irreversibility: recently modified project, no lockfile, document file types, Trash. Unknown folders start at 20.

### 3. Investigate loop (unknown items only)
For each large `unknown` folder, up to 3 per round and 2 rounds:
1. Inspect it read-only (`ls -la`, `du -sh */`, `file`, look for `CACHEDIR.TAG`, a tool name, a regenerate command).
2. If it is clearly a cache or build output, write `path<TAB>confidence<TAB>evidence` to `$WORK/override.tsv`. Evidence must name the file or fact you saw.
3. Re-run `plan.sh --override "$WORK/override.tsv"`.

Overrides are capped at 89, so Claude can never promote an unknown item to `auto`. A human decides those.

### 4. Critic
Spawn a read-only subagent (`Explore` type) with the prompt in `references/critic.md`, passing the path to `plan.tsv`. It tries to prove each `auto` and `ask` item should not be deleted, and returns `path<TAB>verdict<TAB>reason` where verdict is `approve`, `downgrade`, or `veto`.

```sh
scripts/plan.sh --override "$WORK/override.tsv" --critic "$WORK/critic.tsv" < "$WORK/scan.tsv" > "$WORK/plan.tsv"
```

The critic can only lower an item: `downgrade` caps it at `ask`, `veto` sets it to `never`. If the critic changed anything, run it once more on the new plan. Stop after 2 rounds.

### 5. Gates

**auto**: dry run first, then apply.
```sh
scripts/clean.sh < "$WORK/plan.tsv"
scripts/clean.sh --apply < "$WORK/plan.tsv"
```
Read the dry run. If any item looks wrong, add it to the critic file as a veto and re-plan.

**ask**: batch every `ask` item into one `AskUserQuestion` call, grouped by label (for example Trash, Old downloads, Idle project dependencies, Other). For each group show count, total size, confidence range, and the reason it was held. Offer: delete all, review individually, skip. Write approved paths, one per line, to `$WORK/approve.txt`.
```sh
scripts/plan.sh --override ... --critic ... --approve "$WORK/approve.txt" < "$WORK/scan.tsv" | scripts/clean.sh --apply
```
If the session cannot ask the user, treat every `ask` item as `never`.

**never**: not deleted. List in the report with the reason.

Only `ask` items can be approved. `never` items cannot be approved through this flow.

### 6. Verify and loop
Run `scripts/scan.sh` again and compare free space to the baseline.
- If the user gave a target and it is not met, return to stage 1. Maximum 3 passes.
- Stop early when a pass frees less than 50 MB.
- Confirm nothing outside the plan changed: every deleted path appears in `~/.laptop-cleanup/log.tsv`.

### 7. Report
```
Freed 14.2 GB (free space 24 GB -> 38 GB), 2 passes

Auto      8.7 GB   User caches
Auto      2.9 GB   Idle node_modules (6 projects)
Approved  1.1 GB   Old installers (3)
Held      6.6 GB   Old documents in Downloads
Vetoed    1.2 GB   ~/code/live/node_modules (critic: edited 2 days ago)
Failed    -        Docker (daemon not running)
```

## Package manager and Docker cleanup

Run these only when the tool exists (`command -v`), and only after the user approves them in the `ask` batch. They are tool-managed and cannot reach personal files.

| Tool | Command |
| --- | --- |
| Homebrew | `brew cleanup --prune=all` |
| npm | `npm cache clean --force` |
| pip | `pip cache purge` |
| Docker | `docker system prune -f` (dangling only, volumes kept) |
| Xcode | `xcrun simctl delete unavailable` |

System-level cleanup that needs `sudo` (apt, journal logs, system caches) is out of scope. Mention it in the report.

## What the scripts refuse, always

`clean.sh` rejects any path that is outside the home directory, fewer than two levels below it, a credential file (`.env`, `*.pem`, `id_rsa*`, `*.kdbx`), tracked by git, or inside or above a protected folder (`Documents`, `Desktop`, `Pictures`, `Movies`, `Music`, `.ssh`, `.gnupg`, `.aws`, cloud sync folders, `Library/Mail`, `Library/Application Support`, and similar). Symlinks are removed, never followed. The scripts refuse to run as root.

## Rules for Claude

- Never bypass the scripts or run `rm -rf` yourself.
- Never raise a gate. Only the critic and the user may change gates, and only downward or by explicit approval.
- Never write evidence you did not observe.
- Skip failures, note them, and continue.
