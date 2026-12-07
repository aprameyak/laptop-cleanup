# laptop-cleanup

A Claude Code skill that finds and safely reclaims disk space on a Mac.

It scans caches, downloads, dev leftovers, and Docker, shows what it found, and only deletes what you approve.

## Install

```sh
git clone https://github.com/aprameyak/laptop-cleanup.git
cp -r laptop-cleanup/laptop-cleanup ~/.claude/skills/
```

Then ask Claude to clean up your laptop.

## What it checks

- App and package manager caches
- Trash and old downloads
- Xcode derived data and simulators
- Docker images and volumes
- Stale `node_modules`
- iOS backups

## License

MIT
