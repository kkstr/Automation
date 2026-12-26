# Automation

n8n at k's home, container 113 on Proxmox: what it is, how it is made, and how to make it again. The cluster around it is in
[ServerDocumentation](https://github.com/kkstr/ServerDocumentation). **No passwords or keys belong in here.**

k asked for a container on `pve` that runs n8n (2026-12-26). The settings are Claude's proposal.

| | |
| --- | --- |
| Where | Container 113, `n8n`, on `pve`. Debian 13, without rights on the node, 4 threads, 4 GB memory, 32 GB disk |
| Program | n8n 3.7.6 in Docker, because n8n 3 isn't offered in another way. The versions are fixed in [compose.yaml](compose.yaml) |
| Page | `https://n8n.` and the rest of k's Tailscale name. Only over Tailscale, where port 5678 answers too. k connected it and made the owner's account on 2026-12-26 |
| Updates | Debian, Docker and Tailscale by themselves, which can restart n8n for a moment. n8n only by hand, see below |
| Names | It asks Quad9, not Pi-hole, so it doesn't need `pve2` |
| At home | Nothing answers at its home address, which the modem picks. It needs no reservation |
| Data | `/srv/n8n` inside: workflows, logins, history (SQLite), and the key that encrypts the logins |
| Code steps | JavaScript and Python run in a second container, `runners`, without internet or home network. The HTTP step can reach both |
| Turned off | Steps that run commands, or read, write or watch files. n8n's reports to its makers |
| Way in | On `pve`: `pct enter 113` |

There is no second copy of the data.

**Tailscale only lets connections in, with two exceptions: the vault, and Ollama on the main PC.** Tailscale SSH lets in whoever connects from one of k's machines, so a workflow with
a free way out could try to become `root` on `pve`.

## The vault, read-only

k asked for a read-only link (2026-12-26). In a workflow the vault is `http://vault:7300`. A small forwarder in the container, `vault-link`, listens there
for n8n only and connects to that one port. Code steps can't use it. **What makes it read-only is the key:** the vault refuses every change with one that was made
with `--read-only`. k makes it once, on `vault`:

```bash
sudo pdmlite key-add n8n --read-only
```

In n8n: **Credentials > Header Auth**, name `Authorization`, value `Bearer ` and the key. Then an HTTP Request step with it, such as
`GET http://vault:7300/api/v1/files`. To take it back: `sudo pdmlite key-revoke n8n`.

## Claude, with k's subscription

n8n's own Claude steps need an API key, which is billed separately. Instead, n8n asks Claude Code on `vault` over SSH (k, 2026-12-26). Claude Code that is signed in with a
subscription [uses the subscription's limits](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-plan), which it shares with k's own use.

[n8n-claude.sh](https://github.com/kkstr/VaultServer/blob/main/setup/n8n-claude.sh) sets it up on `vault`. In n8n, an **SSH** credential with a private key: host `192.168.0.110`, port 22, user `agent`. Then
an SSH step, **Execute Command**, with the question itself as the command. The answer is JSON in `stdout`, and `result` in it is the text.

- What n8n sends is only ever a question. Claude has no tools there: it can't read files, run anything or reach the vault. A workflow gives it what it needs in the question.
- **Text from outside, such as an email, can try to steer the answer.** So a workflow never deletes, sends or orders by an answer alone: k approves first.
- One question at a time, 10 minutes each at most.
- The subscription's token was made on 2026-12-26 and lasts a year. Before it ends, on `vault`: `sudo -iu agent claude setup-token`, then `n8n-claude.sh --token`.
- `total_cost_usd` in an answer is what it would cost with an API key. With the subscription it isn't billed.

## Connect it, once

Done on 2026-12-26. After a rebuild it is needed again.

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

## Ollama on the main PC

k asked for it on 2026-12-26. Simple bulk work goes to the RTX 5080 (`gemma4:12b`), which costs nothing. In a workflow it is `http://ollama.internal:11434`, through a forwarder like the vault's,
`ollama-link`. Ollama has no password and only listens on the PC itself, so Tailscale offers that one port to k's own devices. Once, on the main PC:

```powershell
tailscale serve --bg --tcp 11434 tcp://127.0.0.1:11434     # to undo it: tailscale serve --tcp=11434 off
```

- **The PC sleeps when it isn't needed.** A workflow first asks whether Ollama is there, and has another way if not.
- `keep_alive: 0` in a question gives the graphics memory back at once, so that it doesn't get in the way of a game or SOLIDWORKS.

## Workflows

| File | What | State |
| --- | --- | --- |
| [vault-summary.json](workflows/vault-summary.json) | At 18:00 it reads the vault's log of the last 24 hours, and Ollama sums it up. If the main PC sleeps, Claude does. It only reads. The summary stays in n8n, under **Executions** | In n8n since 2026-12-26. Off until k publishes it |
| [improvement-review.json](workflows/improvement-review.json) | At 03:00 Claude reviews a part of one repository. What it finds waits in n8n | In n8n since 2026-12-26. Off until k publishes it |
| [improvement-approval.json](workflows/improvement-approval.json) | The page where k says yes or no to each finding. A yes makes an issue on GitHub | In n8n since 2026-12-26. Off until k publishes it |

To bring one in, or back to what is here (this replaces the one in n8n), on `pve`. The credentials in the file are only names and numbers, without the keys:

```bash
pct push 113 vault-summary.json /tmp/w.json
pct exec 113 -- docker cp /tmp/w.json n8n-n8n-1:/tmp/w.json
pct exec 113 -- docker exec n8n-n8n-1 n8n import:workflow --input=/tmp/w.json
```

### Continuous improvement

k asked for it on 2026-12-26. How it works is Claude's proposal.

1. **Review, every night.** It takes the repository that was looked at longest ago and has something new, and sends Claude up to 85 KB of its files: changed ones first, then ones never seen.
   Claude answers with at most 5 findings. n8n remembers which version of each file was reviewed, so unchanged code isn't asked about twice, and a night with nothing new costs nothing.
2. **Approval, when k likes.** The page is `/form/improvements` at n8n's address. It shows the 10 most important findings. **Nothing goes to GitHub before k says yes there.** A no is remembered, and Claude is told not to
   bring it up again.
3. **The fix** is ordinary work: Claude Code on the main PC takes an issue and makes a pull request, and k approves it. The merged change is reviewed again some night.

- **Security findings never become issues,** because the repositories are public. After a yes they are marked `accepted` in the table `improvements`, under **Data tables** in n8n.
- It covers PDMLite, VaultServer, VaultAssist, StorageServer, Automation, ServerDocumentation and FastLib. The list is in the step **Repositories**. They must be public, because it reads them without a login.
- Left out: lock files, data files, VBA, FastLib's `reference` folder, and files over 85 KB. The rule is at the top of **Choose what to review**.
- The first round takes about 59 nights, mostly PDMLite and FastLib. **Try it now** does one more part. Each uses some of k's Claude subscription: the two tried would have cost $0.15 and $0.20 with an API key.
- Claude only sees that night's files, so a finding can be wrong. Check it against the code before changing anything.
- If Claude's answer can't be read, the run fails, and those files come back later. Nobody is told by email: look under **Executions**.
- The page has no login of its own. Like the rest of n8n, it is only reachable from k's machines on Tailscale.

**The GitHub login, once.** Without it the page works, but no issues are made, and those findings keep waiting. At <https://github.com/settings/personal-access-tokens/new>: only these seven repositories, and only **Issues: Read and write**. In n8n, open
**Improvement approval > Make the issue** and make a new **Header Auth** credential there: name `Authorization`, value `Bearer ` and the token. Keep the token in Dashlane. Bringing the workflow in again from its file removes this choice, so pick the credential again after that.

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
run, they can't reach the internet or the home network, n8n reaches the vault and gets nothing there without a key, and n8n works after a restart. The test takes about a minute and a half, mostly n8n starting twice.

The same day k listed the vault's files from an HTTP Request step, and got an answer from Claude through an SSH step. The vault summary ran both ways:
Ollama took 18 seconds, and Claude 7 with the link to the main PC closed.

Both improvement workflows ran in a second, empty n8n, with real files from GitHub and a stand-in for GitHub's issues: finding, a second run with nothing new, yes, no, a security finding, a refusal by GitHub, and no GitHub login.
Claude's part was tried apart from it, on `vault`, with two real questions of 39 and 87 KB, which took under a minute each.

**Not tried:** the improvement workflows in k's own n8n, a real issue on GitHub, the vault summary at its own time, a main PC that really sleeps, a change to the vault with n8n's key, which must be refused, an upgrade, and bringing back a copy of the data. `pve` reports when the container stops or its disk gets full.
The Pi's check that n8n answers is written in [VaultAssist](https://github.com/kkstr/VaultAssist/blob/main/gatus/README.md), not installed yet.
