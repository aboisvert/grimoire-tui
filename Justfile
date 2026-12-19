set shell := ["bash", "-euo", "pipefail", "-c"]

nim_flags := "-d:release -d:strip --opt:speed --path:src"
nim_image := "nimlang/nim:2.2.12"
# Dependency management is atlas-based; atlas.lock is committed.
deps_cmd := "atlas init && atlas install"

default:
    @just --list

# Version string from grimoire_tui.nimble (e.g. 0.1.0)
version:
    @grep -E '^version' grimoire_tui.nimble | head -1 | sed -E 's/.*= *"([^"]+)".*/\1/'

# Build a release binary for this platform into dist/
build:
    #!/usr/bin/env bash
    set -euo pipefail
    v="$(just version)"
    mkdir -p dist
    nim c {{nim_flags}} -o:"dist/grim-ui-${v}" src/grim_ui.nim
    echo "Built dist/grim-ui-${v}"

# Reproducible Linux amd64 build using grim's Nim toolchain image
build-linux version:
    #!/usr/bin/env bash
    set -euo pipefail
    v="{{version}}"
    out="grim-ui-${v}-linux-amd64"
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    rsync -a \
        --exclude .git \
        --exclude dist \
        --exclude deps \
        --exclude nimcache \
        --exclude nimble.paths \
        ./ "$tmp/"
    docker_user=()
    if docker version 2>/dev/null | grep -q 'Podman Engine'; then
        docker_user=(--userns=keep-id)
    else
        docker_user=(--userns=keep-id)
    fi
    docker run --rm --platform linux/amd64 \
        -v "$tmp:/work" -w /work "${docker_user[@]}" \
        -e HOME=/tmp/nimhome -e NIMBLE_DIR=/tmp/nimhome/.nimble \
        {{nim_image}} \
        bash -c 'mkdir -p /tmp/nimhome/.nimble && nimble install -y atlas && atlas init && atlas install && nim c {{nim_flags}} -o:"dist/'"$out"'" src/grim_ui.nim'
    mkdir -p dist
    cp "$tmp/dist/$out" "dist/$out"

# Run the full test suite (mirrors grim's nimble test)
test:
    nimble test

# Version checks (single source: the nimble file)
version-sources:
    @just version

check-version:
    @echo "version: $(just version)"

# Bump the patch version in the nimble file
bump-version to:
    #!/usr/bin/env bash
    set -euo pipefail
    from="$(just version)"
    to="{{to}}"
    if [[ "$from" == "$to" ]]; then exit 0; fi
    tmp="$(mktemp)"
    sed "s/version       = \"${from}\"/version       = \"${to}\"/" grimoire_tui.nimble > "$tmp"
    mv "$tmp" grimoire_tui.nimble
    echo "bumped version to ${to}"

preflight version:
    #!/usr/bin/env bash
    set -euo pipefail
    command -v nim >/dev/null || { echo "nim not found"; exit 1; }
    command -v atlas >/dev/null || { echo "atlas not found"; exit 1; }
    command -v docker >/dev/null || { echo "docker not found"; exit 1; }
    command -v gh >/dev/null || { echo "gh not found"; exit 1; }
    nim --version | head -1

# Run tests, build, tag, and publish a GitHub release
release:
    #!/usr/bin/env bash
    set -euo pipefail
    v="$(just version)"
    just preflight "$v"
    nimble test
    just build "$v"
    just build-linux "$v"
    (
        cd dist
        shasum -a 256 "grim-ui-${v}" "grim-ui-${v}-linux-amd64" > SHA256SUMS
    )
    prev="$(git describe --tags --abbrev=0 || true)"
    notes="$(mktemp)"
    {
        echo "## Changes"
        if [[ -n "$prev" ]]; then
            git log --format='%s' "${prev}..HEAD"
        else
            git log --format='%s'
        fi
    } > "$notes"
    gh release create "v${v}" --title "grim-ui ${v}" --notes-file "$notes" \
        dist/grim-ui-* dist/SHA256SUMS
    echo "Published v${v}"
    next="$(echo "$v" | awk -F. '{print $1"."$2"."$3+1}')"
    just bump-version "$next"
    git add grimoire_tui.nimble
    git commit -m "Bump version to ${next}"
