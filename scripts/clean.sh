#!/usr/bin/env bash
# Remove build output.
#   scripts/clean.sh          stages, packages, ISO tree, ISOs, test output
#                             (keeps cache/: downloaded .debs, so rebuilding needs no network)
#   scripts/clean.sh --all    everything below ZACOS_BUILD_DIR, including caches
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
zacos_init "$@"

ALL=0
case "${1:-}" in
    "") ;;
    --all) ALL=1 ;;
    *) die "usage: $0 [--all]" ;;
esac

[[ -d "${ZACOS_BUILD_DIR}" ]] || exit 0
shopt -s nullglob dotglob
for entry in "${ZACOS_BUILD_DIR}"/*; do
    if [[ ${ALL} -eq 0 && "$(basename -- "${entry}")" == cache ]]; then
        continue
    fi
    log "removing ${entry}"
    safe_rm "${entry}"
done
