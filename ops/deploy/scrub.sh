#!/usr/bin/env bash
# Hides what must not appear in a public workflow log. Source this file, then pipe text through `scrub`.
# Order matters: long random strings go before the number rule so they are never half-eaten.
# Where somebody is shows in many ways: in the address of a request, by name, as a pair of numbers, or as one number that is
# too exact to be anything else in India.
scrub() {
  sed -E \
    -e 's#/app/download/[A-Za-z0-9_-]+#/app/download/<hidden>#g' \
    -e 's#([?&][A-Za-z0-9_.-]+)=[^ &"]*#\1=<hidden>#g' \
    -e 's#DTID-[A-Za-z0-9]+#DTID-<hidden>#Ig' \
    -e 's#eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*#<token>#g' \
    -e 's#[A-Za-z0-9_-]{32,}#<hidden>#g' \
    -e 's#(token|key|secret|password|passwd|pass|authorization|bearer)([=:" ]+)[^ ,;"&]+#\1\2<hidden>#Ig' \
    -e 's#[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}#<email>#g' \
    -e 's#\b([0-9]{1,3}\.){3}[0-9]{1,3}\b#<address>#g' \
    -e 's#\b([0-9a-fA-F]{1,4}:){4,7}[0-9a-fA-F]{0,4}#<address>#g' \
    -e 's#(^|[^A-Za-z])(lat|lng|lon|long|latitude|longitude)([^0-9A-Za-z.-]{1,4})-?[0-9]+(\.[0-9]+)?#\1\2\3<place>#Ig' \
    -e 's#-?[0-9]{1,3}\.[0-9]{2,}[, ;]+-?[0-9]{1,3}\.[0-9]{2,}#<place>#g' \
    -e 's#(^|[^0-9:.])([6-9]|[12][0-9]|3[0-8]|6[89]|[78][0-9]|9[0-8])\.[0-9]{4,}#\1<place>#g' \
    -e 's#\+?[0-9][0-9 -]{8,}[0-9]#<number>#g' | cut -c1-300
}
