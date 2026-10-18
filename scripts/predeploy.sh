#!/usr/bin/env sh
set -eu
pwsh -NoLogo -NoProfile -File "$(dirname "$0")/predeploy.ps1"
