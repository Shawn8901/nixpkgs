#!/usr/bin/env nix-shell
#!nix-shell -i bash -p curl gitMinimal gnused jq nix-update nix
# shellcheck shell=bash

set -euo pipefail

repo="ggml-org/llama.cpp"
api="https://api.github.com/repos/$repo"
package="pkgs/by-name/ll/llama-cpp/package.nix"

github() {
  # shellcheck disable=SC2086
  curl -sSfL ${GITHUB_TOKEN:+-u ":$GITHUB_TOKEN"} "$@"
}

set_attr() {
  sed -i -E "s|($1 = \")[^\"]*|\1$2|" "$package"
  grep -q "$1 = \"$2\";" "$package" || {
    echo "failed to set $1 in $package" >&2
    exit 1
  }
}

# The bNNNNN nightly releases are pre-releases, so the latest release is the newest semantic version.
# Upstream only started flagging them as such at the v0.2.0 cutover, hence the shape check.
version="$(github "$api/releases/latest" | jq -er '.tag_name | ltrimstr("v") | select(test("^[0-9]+(\\.[0-9]+)+$"))')" || {
  echo "latest release is not a semantic version" >&2
  exit 1
}

# llama.cpp reads the build number and commit from git, which the release tarball does not ship.
# Every release carries the matching nightly tag as an asset.
build_number="$(github "https://github.com/$repo/releases/download/v$version/nightly-tag.txt")"
build_commit="$(github -H "Accept: application/vnd.github.sha" "$api/commits/v$version")"

cd "$(git rev-parse --show-toplevel)"
nix-update "${UPDATE_NIX_ATTR_PATH:-llama-cpp}" --version "$version"
set_attr buildNumber "${build_number#b}"
set_attr buildCommit "${build_commit:0:7}"

# Update shaderc dependency pins from upstream sources.json
sources_json="$(github "https://raw.githubusercontent.com/$repo/v$version/ggml/src/ggml-vulkan/cmake/shaderc/sources.json")"

update_shaderc_dep() {
  local json_name="$1" nix_name="$2"
  local url rev hash
  url=$(jq -r --arg n "$json_name" '.[$n].url' <<<"$sources_json")
  rev=$(sed -E 's|.*/tar\.gz/||' <<<"$url")
  hash=$(nix-prefetch-url --unpack --type sha256 "$url" 2>/dev/null | tail -1)
  hash=$(nix hash convert --hash-algo sha256 --to sri "$hash")
  # Update rev and hash within the fetchFromGitHub block for this variable
  sed -i -E "/^  ${nix_name} = fetchFromGitHub \{/,/^  \};/ {
    s|(rev = \")[^\"]*|\1${rev}|
    s|(hash = \")[^\"]*|\1${hash}|
  }" "$package"
}

update_shaderc_dep shaderc shadercSrc
update_shaderc_dep glslang glslangSrc
update_shaderc_dep spirv-tools spirvToolsSrc
update_shaderc_dep spirv-headers spirvHeadersSrc
