#!/bin/sh

set -eu

MISE_VERSION="v2026.12.5"
MISE_SHA256="77e95271456565d59bd4139a1f8a685ff6edce658e65255c96c2c5d17db4ca03"
MISE_BIN="${MISE_INSTALL_PATH:-${HOME}/.local/bin/mise}"
MISE_BIN_DIR="$(dirname "${MISE_BIN}")"
MISE_DOWNLOAD="${RUNNER_TEMP:-/tmp}/mise"

trap 'rm -f "${MISE_DOWNLOAD}"' EXIT

mkdir -p "${MISE_BIN_DIR}"
mkdir -p "$(dirname "${MISE_DOWNLOAD}")"
curl -fsSL \
  "https://github.com/jdx/mise/releases/download/${MISE_VERSION}/mise-${MISE_VERSION}-macos-arm64" \
  -o "${MISE_DOWNLOAD}"
printf '%s  %s\n' "${MISE_SHA256}" "${MISE_DOWNLOAD}" | shasum -a 256 -c -

install -m 0755 "${MISE_DOWNLOAD}" "${MISE_BIN}"

printf '%s\n' "${MISE_BIN_DIR}" >> "${GITHUB_PATH}"
