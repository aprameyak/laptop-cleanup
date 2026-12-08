---
name: laptop-cleanup
description: Find disk space that can be freed on a Mac, Linux, or Windows machine and delete only what the user picks. Use when the user says their laptop is full, slow, or low on storage, or asks to clean up, free space, clear caches, remove old downloads, or delete developer leftovers.
allowed-tools: Bash, AskUserQuestion
---

# Laptop Cleanup

A script finds what can be freed. The user decides what to delete. Nothing is removed until they choose.

Use `python3` below. On Windows use `python` or `py`.

## Steps

1. Scan. This is read-only.

```sh
python3 scripts/cleanup.py scan --json
```

2. Show the user the findings as a numbered list: id, size, what it is, and its path for projects and downloads. Group by `kind` (cache, project, download, trash).
3. For every finding with `risks`, show the risk text next to it, in the user's view of the list. Do not hide or soften them.
4. Ask which ids to delete. Make it easy: offer "everything without a warning" as one choice. Never preselect an item that has a risk.
5. Delete only the ids the user chose.

```sh
python3 scripts/cleanup.py delete --ids 1,3,5-7
python3 scripts/cleanup.py delete --all-safe
```

Run it once with `--dry-run` first, then for real. Items with a risk are skipped unless you add `--allow-risky`. Add that only for items the user confirmed by name after you showed the risk.

6. Report what was cleared per label and the free space before and after.

## Rules

- Report exactly what the script reports. Do not claim something was deleted if `skipped` or `failed` says otherwise.
- Never delete without the user choosing. Never use `rm` yourself, only `cleanup.py delete`.
- Do not run `delete` before a fresh `scan`. Ids come from the last scan and expire after 24 hours.
- Items under `unclassified` are shown for information only and cannot be deleted by this tool.
- The script refuses protected paths (Documents, Desktop, Pictures, keys, cloud folders, anything outside the home folder). If it skips something, tell the user. Do not try to get around it.
- If the script exits with an error, show the message and stop.

Run `python3 scripts/cleanup.py --help` for every option.
