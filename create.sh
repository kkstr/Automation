#!/bin/bash
# Makes the Linux container that runs n8n on the Proxmox cluster, and checks it. It is safe to run twice: what is there stays,
# and only what is missing or different is done. compose.yaml must be beside it. Run it as root on pve:
#
#   bash create.sh            check only, changes nothing (the default)
#   bash create.sh --apply    make it, or bring its settings and n8n's version up to date
#
# It never deletes data, and never prints a secret. k connects it to Tailscale once, see README.md.
# Exit status: 0 all is as it should be, 3 something is missing or left for k to do, 1 refused or failed.
set -euo pipefail
export LC_ALL=C

id=113
name=n8n
node=pve # Where a new one is made. pve2 has too little memory and space.
card=BC:24:11:6E:38:17 # Always the same made-up network card. Its home address comes from the modem, because nothing uses it.
template=debian-13-standard_13.6-1_amd64.tar.zst
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

fail() { echo "refused: $*" >&2; exit 1; }
case "$#:$*" in
    0:) apply=no ;;
    1:--apply) apply=yes ;;
    *) echo "usage: create.sh [--apply]" >&2; exit 2 ;;
esac

problems=0 todo=0
result() { if [ "$1" = yes ]; then echo "ok:      $2"; else echo "MISSING: $2"; problems=$((problems + 1)); fi; }
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
inside() { pct exec "$id" -- "$@"; }
exists() { pct config "$id" >/dev/null 2>&1; }
running() { [ "$(pct status "$id" 2>/dev/null)" = "status: running" ]; }
has() { pct config "$id" | grep -xE "$1" >/dev/null; } # LINE of its settings, as an expression
compose() { inside docker compose --project-directory /opt/n8n "$@"; }
# Also after an installation that was cut off halfway.
installed() { inside sh -c 'docker compose version && command -v tailscale && command -v jq && systemctl is-enabled docker && systemctl is-enabled tailscaled && [ -z "$(dpkg --audit)" ]'; }
answers() { inside curl -fsS --max-time 5 -o /dev/null http://127.0.0.1:5678/healthz/readiness; }
# Its name on Tailscale. Empty until k has logged it in.
tail_name() { inside sh -c 'tailscale status --json 2>/dev/null | jq -r "select(.BackendState == \"Running\") | .Self.DNSName | rtrimstr(\".\")"'; }
home_address() { inside hostname -I | tr ' ' '\n' | grep -m1 '^192\.168\.0\.'; }
closed_at_home() {
    local a; a=$(home_address) || return 1
    ping -c 1 -W 2 "$a" >/dev/null || return 1 # Otherwise "unreachable" would look like "closed".
    local port; for port in 22 443 5678 5679 7300 11434; do ! timeout 3 bash -c "</dev/tcp/$a/$port" 2>/dev/null || return 1; done
}
same_compose() { [ "$(inside cat /opt/n8n/compose.yaml)" = "$(cat "$here/compose.yaml")" ]; }
right_versions() { # What runs is what compose.yaml says.
    local wanted now
    wanted=$(grep -oE 'sha256:[0-9a-f]{64}' "$here/compose.yaml" | sort)
    now=$(compose ps --status running --format '{{.Image}}' | grep -oE 'sha256:[0-9a-f]{64}' | sort)
    [ "$wanted" = "$now" ]
}
both_run() { [ "$(compose ps --status running -q | wc -l)" = 2 ]; }
only_inbound() { inside pgrep -af '^/usr/sbin/tailscaled .*--tun=userspace-networking$'; }
served() { # And not to the whole internet, which Tailscale calls Funnel.
    local s; s=$(inside tailscale serve status) && grep -F 'proxy http://127.0.0.1:5678' <<<"$s" && ! grep -i 'funnel on' <<<"$s"
}
own_dns() { [ "$(inside awk '$1 == "nameserver" {print $2}' /etc/resolv.conf | paste -sd' ')" = "9.9.9.9 149.112.112.112" ]; }
updates_itself() { [ "$(inside apt-config dump Unattended-Upgrade::Origins-Pattern | grep -cE 'origin=(Docker|Tailscale)"')" = 2 ]; }
# The only ways out over Tailscale: from n8n to one port of the vault, and one of the main PC. NAME MACHINE PORT.
links=("vault-link vault 7300" "ollama-link 100.78.200.119 11434")
link_socket() { # NAME MACHINE PORT
    cat <<END
# Written by Automation/create.sh.
[Unit]
Description=Lets n8n reach port $3 of $2 over Tailscale, and nothing else there
[Socket]
# Docker's own address in this container.
ListenStream=172.17.0.1:$3
FreeBind=yes
Accept=yes
MaxConnections=32
[Install]
WantedBy=sockets.target
END
}
link_service() {
    cat <<END
# Written by Automation/create.sh.
[Unit]
Description=One connection from n8n to port $3 of $2
CollectMode=inactive-or-failed
[Service]
ExecStart=/usr/local/sbin/$1
StandardInput=socket
StandardOutput=socket
StandardError=journal
END
}
link_program() {
    cat <<END
#!/bin/sh
# Written by Automation/create.sh. systemd starts it for each connection. Only Docker's addresses get through, not the home network.
case \$REMOTE_ADDR in
    172.1[6-9].* | 172.2[0-9].* | 172.3[01].*) exec tailscale nc $2 $3 ;;
    *) echo "refused \$REMOTE_ADDR" >&2; exit 1 ;;
esac
END
}
link_text() { link_socket "$@"; link_service "$@"; link_program "$@"; }
link_is_right() {
    [ "$(inside cat "/etc/systemd/system/$1.socket" "/etc/systemd/system/$1@.service" "/usr/local/sbin/$1" 2>/dev/null)" = "$(link_text "$@")" ] &&
        inside systemctl is-active "$1.socket"
}
# shellcheck disable=SC2086 # Each link is three words.
links_are_right() { local link; for link in "${links[@]}"; do link_is_right $link || return 1; done; }
reaches_vault() { [ "$(compose exec -T n8n wget -q -T 10 -O- http://vault:7300/health)" = ok ]; }
reaches_ollama() { compose exec -T n8n wget -q -T 10 -O- http://ollama.internal:11434/api/version | grep version; }
knows_name() { inside grep -qxF "N8N_NAME=$1" /opt/n8n/.env; }

works() {
    result "$(yes_if has 'unprivileged: 1')" "it has no rights on the node"
    result "$(yes_if has 'onboot: 1')" "it starts with the node"
    result "$(yes_if has 'protection: 1')" "Proxmox refuses to delete it by accident"
    result "$(yes_if running)" "it is running"
    running || return 0
    result "$(yes_if installed)" "Docker and Tailscale are installed"
    installed >/dev/null 2>&1 || return 0
    result "$(yes_if own_dns)" "its own lookups go to Quad9"
    result "$(yes_if updates_itself)" "Debian, Docker and Tailscale are updated by themselves"
    result "$(yes_if same_compose)" "its compose.yaml is the one here"
    result "$(yes_if right_versions)" "n8n and its runner have the versions in it"
    result "$(yes_if both_run)" "both run"
    result "$(yes_if answers)" "n8n answers inside the container"
    result "$(yes_if closed_at_home)" "nothing answers at its home address"
    result "$(yes_if only_inbound)" "Tailscale itself only lets connections in"
    local dns; dns=$(tail_name) || dns=
    if [ -z "$dns" ]; then
        echo "to do:   k connects it to Tailscale, then runs this again with --apply: pct exec $id -- tailscale up --hostname $name --accept-dns=false"
        todo=1
        return 0
    fi
    result "$(yes_if knows_name "$dns")" "n8n knows its own address"
    result "$(yes_if links_are_right)" "the links to the vault and the main PC are the ones here"
    result "$(yes_if reaches_vault)" "n8n reaches the vault through it"
    # Not a fault, because the main PC sleeps when it isn't needed.
    if reaches_ollama >/dev/null 2>&1; then echo "ok:      n8n reaches Ollama on the main PC"; else echo "note:    Ollama on the main PC doesn't answer now"; fi
    result "$(yes_if served)" "Tailscale passes https://$name on to it"
}

command -v pct >/dev/null || fail "this runs on a Proxmox node"
[ "$(id -u)" -eq 0 ] || fail "this needs root"
[ -r "$here/compose.yaml" ] || fail "compose.yaml must be beside this script"
elsewhere=$(find /etc/pve/nodes -name "$id.conf" ! -path "/etc/pve/nodes/$(hostname)/*" | cut -d/ -f5)
[ -z "$elsewhere" ] || fail "number $id is on $elsewhere. Run this there"
if exists; then has "hostname: $name" || fail "number $id is something else"; fi

if [ "$apply" = no ]; then
    if exists; then works; else result no "container $id, $name"; fi
    echo "Nothing was changed."
    [ "$((problems + todo))" -eq 0 ] || exit 3
    exit 0
fi

if ! exists; then
    [ "$(hostname)" = "$node" ] || fail "a new one is made on $node. Run this there"
    if [ ! -e "/var/lib/vz/template/cache/$template" ]; then
        pveam update >/dev/null
        pveam download local "$template"
    fi
    # Docker needs both features. The container still has no rights on the node.
    pct create "$id" "local:vztmpl/$template" --hostname "$name" --unprivileged 1 --features nesting=1,keyctl=1 \
        --cores 4 --memory 4096 --swap 512 --rootfs local-lvm:32 --timezone Australia/Sydney \
        --net0 "name=eth0,bridge=vmbr0,hwaddr=$card,ip=dhcp,ip6=manual" \
        --nameserver "9.9.9.9 149.112.112.112" --searchdomain home.arpa \
        --description "n8n: automation. Made by Automation/create.sh"
fi
running || pct start "$id"
has 'onboot: 1' || pct set "$id" --onboot 1
has 'protection: 1' || pct set "$id" --protection 1
for _ in $(seq 60); do if inside getent ahostsv4 deb.debian.org >/dev/null 2>&1; then break; fi; sleep 1; done
inside getent ahostsv4 deb.debian.org >/dev/null || fail "the container can't look up names"

if ! installed >/dev/null 2>&1; then
    echo "Updating Debian in the container and installing Docker and Tailscale. This takes a few minutes."
    # shellcheck disable=SC2016 # The variables are for the shell inside.
    inside env DEBIAN_FRONTEND=noninteractive sh -ec '
        # Nothing logs in to it and it sends no mail: "pct enter 113" on the node is the way in.
        systemctl disable -q --now ssh.service ssh.socket postfix.service 2>/dev/null || true
        dpkg --configure -a # Finishes an installation that was cut off.
        apt-get -qq update
        apt-get -qq -y full-upgrade >/dev/null
        apt-get -qq -y install curl ca-certificates jq openssl procps unattended-upgrades >/dev/null
        printf "%s\n" "APT::Periodic::Update-Package-Lists \"1\";" "APT::Periodic::Unattended-Upgrade \"1\";" >/etc/apt/apt.conf.d/20auto-upgrades
        install -d -m 755 /etc/apt/keyrings
        curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
        curl -fsSL https://pkgs.tailscale.com/stable/debian/trixie.noarmor.gpg -o /etc/apt/keyrings/tailscale.gpg
        chmod 644 /etc/apt/keyrings/*
        echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian trixie stable" >/etc/apt/sources.list.d/docker.list
        echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/tailscale.gpg] https://pkgs.tailscale.com/stable/debian trixie main" >/etc/apt/sources.list.d/tailscale.list
        # Written before the installation, so that Tailscale never runs without it.
        printf "%s\n" "PORT=\"41641\"" "FLAGS=\"--tun=userspace-networking\"" >/etc/default/tailscaled
        apt-get -qq update
        apt-get -qq -y -o Dpkg::Options::=--force-confold install docker-ce docker-ce-cli containerd.io docker-compose-plugin tailscale >/dev/null
        systemctl enable -q --now docker tailscaled'
fi

# Quad9 instead of Pi-hole, which the modem hands out: n8n should work without pve2, and without block lists.
if ! own_dns || ! updates_itself; then
    # shellcheck disable=SC2016
    inside sh -ec '
        line="supersede domain-name-servers 9.9.9.9, 149.112.112.112;"
        grep -qxF "$line" /etc/dhcp/dhclient.conf || printf "\n%s\n" "$line" >>/etc/dhcp/dhclient.conf
        printf "%s\n" "Unattended-Upgrade::Origins-Pattern { \"origin=Docker\"; \"origin=Tailscale\"; };" >/etc/apt/apt.conf.d/52automation'
    echo "Restarting the container, so that it uses Quad9."
    pct reboot "$id"
    for _ in $(seq 60); do if own_dns 2>/dev/null && inside docker info >/dev/null 2>&1; then break; fi; sleep 1; done
fi

for link in "${links[@]}"; do
    # shellcheck disable=SC2086
    set -- $link
    if link_is_right "$@" >/dev/null 2>&1; then continue; fi
    link_socket "$@" | inside sh -c "cat >/etc/systemd/system/$1.socket"
    link_service "$@" | inside sh -c "cat >/etc/systemd/system/$1@.service"
    link_program "$@" | inside sh -c "cat >/usr/local/sbin/$1 && chmod 755 /usr/local/sbin/$1"
    inside systemctl daemon-reload
    inside systemctl enable -q "$1.socket"
    inside systemctl restart "$1.socket"
done

# Number 1000 is the user "node" in n8n's image. .env has the runner's password, which nothing outside the container needs.
dns=$(tail_name) || dns=
# shellcheck disable=SC2016
inside sh -ec '
    umask 077
    [ -d /srv/n8n ] || install -d -o 1000 -g 1000 -m 700 /srv/n8n
    [ -d /opt/n8n ] || install -d -m 700 /opt/n8n
    cd /opt/n8n
    if ! grep -qE "^N8N_RUNNERS_AUTH_TOKEN=[0-9a-f]{64}$" .env 2>/dev/null; then
        token=$(openssl rand -hex 32)
        printf "N8N_NAME=localhost\nN8N_RUNNERS_AUTH_TOKEN=%s\n" "$token" >.env.new
        mv .env.new .env
    fi
    [ -z "$1" ] || sed -i "s/^N8N_NAME=.*/N8N_NAME=$1/" .env' sh "$dns"
pct push "$id" "$here/compose.yaml" /opt/n8n/compose.yaml --perms 0600
compose pull -q
compose up -d --quiet-pull --remove-orphans

if [ -n "$dns" ] && ! served >/dev/null 2>&1; then
    # It waits for ever if certificates are off for the whole Tailscale network, and says where to turn them on.
    inside timeout 20 tailscale serve --bg 5678 || echo "Tailscale refused. Turn on HTTPS certificates at https://login.tailscale.com/admin/dns, then run this again."
fi

for _ in $(seq 90); do if answers 2>/dev/null && both_run; then break; fi; sleep 1; done
works
[ "$problems" -eq 0 ] || fail "not everything is as it should be. Look with: pct exec $id -- docker compose --project-directory /opt/n8n logs --tail 30"
[ "$todo" -eq 0 ] || { echo "Done, apart from what is left to do above."; exit 3; }
echo "Done."
