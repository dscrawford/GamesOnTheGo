#!/usr/bin/env bash
# capture "$ cmd" + output, run in given dir
dir=$1; shift
cd "$dir"
for c in "$@"; do echo "\$ $c"; bash -c "$c" 2>&1; done
