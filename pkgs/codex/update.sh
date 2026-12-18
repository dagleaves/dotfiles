#!/usr/bin/env bash
# Bump pkgs/codex/version.json to the latest stable Codex release.
#
# A new version and hash are recorded only after the release tarball's
# sigstore signature verifies against openai/codex's rust-release workflow
# for that exact tag, so a hash can never be pinned for bytes that OpenAI's
# release pipeline did not sign. Run locally or from CI; tools come from the
# flake's own locked nixpkgs.
#
# Usage: pkgs/codex/update.sh [VERSION]   (default: latest stable release)
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "$DIR/../.." && pwd -P)"

if [ -z "${CODEX_UPDATE_IN_SHELL:-}" ]; then
  export CODEX_UPDATE_IN_SHELL=1
  exec nix shell --inputs-from "$REPO_ROOT" \
    nixpkgs#cosign nixpkgs#curl nixpkgs#jq nixpkgs#coreutils \
    --command bash "$DIR/update.sh" "$@"
fi

PIN="$DIR/version.json"
REPO="openai/codex"
IDENTITY_PREFIX="https://github.com/$REPO/.github/workflows/rust-release.yml@refs/tags/"
OIDC_ISSUER="https://token.actions.githubusercontent.com"
declare -A TARGETS=(
  [x86_64-linux]=x86_64-unknown-linux-musl
)

curl_gh() {
  local auth=()
  if [ -n "${GITHUB_TOKEN:-}" ]; then auth=(-H "Authorization: Bearer $GITHUB_TOKEN"); fi
  curl -fsSL --proto '=https' --tlsv1.2 "${auth[@]}" "$@"
}

if [ $# -gt 0 ]; then
  version="$1"
else
  # /releases/latest never returns prereleases or drafts.
  tag="$(curl_gh "https://api.github.com/repos/$REPO/releases/latest" | jq -r .tag_name)"
  version="${tag#rust-v}"
fi

if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: '$version' is not a stable release version" >&2
  exit 1
fi

current="$(jq -r .version "$PIN")"
if [ "$version" = "$current" ]; then
  echo "codex is already at $current"
  exit 0
fi
# Refuse to move backwards, so a stale or tampered "latest" cannot roll the
# pin back to an older release.
if [ "$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -n1)" != "$version" ]; then
  echo "error: $version is older than the pinned $current" >&2
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

hashes='{}'
for system in "${!TARGETS[@]}"; do
  asset="codex-package-${TARGETS[$system]}.tar.gz"
  base="https://github.com/$REPO/releases/download/rust-v$version"
  echo "fetching $asset ($version)"
  curl_gh -o "$tmp/$asset" "$base/$asset"
  curl_gh -o "$tmp/$asset.sigstore" "$base/$asset.sigstore"

  cosign verify-blob \
    --bundle "$tmp/$asset.sigstore" \
    --certificate-identity "${IDENTITY_PREFIX}rust-v$version" \
    --certificate-oidc-issuer "$OIDC_ISSUER" \
    "$tmp/$asset"

  hash="$(nix hash file --type sha256 --sri "$tmp/$asset")"
  hashes="$(jq --arg s "$system" --arg h "$hash" '.[$s] = $h' <<<"$hashes")"
done

jq -n --arg v "$version" --argjson h "$hashes" '{version: $v, hashes: $h}' >"$PIN.tmp"
mv "$PIN.tmp" "$PIN"
echo "codex: $current -> $version"
