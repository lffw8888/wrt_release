#!/usr/bin/env bash
# Compatibility shim: old workflow calls wrt_core/pre_clone_action.sh,
# upstream moved it to wrt_core/ci/pre_clone_action.sh.
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ci/pre_clone_action.sh" "$@"
