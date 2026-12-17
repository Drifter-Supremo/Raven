#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$PROJECT_ROOT/scripts/build.sh" "${1:-debug}"
"$PROJECT_ROOT/scripts/install.sh"
open /Applications/Raven.app
