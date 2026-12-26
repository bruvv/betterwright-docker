#!/usr/bin/env bash
set -euo pipefail

image="ghcr.io/bruvv/betterwright-docker"
base_tag="oven/bun:1-debian"
force=${FORCE:-false}
weekly=${WEEKLY:-false}
recipe_key="$(git ls-files -z Dockerfile scripts .github/workflows/build.yml .dockerignore | xargs -0 sha256sum | sha256sum | cut -d' ' -f1)"
upstream_key="$(jq -er .upstream_key .generated/upstream.json)"
old_base=''
old_upstream=''
old_recipe=''
has_previous=false
should_build=false
if docker buildx imagetools inspect "$image:latest" --format '{{json .Image}}' > .generated/old.json 2>.generated/registry-error; then
    has_previous=true
    old_base="$(jq -er '.config.Labels["org.opencontainers.image.base.name"]' .generated/old.json)"
    old_recipe="$(jq -er '.config.Labels["io.betterwright.recipe-key"]' .generated/old.json)"
    old_upstream="$(jq -er '.config.Labels["io.betterwright.upstream-key"]' .generated/old.json)"
elif grep -Eiq 'manifest unknown|name unknown|not found' .generated/registry-error; then
    should_build=true
elif [ "$force" = true ]; then
    # Fresh GHCR packages may return denial before the first publication.
    # An explicit manual rebuild can bootstrap; routine checks fail closed.
    cat .generated/registry-error
    should_build=true
else
    cat .generated/registry-error >&2
    exit 1
fi

if [ "$force" = true ] || [ "$upstream_key" != "$old_upstream" ] || [ "$recipe_key" != "$old_recipe" ]; then
    should_build=true
fi

if [ "$weekly" = true ] || [ "$should_build" = true ]; then
    digest="$(docker buildx imagetools inspect "$base_tag" --format '{{.Manifest.Digest}}')"
    [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]]
    base_image="$base_tag@$digest"
    if [ "$base_image" != "$old_base" ]; then
        should_build=true
    fi
else
    base_image="$old_base"
fi

if [ "$weekly" = true ] && [ "$has_previous" = true ] && [ "$should_build" = false ]; then
    docker pull "$image:latest"
    docker run --rm --user 0:0 --entrypoint /bin/bash "$image:latest" -euc \
      'apt-get update -o APT::Update::Error-Mode=any -qq >&2; apt-get -s dist-upgrade' > .generated/os-upgrades.txt
    if grep -Eq '^(Inst|Remv) ' .generated/os-upgrades.txt; then
        should_build=true
    fi
fi
printf 'build=%s\nbase_image=%s\nrecipe_key=%s\nhas_previous=%s\n' "$should_build" "$base_image" "$recipe_key" "$has_previous" >> "$GITHUB_OUTPUT"
echo "Build required: $should_build; base: $base_image; previous: $has_previous"
