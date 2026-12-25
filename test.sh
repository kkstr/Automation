#!/bin/bash
# Tries n8n for real, without touching k's: it starts a second one with the same compose.yaml and empty data inside the container,
# runs a workflow with code in it, and removes that second one again. Run it as root on pve, after create.sh:
#
#   bash test.sh
set -euo pipefail
export LC_ALL=C
id=113
[ "$(pct config "$id" | grep -x 'hostname: n8n')" ] || { echo "container $id is not n8n" >&2; exit 1; }

pct exec "$id" -- bash -s <<'INSIDE'
set -euo pipefail
T=/run/n8n-test # In memory: faster, and gone after a restart.
exec 9>/run/n8n-test.lock
flock -n 9 || { echo "it is already running" >&2; exit 1; }
url=http://127.0.0.1:5688
c() { docker compose -p n8n-test --project-directory "$T" "$@"; }
clear_up() {
    if [ -e "$T/compose.yaml" ]; then c down -v >/dev/null 2>&1 || return 1; fi
    rm -rf "${T:?}"
}
finish() {
    rc=$?
    [ "$rc" = 0 ] || c logs --tail 25 >&2 || true
    clear_up || { echo "the second n8n could not be removed: docker ps -a" >&2; rc=1; }
    exit "$rc"
}
clear_up # What a run that was cut off left behind.
trap finish EXIT
install -d -o 1000 -g 1000 -m 700 "$T/data"
# Its own folder and port. The rest is what k's runs with.
sed -e "s#/srv/n8n:#$T/data:#" -e 's#127.0.0.1:5678:#127.0.0.1:5688:#' -e 's/^name: n8n$/name: n8n-test/' -e 's/restart: unless-stopped/restart: "no"/' /opt/n8n/compose.yaml >"$T/compose.yaml"
grep -q "$T/data:" "$T/compose.yaml"; grep -q 5688 "$T/compose.yaml"
(umask 077; printf 'N8N_NAME=localhost\nN8N_RUNNERS_AUTH_TOKEN=%s\n' "$(openssl rand -hex 32)" >"$T/.env")
c up -d --quiet-pull 2>/dev/null
for _ in $(seq 60); do if curl -fsS -o /dev/null "$url/healthz/readiness" 2>/dev/null; then break; fi; sleep 1; done
curl -fsS -o /dev/null "$url/healthz/readiness"
echo "ok:      a new n8n starts with empty data"

call() { # METHOD PATH [JSON]. Its cookie is only for encrypted pages, so it is passed on by hand.
    curl -sS --fail-with-body --max-time 30 -X "$1" -H 'Content-Type: application/json' -H 'browser-id: test' \
        -H "Cookie: $(cat "$T/cookie" 2>/dev/null)" -D "$T/head${lang-}" ${3:+--data "$3"} "$url$2"
}
call POST /rest/owner/setup "{\"email\":\"test@example.com\",\"firstName\":\"T\",\"lastName\":\"T\",\"password\":\"Aa1$(openssl rand -hex 12)\"}" >/dev/null
sed -n 's/^[Ss]et-[Cc]ookie: \(n8n-auth=[^;]*\).*/\1/p' "$T/head" | tr -d '\r' >"$T/cookie"
[ -s "$T/cookie" ]
echo "ok:      an owner can be made"

workflow() { # LANGUAGE FIELD CODE: a web address that answers with what the code returns
    jq -n --arg l "$1" --arg f "$2" --arg c "$3" '{name:("t-"+$l),settings:{executionOrder:"v1"},nodes:[
      {id:"1",name:"In",type:"n8n-nodes-base.webhook",typeVersion:2,position:[0,0],webhookId:("t-"+$l),parameters:{path:("t-"+$l),responseMode:"lastNode"}},
      {id:"2",name:"Code",type:"n8n-nodes-base.code",typeVersion:2,position:[200,0],parameters:{language:$l,($f):$c}}],
      connections:{In:{main:[[{node:"Code",type:"main",index:0}]]}}}'
}
try() { # LANGUAGE FIELD CODE
    local made wid version lang=$1
    made=$(call POST /rest/workflows "$(workflow "$@")")
    wid=$(jq -r .data.id <<<"$made"); version=$(jq -r .data.versionId <<<"$made")
    call POST "/rest/workflows/$wid/activate" "{\"versionId\":\"$version\"}" >/dev/null
    # n8n switches it on a moment after it says so.
    for _ in $(seq 30); do if [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 "$url/webhook/t-$1")" != 404 ]; then break; fi; sleep 1; done
    call GET "/webhook/t-$1" | tee "$T/answer$1" | jq -e '(if type == "array" then .[0] else . end) | .answer == 42' >/dev/null ||
        { echo "answer: $(cat "$T/answer$1")" >&2; return 1; }
    echo "ok:      a workflow with $1 code runs"
}
try javaScript jsCode 'return [{json:{answer:6*7}}]' & js=$!
try pythonNative pythonCode 'return [{"json":{"answer":6*7}}]' & py=$!
wait "$js"; wait "$py"

runner=$(c ps -q runners)
if docker exec "$runner" sh -c 'wget -q -T 4 -O /dev/null http://1.1.1.1 || wget -q -T 4 -O /dev/null http://192.168.0.1' 2>/dev/null; then
    echo "the place where code runs can reach the network" >&2; exit 1
fi
[ "$(docker inspect -f '{{range $n, $_ := .NetworkSettings.Networks}}{{$n}} {{end}}' "$runner")" = "n8n-test_code " ]
[ "$(docker network inspect -f '{{.Internal}}' n8n-test_code)" = true ]
for there in 7300/health 11434/api/version; do
    if docker exec "$runner" wget -q -T 4 -O /dev/null "http://172.17.0.1:$there" 2>/dev/null; then echo "code can reach $there" >&2; exit 1; fi
done
echo "ok:      code can't reach the internet or the home network"

main=$(c ps -q n8n)
[ "$(docker exec "$main" wget -q -T 10 -O- http://vault:7300/health)" = ok ]
answer=$(docker exec "$main" wget -T 10 -O /dev/null http://vault:7300/api/v1/files 2>&1) || true
grep -q ' 401 ' <<<"$answer"
if docker exec "$main" wget -q -T 4 -O /dev/null http://100.109.203.88:7300/health 2>/dev/null; then echo "n8n has another way onto Tailscale" >&2; exit 1; fi
echo "ok:      n8n reaches the vault only through the link, and gets nothing there without a key"

c restart n8n 2>/dev/null
for _ in $(seq 60); do if curl -fsS -o /dev/null "$url/webhook/t-javaScript" 2>/dev/null; then break; fi; sleep 1; done
curl -fsS "$url/webhook/t-javaScript" | grep -q 42
echo "ok:      it still works after a restart"
INSIDE
echo "all passed"
