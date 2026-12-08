# Using laptop-cleanup from an AI agent

This repository is a command-line tool, not tied to any one assistant. Any agent that can run a shell command can use it.

The tool finds disk space that can be freed and deletes only what the user chooses.

## Protocol

1. Run `python3 laptop-cleanup/scripts/cleanup.py scan --json` (`python` or `py` on Windows). It is read-only.
2. Read `findings`. Each has `id`, `kind`, `label`, `path`, `kb`, `risks`, and `risky`.
3. Show the user the list, grouped by `kind`, with sizes. Show every entry in `risks` next to its item.
4. Ask the user which ids to delete. Do not preselect items where `risky` is true.
5. Preview first: `python3 laptop-cleanup/scripts/cleanup.py delete --ids 1,3,5-7 --dry-run`. Then run it without `--dry-run`. Use `delete --all-safe` for everything without a risk.
6. Items with risks are skipped unless you add `--allow-risky`. Add it only for items the user confirmed by name after seeing the risk.
7. Read the JSON result: `cleared_kb`, `by_label`, `skipped`, `failed`, `free_kb_before`, `free_kb_after`. Tell the user.

## Rules

- Be honest about what the tool reports. Do not drop or soften a risk, and do not claim something was deleted if `skipped` or `failed` says otherwise.
- Never delete without the user's choice. Never remove files yourself, only through `delete`.
- Always scan before deleting. Ids expire after 24 hours.
- `unclassified` entries are information only and cannot be deleted.
- The tool refuses protected paths. Report refusals to the user and do not work around them.

Claude Code users can install `laptop-cleanup/` as a skill. It wraps the same commands.
