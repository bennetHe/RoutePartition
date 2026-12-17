#!/bin/zsh
set -euo pipefail
exec /usr/bin/log stream --predicate 'subsystem == "com.routebarpro.mac"' --level debug
