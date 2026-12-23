#!/usr/bin/env bash
# Hides what must not appear in a public workflow log. Source this file, then pipe text through `scrub`.
# Order matters: long random strings go before the number rule so they are never half-eaten.
scrub() {
  sed -E \
    -e 's#/app/download/[A-Za-z0-9_-]+#/app/download/<hidden>#g' \
    -e 's#eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*#<token>#g' \
    -e 's#[A-Za-z0-9_-]{32,}#<hidden>#g' \
    -e 's#(token|key|secret|password|passwd|pass|authorization|bearer)([=:" ]+)[^ ,;"&]+#\1\2<hidden>#Ig' \
    -e 's#[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}#<email>#g' \
    -e 's#\b([0-9]{1,3}\.){3}[0-9]{1,3}\b#<address>#g' \
    -e 's#\b([0-9a-fA-F]{1,4}:){4,7}[0-9a-fA-F]{0,4}#<address>#g' \
    -e 's#\+?[0-9][0-9 -]{8,}[0-9]#<number>#g' | cut -c1-300
}
