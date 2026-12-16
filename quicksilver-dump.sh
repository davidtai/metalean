#!/usr/bin/env bash
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
case "$1" in
    stock) CPATH="$MLX_SRC" bash "$dir/dump.sh" --prefix rms_ --filter "$dir/stock-rms.jq" "$2" ;;
    native) bash "$dir/dump.sh" --std 3.2 --prefix qs_ --filter "$dir/metal.jq" "$2" ;;
    *) exit 2 ;;
esac
