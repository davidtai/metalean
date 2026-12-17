#!/usr/bin/env bash
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd -P)
usage() {
    echo 'usage: dump.sh [--std 3.2] [--prefix SYMBOL] [-I DIR] [--include-prefix DIR] [--prelude FILE] [--instantiate CODE] [--select FILE_OR_JSON] [--templates-only] [--filter FILE | --inventory | --kernels] [--file LABEL] [--base BYTES] SOURCE' >&2
    exit 2
}
standard=3.2 prefix= filter= select_arg= templates_only=false label= base=0 inventory=0 kernels=0
includes=()
include_prefixes=()
preludes=()
instantiations=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --inventory) inventory=1; shift; continue ;;
        --kernels) kernels=1; shift; continue ;;
        --templates-only) templates_only=true; shift; continue ;;
        --) shift; break ;;
        -I|--*) [[ $# -ge 2 ]] || usage ;;
        *) break ;;
    esac
    case $1 in
        --std) standard=${2#metal} ;;
        --prefix|--tag) prefix=$2 ;;
        -I|--include-dir) includes+=(-I "$2") ;;
        --include-prefix) include_prefixes+=("$2") ;;
        --prelude) preludes+=("$2") ;;
        --instantiate) instantiations+=("$2") ;;
        --select) select_arg=$2 ;;
        --filter) filter=$2 ;;
        --file) label=$2 ;;
        --base) base=$2 ;;
        *) usage ;;
    esac
    shift 2
done
[[ $# == 1 && $1 != -* && $standard =~ ^[0-9]+\.[0-9]+$ ]] || usage
[[ $base =~ ^[[:space:]]*(0|[1-9][0-9]*)[[:space:]]*$ ]] || usage
src_file=$1
target_file=$src_file
tmp_dir=
cleanup() {
    if [[ -n $tmp_dir ]]; then rm -rf "$tmp_dir"; fi
}
trap cleanup EXIT
extra_compiler=()
if [[ ${#preludes[@]} -gt 0 || ${#instantiations[@]} -gt 0 ]]; then
    tmp_dir=$(mktemp -d)
    target_file="$tmp_dir/unit.metal"
    : > "$target_file"
    if [[ ${#preludes[@]} -gt 0 ]]; then
        for p in "${preludes[@]}"; do
            [[ -f $p ]] || { echo "Missing prelude file: $p" >&2; exit 2; }
            cat "$p" >> "$target_file"
            printf '\n' >> "$target_file"
        done
    fi
    prelude_bytes=$(wc -c < "$target_file" | tr -d '[:space:]')
    base=$(( base + prelude_bytes ))
    cat "$src_file" >> "$target_file"
    if [[ ${#instantiations[@]} -gt 0 ]]; then
        printf '\n' >> "$target_file"
        for inst in "${instantiations[@]}"; do
            printf '%s\n' "$inst" >> "$target_file"
        done
    fi
    extra_compiler+=(-Wno-pragma-once-outside-header)
fi
compiler=(-sdk macosx metal "-std=metal$standard")
if [[ ${#includes[@]} -gt 0 ]]; then compiler+=("${includes[@]}"); fi
if [[ ${#extra_compiler[@]} -gt 0 ]]; then compiler+=("${extra_compiler[@]}"); fi
compiler+=(-fsyntax-only -Xclang -ast-dump=json)
if [[ -n $prefix ]]; then compiler+=(-Xclang -ast-dump-filter -Xclang "$prefix"); fi
args=(-L "$dir" --arg file "${label:-$src_file}" --argjson base "$base")
if [[ $inventory == 1 ]]; then
    [[ $kernels == 0 && -z $filter && -z $select_arg && -z $prefix && $templates_only == false ]] || usage
    args+=(-r -f "$dir/inventory.jq")
elif [[ $kernels == 1 ]]; then
    [[ -z $filter && -z $select_arg && $templates_only == false ]] || usage
    prefixes_json='[]'
    if [[ ${#include_prefixes[@]} -gt 0 ]]; then
        prefixes_json=$(printf '%s\n' "${include_prefixes[@]}" | jq -R . | jq -s -c .)
    fi
    args+=(--argjson include_prefixes "$prefixes_json" -c -f "$dir/kernels.jq")
elif [[ -n $filter ]]; then
    [[ -z $select_arg && $templates_only == false ]] || usage
    args+=(-c -f "$filter")
elif [[ -n $select_arg ]]; then
    if [[ -f $select_arg ]]; then
        names_json=$(jq -c 'if type == "array" then . elif (type == "object" and (.declarations | type) == "array") then [.declarations[].name] else error("select expects JSON array or manifest with declarations") end' "$select_arg")
    else
        names_json=$(jq -c 'if type == "array" then . else error("select expects JSON array") end' <<<"$select_arg")
    fi
    select_instantiated=false
    if [[ ${#instantiations[@]} -gt 0 ]]; then select_instantiated=true; fi
    args+=(-c --argjson names "$names_json" --argjson templates_only "$templates_only" --argjson select_instantiated "$select_instantiated" -f "$dir/select.jq")
else
    [[ $templates_only == false ]] || usage
    args+=(-c 'include "normalize"; node')
fi
xcrun "${compiler[@]}" "$target_file" | jq "${args[@]}"
