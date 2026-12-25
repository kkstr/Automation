# Automation

n8n at k's home, container 113 on Proxmox: what it is, how it is made, and how to make it again. The cluster around it is in
[ServerDocumentation](https://github.com/kkstr/ServerDocumentation). **No passwords or keys belong in here.**

k asked for a container on `pve` that runs n8n (2026-12-26). The settings are Claude's proposal.

| | |
| --- | --- |
| Where | Container 113, `n8n`, on `pve`. Debian 13, without rights on the node, 4 threads, 4 GB memory, 32 GB disk |
| Program | n8n 3.7.6 in Docker, because n8n 3 isn't offered in another way. The versions are fixed in [compose.yaml](compose.yaml) |
| Page | `https://n8n.` and the rest of k's Tailscale name, once k has connected it. Only over Tailscale, where port 5678 answers too |
| Updates | Debian, Docker and Tailscale by themselves, which can restart n8n for a moment. n8n only by hand, see below |
| Names | It asks Quad9, not Pi-hole, so it doesn't need `pve2` |
| At home | Nothing answers at its home address, which the modem picks. It needs no reservation |
| Data | `/srv/n8n` inside: workflows, logins, history (SQLite), and the key that encrypts the logins |
| Code steps | JavaScript and Python run in a second container, `runners`, without internet or home network. The HTTP step can reach both |
| Turned off | Steps that run commands, or read, write or watch files. n8n's reports to its makers |
| Way in | On `pve`: `pct enter 113` |

There is no second copy of the data.

**Tailscale only lets connections in.** Workflows can't reach the vault yet, because it only answers on Tailscale. That is on purpose: Tailscale SSH
lets in whoever connects from one of k's machines, so a workflow with that way out could try to become `root` on `pve`. It needs rules in Tailscale first.

## Connect it, once

On `pve`. The first command shows a link, which k opens and approves. The second makes the page:

```bash
pct exec 113 -- tailscale up --hostname n8n --accept-dns=false
bash Automation/create.sh --apply
pct exec 113 -- tailscale serve status     # shows the address
```

1. If it says that certificates are off, turn on **HTTPS Certificates** at <https://login.tailscale.com/admin/dns>, and run the second one again. This puts the machine's
   full Tailscale name in a public list of certificates.
2. At <https://login.tailscale.com/admin/machines>, turn off key expiry for `n8n`. Otherwise it drops off after some months.
3. Open the page and make the owner's account, with a password from Dashlane. **Until then, whoever opens it first becomes the owner.**
4. Save n8n's encryption key in Dashlane. Without it, the logins in a backup can't be read. This shows it: `pct exec 113 -- jq -r .encryptionKey /srv/n8n/config`

## Build it again, or change it

From a clone on the main PC, copy the files to `pve`:

```bash
ssh root@192.168.0.10 mkdir -p Automation
scp create.sh test.sh compose.yaml root@192.168.0.10:Automation/
```

Then on `pve`:

```bash
bash Automation/create.sh             # checks, changes nothing
bash Automation/create.sh --apply     # makes it, or brings it up to date
bash Automation/test.sh               # tries it with a second, empty n8n that it removes again
```

**A newer n8n:** change the version and the digest of both images in `compose.yaml`, to the same version, then the same steps. The digests are on
[Docker Hub](https://hub.docker.com/r/n8nio/n8n/tags). n8n changes its data when it is upgraded, so make a copy first. Going back needs that copy.

## What has been tried

On 2026-12-26: making it from nothing, running `create.sh` again, a restart of the container, and everything in [test.sh](test.sh): JavaScript and Python steps
run, they can't reach the internet or the home network, and n8n works after a restart. The test takes about a minute and a half, mostly n8n starting twice.

**Not tried:** Tailscale and the page, an upgrade, and bringing back a copy of the data. The Pi doesn't check n8n itself yet, but `pve` reports it when the
container stops or its disk gets full.
