---
name: laptop-cleanup
description: Free disk space on a Mac or Linux machine. Use when the user says their laptop is full, slow, or low on storage, or asks to clean up, free space, clear caches, remove old downloads, or delete developer leftovers.
allowed-tools: Bash, Read, AskUserQuestion
---

# Laptop Cleanup

One script does the work: `scripts/cleanup.sh`. It finds caches, trash, old downloads, and rebuildable project folders, scores each by confidence, removes the safe ones, and holds the uncertain ones for the user. Safety rules are enforced in the script, not by Claude.

## Run it

```sh
scripts/cleanup.sh --yes
```

`--yes` makes it non-interactive. It removes only high-confidence items and writes everything uncertain to a held list. Add `--dry-run` first if the user wants a preview.

Useful options: `--target-gb N` to keep going until N GB are free, `--stale-days N`, `--quiet`, `--verbose`. Run `scripts/cleanup.sh help` for all of them.

## If items are held

The output ends with `Held for approval: N items` and a path to `held.tsv` (path is column 5, label is column 4, confidence is column 6).

1. Group the held items by label. Show each group with count and total size in a single `AskUserQuestion`. Mention low-confidence reasons (recent edits, document file types).
2. Write the approved paths, one per line, to a file.
3. Re-run with the approvals:

```sh
scripts/cleanup.sh --yes --approve-file approved.txt
```

Ask once, in one batch. Do not ask per item. Do not ask again for groups the user skipped.

## Report

Relay the script's summary: space cleared by category, what was held, what was left alone, and free space before and after. Keep it short.

## Rules

- Never delete anything with `rm` yourself. Everything goes through `cleanup.sh`.
- Never edit the script's protected list or its guards to get around a refusal.
- Items listed as "not classified, left alone" are shown to the user only. Do not investigate and delete them.
- If the script reports an unsupported system or refuses to run, tell the user why and stop.
