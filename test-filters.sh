#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
fixture='{"inner":[
  {"kind":"FunctionDecl","loc":{"offset":2,"includedFrom":{"file":"other"}},"range":{"begin":{"offset":2},"end":{"offset":4,"tokLen":1}}},
  {"kind":"FunctionDecl","name":"demo_fn","loc":{"offset":6},"range":{"begin":{"offset":6},"end":{"offset":18,"tokLen":1}},"inner":[
    {"kind":"BinaryOperator","type":{"qualType":"float"},"opcode":"-","range":{"begin":{"offset":10},"end":{"offset":14,"tokLen":1}}},
    {"kind":"ImplicitCastExpr","isImplicit":true,"range":{"begin":{"offset":10},"end":{"offset":10,"tokLen":1}}}
  ]}
]}'
actual=$(jq -r --arg file input.metal --argjson base 6 -f inventory.jq <<<"$fixture")
[[ $actual == $'input.metal\t0\t13\tFunctionDecl\t\ninput.metal\t4\t9\tBinaryOperator\t-' ]]
jq -e -L . 'include "normalize"; .inner[1] | node | .children[0] |
    .start == 10 and .stop == 15 and .op == "-" and .ty == "float" and .children == []' <<<"$fixture"

stream='{"kind":"FunctionDecl","name":"demo_fn","range":{"begin":{"offset":0},"end":{"offset":4,"tokLen":1}}}
{"kind":"FunctionTemplateDecl","name":"demo_tpl","range":{"begin":{"offset":5},"end":{"offset":20,"tokLen":1}},"inner":[
  {"kind":"FunctionDecl","name":"demo_tpl","range":{"begin":{"offset":5},"end":{"offset":12,"tokLen":1}},"inner":[]},
  {"kind":"FunctionDecl","name":"demo_tpl","range":{"begin":{"offset":13},"end":{"offset":20,"tokLen":1}},"inner":[{"kind":"TemplateArgument"}]}
]}
{"kind":"FunctionDecl","name":"ignored_fn","range":{"begin":{"offset":21},"end":{"offset":25,"tokLen":1}}}'
selected=$(jq -c -L . --argjson names '["demo_fn","demo_tpl"]' --argjson templates_only false -f select.jq <<<"$stream")
[[ $(printf '%s\n' "$selected" | jq -s 'map(.name) == ["demo_fn","demo_tpl"] and .[1].stop == 13') == true ]]
tpl_only=$(jq -c -L . --argjson names '["demo_fn","demo_tpl"]' --argjson templates_only true -f select.jq <<<"$stream")
[[ $(printf '%s\n' "$tpl_only" | jq -s 'map(.name) == ["demo_tpl"]') == true ]]

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/xcrun" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$log"
printf '%s\n' "$fixture"
exit "${status_code:-0}"
SH
chmod +x "$tmp/xcrun"
export PATH="$tmp:$PATH" fixture log="$tmp/args"
bash dump.sh "input file.metal" | jq -e '.children[1].children[0].op == "-"'
grep -Fxq -- '-std=metal3.2' "$log"
printf 'include "normalize"; .inner[1] | node\n' > "$tmp/filter.jq"
bash dump.sh --tag example --std 4.0 --filter "$tmp/filter.jq" "input file.metal" | jq -e '.start == 6 and .stop == 19'
grep -Fxq -- '-std=metal4.0' "$log"
grep -Fxq -- '-ast-dump-filter' "$log"
grep -Fxq example "$log"
grep -Fxq 'input file.metal' "$log"
[[ $(bash dump.sh --inventory --file input.metal --base ' 6' joined.metal) == "$actual" ]]

printf '{"declarations":[{"name":"demo_fn"},{"name":"demo_tpl"}]}\n' > "$tmp/manifest.json"
fixture="$stream" bash dump.sh -I "$tmp/inc" --select "$tmp/manifest.json" "input file.metal" | jq -s -e 'map(.name) == ["demo_fn","demo_tpl"]'
grep -Fxq -- '-I' "$log"
grep -Fxq -- "$tmp/inc" "$log"
fixture="$stream" bash dump.sh --select '["demo_fn","demo_tpl"]' --templates-only "input file.metal" | jq -s -e 'map(.name) == ["demo_tpl"]'

if status_code=1 bash dump.sh input.metal >/dev/null; then exit 1; fi
if bash dump.sh --base -1 input.metal 2>/dev/null; then exit 1; fi
if bash dump.sh --templates-only input.metal 2>/dev/null; then exit 1; fi
if bash dump.sh --select '["demo_fn"]' --filter "$tmp/filter.jq" input.metal 2>/dev/null; then exit 1; fi

printf 'float y = a * b;\n' > "$tmp/in.metal"
bash mutate.sh "$tmp/in.metal" 'a * b' 'b * a' "$tmp/out.metal"
[[ $(cat "$tmp/out.metal") == 'float y = b * a;' ]]
if bash mutate.sh "$tmp/in.metal" 'absent' 'other' "$tmp/out.metal" 2>/dev/null; then exit 1; fi
