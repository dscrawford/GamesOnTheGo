#!/usr/bin/env bash
# Prints the crops qa_overlay_signature grades for a WxH frame, from the real code.
set -u
source "$1"
magick() { echo "$W $H"; }
qa_region_mean() { [[ "$3" == g ]] && echo "$2" >&2; echo 0; }
W=$2 H=$3 qa_overlay_signature x.png >/dev/null
