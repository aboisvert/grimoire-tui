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

# macOS Apple Silicon release binary into dist/
build-darwin version:
    mkdir -p dist
    nim c {{nim_flags}} -o:"dist/grim-ui-{{version}}-darwin-arm64" src/grim_ui.nim

# Native Linux amd64 release binary into dist/ (run on Linux)
build-linux-native version:
    mkdir -p dist
    nim c {{nim_flags}} -o:"dist/grim-ui-{{version}}-linux-amd64" src/grim_ui.nim

# Build a release binary for the current host into dist/
build:
    #!/usr/bin/env bash
    set -euo pipefail
    v="$(just version)"
    case "$(uname -s)" in
      Darwin) just build-darwin "$v" ;;
      Linux) just build-linux-native "$v" ;;
      *)
        echo "unsupported platform for just build: $(uname -s)" >&2
        exit 1
        ;;
    esac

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
    mkdir -p "$tmp/dist"
    docker_user=()
    if docker version 2>/dev/null | grep -q 'Podman Engine'; then
        # Rootless Podman: explicit -u breaks bind-mount writes (Permission denied at link).
        docker_user=(--userns=keep-id)
    else
        docker_user=(-u "$(id -u):$(id -g)")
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

# Print the version embedded in each source file (one per line, with a label)
version-sources:
    #!/usr/bin/env bash
    set -euo pipefail
    nimble_v="$(grep -E '^version' grimoire_tui.nimble | head -1 | sed -E 's/.*= *"([^"]+)".*/\1/')"
    cli_v="$(grep -E 'Version\* = ' src/grim_ui/cli.nim | head -1 | sed -E 's/.*Version\* = *"([^"]+)".*/\1/')"
    printf 'grimoire_tui.nimble\t%s\n' "$nimble_v"
    printf 'src/grim_ui/cli.nim\t%s\n' "$cli_v"

# Fail unless every source reports the same version
check-version:
    #!/usr/bin/env bash
    set -euo pipefail
    v="$(just version)"
    echo "checking version strings against grimoire_tui.nimble: ${v}"
    bad=0
    while IFS=$'\t' read -r file got; do
        if [[ "$got" != "$v" ]]; then
            echo "version mismatch in ${file}: expected ${v}, found ${got}" >&2
            bad=1
        fi
    done < <(just version-sources)
    if [[ "$bad" -ne 0 ]]; then
        echo "version strings are out of sync" >&2
        exit 1
    fi
    echo "all version strings agree on ${v}"

# Update version strings for the next development cycle.
bump-version to:
    #!/usr/bin/env bash
    set -euo pipefail
    from="$(just version)"
    to="{{to}}"
    if [[ "$from" == "$to" ]]; then
        exit 0
    fi
    just check-version
    replace_in_file() {
        local file="$1" pattern="$2" replacement="$3"
        local tmp
        tmp="$(mktemp)"
        cp "$file" "$tmp"
        sed "s/${pattern}/${replacement}/g" "$tmp" > "${tmp}.out"
        mv "${tmp}.out" "$file"
        rm -f "$tmp"
    }
    replace_in_file grimoire_tui.nimble "version       = \"${from}\"" "version       = \"${to}\""
    replace_in_file src/grim_ui/cli.nim "Version\\* = \"${from}\"" "Version* = \"${to}\""
    echo "bumped version ${from} -> ${to}"
    just check-version

preflight version:
    #!/usr/bin/env bash
    set -euo pipefail
    v="{{version}}"
    just check-version
    command -v nim >/dev/null || { echo "nim not found"; exit 1; }
    command -v atlas >/dev/null || { echo "atlas not found"; exit 1; }
    command -v docker >/dev/null || { echo "docker not found"; exit 1; }
    command -v gh >/dev/null || { echo "gh not found"; exit 1; }
    if [[ -z "$v" ]]; then
        echo "empty version from grimoire_tui.nimble"
        exit 1
    fi
    nim --version | head -1

# Run tests, build, tag, and publish a GitHub release (macOS only — build-darwin)
release:
    #!/usr/bin/env bash
    set -euo pipefail
    if [[ "$(uname -s)" != Darwin ]]; then
        echo "just release must be run on macOS (build-darwin + docker build-linux)" >&2
        exit 1
    fi
    v="$(just version)"
    just check-version
    just preflight "$v"
    nimble test
    just build-darwin "$v"
    just build-linux "$v"
    (
        cd dist
        shasum -a 256 "grim-ui-${v}-darwin-arm64" "grim-ui-${v}-linux-amd64" > SHA256SUMS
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
