# Automation

n8n, k's automation: container 113, `n8n`, on `pve`. k asked for this repository on 2026-12-26. `README.md` has everything.

- Change the container only through `create.sh` and `compose.yaml`, so that it can be made again. Run it on `pve` with `--apply`, and `test.sh` after it.
- `/srv/n8n` in the container holds k's workflows, logins and the key that encrypts them. **There is no second copy.** Never delete, move or print it.
- **Never give it a way to the other machines over Tailscale** without k's OK. Tailscale SSH lets in whoever connects from one of k's
  machines, so a workflow could become `root` on `pve`.
- k approves anything that deletes, sends, orders or pushes. A workflow that does one of those waits for k first.
- It gets its own read-only key for the vault, when k says so. Never the files or the database.
- This repository is public. Never put in: passwords, keys, the full Tailscale name, exported workflows with private details, or the name of any company.
- After a change to its address, size or place, update ServerDocumentation in the same sitting.
