#!/usr/bin/env bash
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd -P)
usage() {
    echo 'usage: dump.sh [--std 3.2] [--prefix SYMBOL] [-I DIR] [--select FILE_OR_JSON] [--templates-only] [--filter FILE | --inventory] [--file LABEL] [--base BYTES] SOURCE' >&2
    exit 2
}
standard=3.2 prefix= filter= select_arg= templates_only=false label= base=0 inventory=0
includes=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --inventory) inventory=1; shift; continue ;;
        --templates-only) templates_only=true; shift; continue ;;
        --) shift; break ;;
        -I|--*) [[ $# -ge 2 ]] || usage ;;
        *) break ;;
    esac
    case $1 in
        --std) standard=${2#metal} ;;
        --prefix|--tag) prefix=$2 ;;
        -I|--include-dir) includes+=(-I "$2") ;;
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
compiler=(-sdk macosx metal "-std=metal$standard")
if [[ ${#includes[@]} -gt 0 ]]; then compiler+=("${includes[@]}"); fi
compiler+=(-fsyntax-only -Xclang -ast-dump=json)
if [[ -n $prefix ]]; then compiler+=(-Xclang -ast-dump-filter -Xclang "$prefix"); fi
args=(-L "$dir" --arg file "${label:-$1}" --argjson base "$base")
if [[ $inventory == 1 ]]; then
    [[ -z $filter && -z $select_arg && -z $prefix && $templates_only == false ]] || usage
    args+=(-r -f "$dir/inventory.jq")
elif [[ -n $filter ]]; then
    [[ -z $select_arg && $templates_only == false ]] || usage
    args+=(-c -f "$filter")
elif [[ -n $select_arg ]]; then
    if [[ -f $select_arg ]]; then
        names_json=$(jq -c 'if type == "array" then . elif (type == "object" and (.declarations | type) == "array") then [.declarations[].name] else error("select expects JSON array or manifest with declarations") end' "$select_arg")
    else
        names_json=$(jq -c 'if type == "array" then . else error("select expects JSON array") end' <<<"$select_arg")
    fi
    args+=(-c --argjson names "$names_json" --argjson templates_only "$templates_only" -f "$dir/select.jq")
else
    [[ $templates_only == false ]] || usage
    args+=(-c 'include "normalize"; node')
fi
xcrun "${compiler[@]}" "$1" | jq "${args[@]}"
