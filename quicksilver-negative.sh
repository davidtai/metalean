#!/usr/bin/env bash
set -euo pipefail
work=$1
elem=$2
ops=$3
# Unknown indices must be rejected before lowering, even if stripping the
# subscript would leave the same multiplication tree.
sed 's/wv\[i\] \* bfloat16_t(float(cached_x\[i\])/wv[0] * bfloat16_t(float(cached_x[i])/' "$ops" > "$work/lane.metal"
bash "$(dirname "$0")/quicksilver-dump.sh" native "$work/lane.metal" > "$work/lane.json"
if "$work/metal" "$elem" "$work" "$work/elem" "$work/lane.metal" "$work/lane.json" 2>"$work/error"; then
    echo 'Unexpectedly accepted a different RMSNorm weight lane' >&2
    exit 1
fi
grep -q 'qs_rms_norm_mlx_bf16: UnknownLeaf' "$work/error"
echo 'Rejected unmodeled RMSNorm lane'
