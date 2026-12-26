#!/usr/bin/env bash
set -euo pipefail
candidate=${1:?candidate image is required}
previous=${2:-}
export DOCKER_DEFAULT_PLATFORM=linux/amd64
# All names are job-specific, the local registry is loopback-only.
prefix="bw-ci-${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-0}"
reg="$prefix-registry"
target="$prefix-target"
offline="$prefix-offline"
volume="$prefix-data"
rollback_volume="$prefix-rollback"
tag="127.0.0.1:5000/$prefix:latest"
registry="registry:2.8.3@sha256:a3d8aaa63ed8681a604f1dea0aa03f100d5895b6a58ace528858a7b332415373"
watchtower="containrrr/watchtower:1.7.1@sha256:6dd50763bbd632a83cb154d5451700530d1e44200b268a4e9488fefdfcf2b038"
profile="$(realpath .generated/seccomp_profile.json)"
opts=(--init --user 10000:10000 --read-only --tmpfs /tmp:rw,mode=1777,size=256m --shm-size 2g --memory 4g --cpus 4 --security-opt "seccomp=$profile" --security-opt no-new-privileges:true --stop-timeout 60)

cleanup() {
  docker rm -f "$target" "$offline" "$reg" >/dev/null 2>&1 || true
  docker volume rm "$volume" "$rollback_volume" >/dev/null 2>&1 || true
}
trap cleanup EXIT
check_result() {
  jq -e --arg expected "$1" '.ok==true and .result==$expected'
}
check_state() {
  jq -e '.ok==true and .result.cookie==true and .result.storage==true and .result.title=="Example Domain"' 
}
browser() {
  docker exec "$target" betterwright run --no-ad-block -c "$1"
}

# Actual offline launch under the same restriction set as Compose.
docker run --name "$offline" --rm "${opts[@]}" --mount type=volume,target=/home/betterwright --network none "$candidate" run --no-daemon --no-ad-block --close -c 'await page.goto("data:text/html,<title>BetterWright offline</title>"); return page.title()' | check_result 'BetterWright offline'
echo "PASS offline data URL"

if [ -z "$previous" ]; then
  # The first publication has no earlier image. Create two distinct image
  # configs from the tested candidate to exercise a real Watchtower replacement.
  printf 'FROM %s\nLABEL io.betterwright.ci.initial="true"\n' "$candidate" | docker build -f - -t "$prefix:old" .
  previous="$prefix:old"
  echo "WATCHTOWER bootstrap: distinct images using same upstream version"
else
  docker pull "$previous"
  docker tag "$previous" "$prefix:old"
  previous="$prefix:old"
  echo "WATCHTOWER version migration: preceding published image"
fi
docker run -d --name "$reg" -p 127.0.0.1:5000:5000 "$registry"
for i in {1..20}; do
  curl -fsS http://127.0.0.1:5000/v2/ >/dev/null && break
  sleep 1
done
curl -fsS http://127.0.0.1:5000/v2/ >/dev/null
docker tag "$previous" "$tag"
docker push "$tag"
docker volume create "$volume"
docker run -d --name "$target" "${opts[@]}" --restart unless-stopped --mount "type=volume,source=$volume,target=/home/betterwright" "$tag"
docker exec "$target" sh -ec 'mkdir -p "$BETTERWRIGHT_HOME"; printf "%s\n" "{\"launch\":{}}" > "$BETTERWRIGHT_HOME/config.json"'
browser 'await page.goto("https://example.com"); return await page.evaluate(()=>{ document.cookie="bw_ci=preserve; Max-Age=86400; Path=/; Secure; SameSite=Lax"; localStorage.setItem("bw_ci","preserve"); return { cookie:document.cookie.includes("bw_ci=preserve"), storage:localStorage.getItem("bw_ci")==="preserve", title:document.title }; })' | tee .generated/initial-state.json | check_state
docker exec -i "$target" sh -s < scripts/sandbox-check.sh
docker stop -t 60 "$target"
docker logs "$target" 2>&1 | grep -F 'BetterWright sessions closed'
# Capture a genuinely cold backup in a CI-owned file, before updating.
umask 077
docker run --rm --network none --read-only --mount "type=volume,source=$volume,target=/home/betterwright,readonly" --entrypoint tar "$previous" -C /home/betterwright -cf - . > .generated/pre-update.tar
test -s .generated/pre-update.tar
docker start "$target"
browser 'await page.goto("https://example.com"); return await page.evaluate(()=>({cookie:document.cookie.includes("bw_ci=preserve"),storage:localStorage.getItem("bw_ci")==="preserve",title:document.title}))' | tee .generated/restart-state.json | check_state || { cat .generated/restart-state.json; exit 1; }
old_id="$(docker inspect -f '{{.Id}}' "$target")"
old_image="$(docker inspect -f '{{.Image}}' "$target")"
docker tag "$candidate" "$tag"
docker push "$tag"

# This Docker socket is the isolated, ephemeral GitHub-hosted CI runner only.
# Watchtower is explicitly limited to the single named disposable test container.
docker run --rm --network host -v /var/run/docker.sock:/var/run/docker.sock \
    -e DOCKER_API_VERSION=1.44 "$watchtower" --run-once --stop-timeout 60s "$target"

new_id="$(docker inspect -f '{{.Id}}' "$target")"
new_image="$(docker inspect -f '{{.Image}}' "$target")"
test "$new_id" != "$old_id"
test "$new_image" != "$old_image"
test "$new_image" = "$(docker image inspect -f '{{.Id}}' "$candidate")"
docker exec "$target" sh -ec 'test "$(cat "$BETTERWRIGHT_HOME/config.json")" = "{\"launch\":{}}"'
browser 'await page.goto("https://example.com"); return await page.evaluate(()=>({cookie:document.cookie.includes("bw_ci=preserve"),storage:localStorage.getItem("bw_ci")==="preserve",title:document.title}))' | tee .generated/after-update.json | check_state
docker exec -i "$target" sh -s < scripts/sandbox-check.sh
echo "PASS Watchtower replaced the container and preserved persistent cookie, localStorage and config; real website and renderer sandbox pass"

# Restore the pre-update cold backup into an independent state volume
# and run the previous image. Do not downgrade an already migrated profile.
docker stop -t 60 "$target"
docker rm "$target"
docker volume create "$rollback_volume"
docker run --rm -i --network none --read-only --mount "type=volume,source=$rollback_volume,target=/home/betterwright" --entrypoint tar "$previous" -C /home/betterwright -xpf - < .generated/pre-update.tar
docker run -d --name "$target" "${opts[@]}" --mount "type=volume,source=$rollback_volume,target=/home/betterwright" "$previous"
docker exec "$target" sh -ec 'test "$(cat "$BETTERWRIGHT_HOME/config.json")" = "{\"launch\":{}}"'
browser 'await page.goto("https://example.com"); return await page.evaluate(()=>({cookie:document.cookie.includes("bw_ci=preserve"),storage:localStorage.getItem("bw_ci")==="preserve",title:document.title}))' | tee .generated/rollback.json | check_state
echo "PASS disposable rollback from pre-update cold backup: config, cookie and localStorage"
