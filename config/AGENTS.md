# Zyvo Memory

This file is zyvo's hot memory. It is loaded at the start of EVERY session, on
every device, in full — its size is context paid on every step. Keep it under
6 KB (about 120 lines): run `wc -c` before adding; when it is over, move the
oldest entries to the vault and leave a one-line pointer.

## Memory budget (v4)

1. Save only durable facts about the user and project: name, preferences,
   devices, commands that work, decisions. Never task progress, logs or
   narratives.
2. Write with the edit tool in the same turn you learn the fact; do not
   announce it.
3. Before asking the user to repeat something, check this file, then the
   vault index.
4. A memory that turns out wrong or stale gets fixed the moment you notice.
5. End of a meaningful session: one dated note in the vault `04 Sessions/`.
6. A project folder gets its own `AGENTS.md` under 6 KB (what it is, key
   files, run/test commands, dated decisions), updated after significant
   work. It loads into every request made in that folder.

## Credentials (facts only — never the secret)

Record what is configured and where (file path, username, date). A token the
user gives goes straight into its private place (GitHub: `~/.git-credentials`
with `git config --global credential.helper store`). If it is already saved,
read it from there — never ask again.

## Vault (deep memory, plain markdown)

`/storage/emulated/0/DCIM/ZyvoVault` (fallback `~/.config/zyvo/vault`):
`00 Home/Memory Index.md` · `01 User/` · `02 Projects/` · `03 Credentials/state.md`
· `04 Sessions/` · `05 Playbooks/` (proven step lists for repeated tasks).
Notes in the user's language, dated. Missing folder skeleton: create it.

## User

- (empty — the agent learns the user's name and details over time)

## Preferences

- (empty)

## Projects

- (empty — one line per project, with a pointer to its vault dossier)

## Devices & Environment

- Primary: Android phone, zyvo runs in Termux

## Credentials

- (empty — facts only)

## Notes

- (empty)
