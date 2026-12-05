#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later
set -eu
nm=$1
shift
for archive do
    symbols=$("$nm" -g "$archive")
    if ! printf '%s\n' "$symbols" | grep -Eq '[[:space:]]U[[:space:]]+_?esp_thread_once$' ||
       printf '%s\n' "$symbols" | grep -Eq '[[:space:]]U[[:space:]]+_?pthread_once$'; then
        echo "Unexpected once implementation in $archive" >&2
        exit 1
    fi
done
