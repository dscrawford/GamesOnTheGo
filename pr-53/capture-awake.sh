#!/usr/bin/env bash
# usage: capture-awake.sh <install.sh> ; holds whatever the installer holds, lists logind's inhibitors
inst=$1
bash -c "GOTG_INSTALL_LIB=1 . '$inst'; type stay_awake >/dev/null 2>&1 && stay_awake; sleep 1; echo '\$ systemd-inhibit --list'; systemd-inhibit --list --no-pager | cut -c1-110" 2>&1
