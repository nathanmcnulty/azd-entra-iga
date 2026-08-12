#!/usr/bin/env sh
set -eu
pwsh -NoLogo -NoProfile -File "$(dirname "$0")/postprovision.ps1"
