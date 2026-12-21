#!/usr/bin/env sh
set -eu

# AZD preserves the Unix mode of source files in the deployment ZIP.
restricted_files=$(find . \( -type d \( -name .git -o -name .azure -o -name node_modules \) \) -prune -o \
    \( -type f ! -name local.settings.json ! -name '.git*' ! -perm -004 -print \))

if [ -n "$restricted_files" ]; then
    restricted_file=$(printf '%s\n' "$restricted_files" | sed -n '1p')
    printf 'Flex package input is not readable by the worker: %s\n' "$restricted_file" >&2
    printf 'Prepare a fresh source copy under umask 022 inside a private staging directory, then retry packaging.\n' >&2
    exit 1
fi
