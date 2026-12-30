#!/bin/bash
# Prints what CHANGELOG.md says about a version; fails when it says nothing.
# Usage: bash notes.sh 0.50
set -euo pipefail
cd "$(dirname "$0")"
# Compared as text: as numbers, 0.5 and 0.50 are the same.
awk -v version="$1" '/^## /{ on = ($2 "") == (version ""); next } on { print; if (NF) found = 1 } END { exit !found }' CHANGELOG.md
