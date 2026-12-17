#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
real_path=$PATH
fixture='{"inner":[
  {"kind":"FunctionDecl","loc":{"offset":2,"includedFrom":{"file":"other"}},"range":{"begin":{"offset":2},"end":{"offset":4,"tokLen":1}}},
  {"kind":"FunctionDecl","name":"demo_fn","loc":{"offset":6},"range":{"begin":{"offset":6},"end":{"offset":18,"tokLen":1}},"inner":[
    {"kind":"BinaryOperator","type":{"qualType":"float"},"opcode":"-","range":{"begin":{"offset":10},"end":{"offset":14,"tokLen":1}}},
    {"kind":"ImplicitCastExpr","castKind":"FloatingCast","range":{"begin":{"offset":10},"end":{"offset":10,"tokLen":1}}}
  ]}
]}'
actual=$(jq -r --arg file input.metal --argjson base 6 -f inventory.jq <<<"$fixture")
[[ $actual == $'input.metal\t0\t13\tFunctionDecl\t\ninput.metal\t4\t9\tBinaryOperator\t-\ninput.metal\t4\t5\tImplicitCastExpr\t' ]]
jq -e -L . 'include "normalize"; .inner[1] | node | .children[0] |
    .start == 10 and .stop == 15 and .op == "-" and .ty == "float" and .cast == "" and .line == 0 and .is_constexpr == false and .children == []' <<<"$fixture"
jq -e -L . 'include "normalize"; .inner[1] | node | .children[1] | .kind == "ImplicitCastExpr" and .cast == "FloatingCast"' <<<"$fixture"
jq -e -L . 'include "normalize"; node | .is_constexpr == true' <<<'{"kind":"IfStmt","isConstexpr":true,"range":{"begin":{"offset":0},"end":{"offset":2,"tokLen":1}}}' >/dev/null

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
if bash dump.sh --kernels --inventory input.metal 2>/dev/null; then exit 1; fi
if bash dump.sh --kernels --select '["demo_fn"]' input.metal 2>/dev/null; then exit 1; fi
if bash dump.sh --prelude "$tmp/missing.metal" input.metal 2>/dev/null; then exit 1; fi

# Test --kernels discovery across kernels, helpers with switch cases, templates,
# explicit instantiations, namespaces, functor structs, and class templates.
kernel_fixture='{"kind":"TranslationUnitDecl","inner":[
  {"kind":"FunctionDecl","name":"inc_fn","range":{"begin":{"offset":0,"includedFrom":{"file":"hdr.h"}},"end":{"offset":5,"tokLen":1}},"inner":[{"kind":"CompoundStmt"}]},
  {"kind":"FunctionDecl","name":"k_plain","range":{"begin":{"offset":10},"end":{"offset":40,"tokLen":1}},"inner":[
    {"kind":"MetalKernelAttr","range":{"begin":{"offset":10},"end":{"offset":16,"tokLen":1}}},
    {"kind":"CompoundStmt"}
  ]},
  {"kind":"FunctionDecl","name":"helper_switch","range":{"begin":{"offset":42},"end":{"offset":80,"tokLen":1}},"inner":[
    {"kind":"CompoundStmt","inner":[
      {"kind":"SwitchStmt","inner":[
        {"kind":"CaseStmt","inner":[{"kind":"ConstantExpr","value":"0"}]},
        {"kind":"CaseStmt","inner":[{"kind":"IntegerLiteral","value":"7"}]}
      ]}
    ]}
  ]},
  {"kind":"NamespaceDecl","name":"ns","inner":[
    {"kind":"FunctionTemplateDecl","name":"tpl_k","range":{"begin":{"offset":85},"end":{"offset":130,"tokLen":1}},"inner":[
      {"kind":"FunctionDecl","name":"tpl_k","range":{"begin":{"offset":90},"end":{"offset":130,"tokLen":1}},"inner":[
        {"kind":"MetalKernelAttr","range":{"begin":{"offset":90},"end":{"offset":96,"tokLen":1}}},
        {"kind":"CompoundStmt"}
      ]},
      {"kind":"FunctionDecl","name":"tpl_k","range":{"begin":{"expansionLoc":{"offset":135}},"end":{"expansionLoc":{"offset":170,"tokLen":1}}},"inner":[
        {"kind":"TemplateArgument","type":{"qualType":"bfloat"}},
        {"kind":"TemplateArgument","value":"32"},
        {"kind":"MetalHostNameAttr","range":{"begin":{"expansionLoc":{"offset":140}},"end":{"expansionLoc":{"offset":155,"tokLen":1}}},"inner":[
          {"kind":"StringLiteral","value":"\"my_host_k\""}
        ]},
        {"kind":"MetalKernelAttr","range":{"begin":{"expansionLoc":{"offset":156}},"end":{"expansionLoc":{"offset":162,"tokLen":1}}}}
      ]}
    ]}
  ]},
  {"kind":"CXXRecordDecl","name":"LogAddExp","completeDefinition":true,"range":{"begin":{"offset":180},"end":{"offset":220,"tokLen":1}},"inner":[
    {"kind":"FunctionTemplateDecl","name":"operator()"}
  ]},
  {"kind":"ClassTemplateDecl","name":"SumOp","range":{"begin":{"offset":225},"end":{"offset":260,"tokLen":1}},"inner":[
    {"kind":"CXXRecordDecl","name":"SumOp","completeDefinition":true}
  ]}
]}'
krows=$(fixture="$kernel_fixture" bash dump.sh --kernels --file demo.metal --base 10 demo.metal)
printf '%s\n' "$krows" | jq -s -e '
  length == 6
  and (map(.kind) == ["kernel","function","kernel_template","kernel_instantiation","functor_struct","class_template"])
  and (.[0] | .name == "k_plain" and .start == 0 and .stop == 31 and .file == "demo.metal")
  and (.[1] | .name == "helper_switch" and .switch_cases == ["0","7"])
  and (.[2] | .name == "ns::tpl_k" and .short_name == "tpl_k")
  and (.[3] | .name == "ns::tpl_k" and .host_name == "\"my_host_k\"" and .template_args == ["bfloat","32"] and .template_start == 75 and .template_stop == 121)
  and (.[4] | .name == "LogAddExp")
  and (.[5] | .name == "SumOp")
' >/dev/null

# Test --prelude and --instantiate offset adjustment & instantiated template selection.
printf '/*pre*/\n' > "$tmp/pre.metal"
printf 'kernel void body() {}\n' > "$tmp/src.metal"
fixture="$stream" bash dump.sh --prelude "$tmp/pre.metal" --instantiate 'template void demo_tpl<int>();' --select '["demo_tpl"]' "$tmp/src.metal" | jq -s -e '
  length == 1 and .[0].name == "demo_tpl" and .[0].start == 4 and .[0].stop == 12
' >/dev/null
grep -Fxq -- '-Wno-pragma-once-outside-header' "$log"

# Test functor struct selection (primary template and non-template operator()).
functor_fixture='{"kind":"TranslationUnitDecl","inner":[
  {"kind":"CXXRecordDecl","name":"MyExp","completeDefinition":true,"inner":[
    {"kind":"FunctionTemplateDecl","name":"operator()","inner":[
      {"kind":"CXXMethodDecl","name":"operator()","range":{"begin":{"offset":10},"end":{"offset":20,"tokLen":1}},"inner":[{"kind":"CompoundStmt"}]},
      {"kind":"CXXMethodDecl","name":"operator()","range":{"begin":{"offset":21},"end":{"offset":30,"tokLen":1}},"inner":[{"kind":"TemplateArgument"},{"kind":"CompoundStmt"}]}
    ]},
    {"kind":"CXXMethodDecl","name":"operator()","range":{"begin":{"offset":31},"end":{"offset":40,"tokLen":1}},"inner":[{"kind":"CompoundStmt"}]}
  ]},
  {"kind":"CXXRecordDecl","name":"MyNot","completeDefinition":true,"inner":[
    {"kind":"CXXMethodDecl","name":"operator()","range":{"begin":{"offset":45},"end":{"offset":55,"tokLen":1}},"inner":[{"kind":"CompoundStmt"}]}
  ]}
]}'
fixture="$functor_fixture" bash dump.sh --select '["MyExp","MyNot"]' "$tmp/src.metal" | jq -s -e '
  length == 2 and .[0].name == "MyExp" and .[0].start == 10 and .[1].name == "MyNot" and .[1].start == 45
' >/dev/null
fixture="$functor_fixture" bash dump.sh --instantiate '/*inst*/' --select '["MyExp"]' "$tmp/src.metal" | jq -s -e '
  length == 1 and .[0].name == "MyExp" and .[0].start == 21
' >/dev/null

# Test qualified Class::method selection on ClassTemplateDecl (primary & instantiated) and CXXRecordDecl.
cls_fixture='{"kind":"TranslationUnitDecl","inner":[
  {"kind":"ClassTemplateDecl","name":"GemvKernel","inner":[
    {"kind":"CXXRecordDecl","name":"GemvKernel","completeDefinition":true,"inner":[
      {"kind":"CXXMethodDecl","name":"run","range":{"begin":{"offset":60},"end":{"offset":70,"tokLen":1}},"inner":[{"kind":"CompoundStmt"}]}
    ]},
    {"kind":"ClassTemplateSpecializationDecl","name":"GemvKernel","completeDefinition":true,"inner":[
      {"kind":"CXXMethodDecl","name":"run","range":{"begin":{"offset":75},"end":{"offset":85,"tokLen":1}},"inner":[{"kind":"CompoundStmt"}]}
    ]}
  ]},
  {"kind":"CXXRecordDecl","name":"PlainHelper","completeDefinition":true,"inner":[
    {"kind":"CXXMethodDecl","name":"step","range":{"begin":{"offset":90},"end":{"offset":99,"tokLen":1}},"inner":[{"kind":"CompoundStmt"}]}
  ]}
]}'
fixture="$cls_fixture" bash dump.sh --select '["GemvKernel::run","PlainHelper::step"]' "$tmp/src.metal" | jq -s -e '
  length == 2 and .[0].name == "GemvKernel::run" and .[0].start == 60 and .[1].name == "PlainHelper::step" and .[1].start == 90
' >/dev/null
fixture="$cls_fixture" bash dump.sh --instantiate '/*inst*/' --select '["GemvKernel::run"]' "$tmp/src.metal" | jq -s -e '
  length == 1 and .[0].name == "GemvKernel::run" and .[0].start == 75
' >/dev/null
fixture="$cls_fixture" bash dump.sh --templates-only --select '["GemvKernel::run","PlainHelper::step"]' "$tmp/src.metal" | jq -s -e '
  length == 1 and .[0].name == "GemvKernel::run" and .[0].start == 60
' >/dev/null
if fixture="$cls_fixture" bash dump.sh --select '["a::GemvKernel::run"]' "$tmp/src.metal" >/dev/null 2>&1; then exit 1; fi
if fixture="$cls_fixture" bash dump.sh --select '["GemvKernel::"]' "$tmp/src.metal" >/dev/null 2>&1; then exit 1; fi
if fixture="$cls_fixture" bash dump.sh --select '["::run"]' "$tmp/src.metal" >/dev/null 2>&1; then exit 1; fi

# X22: a kernel placed in an included local header is discovered (with or
# without --include-prefix), while system SDK headers are never emitted and an
# included file with no resolvable path is skipped.
hdr_fixture='{"kind":"TranslationUnitDecl","inner":[
  {"kind":"FunctionDecl","name":"hdr_kernel","loc":{"offset":10,"file":"src/metal/qs_common.h","includedFrom":{"file":"demo.metal"}},"range":{"begin":{"offset":0,"includedFrom":{"file":"demo.metal"}},"end":{"offset":40,"tokLen":1,"includedFrom":{"file":"demo.metal"}}},"inner":[
    {"kind":"MetalKernelAttr","range":{"begin":{"offset":0,"includedFrom":{"file":"demo.metal"}},"end":{"offset":6,"tokLen":1,"includedFrom":{"file":"demo.metal"}}}},
    {"kind":"CompoundStmt"}
  ]},
  {"kind":"FunctionDecl","name":"sys_fn","loc":{"offset":10,"file":"/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/usr/include/math.h","includedFrom":{"file":"demo.metal"}},"range":{"begin":{"offset":0,"includedFrom":{"file":"demo.metal"}},"end":{"offset":20,"tokLen":1,"includedFrom":{"file":"demo.metal"}}},"inner":[{"kind":"CompoundStmt"}]},
  {"kind":"FunctionDecl","name":"unknown_hdr_fn","loc":{"includedFrom":{"file":"demo.metal"}},"range":{"begin":{"includedFrom":{"file":"demo.metal"}},"end":{"tokLen":1,"includedFrom":{"file":"demo.metal"}}},"inner":[{"kind":"CompoundStmt"}]},
  {"kind":"FunctionDecl","name":"main_kernel","loc":{"offset":100,"file":"demo.metal","includedFrom":{"file":"other.h"}},"range":{"begin":{"offset":90,"file":"demo.metal","includedFrom":{"file":"other.h"}},"end":{"offset":130,"tokLen":1,"file":"demo.metal","includedFrom":{"file":"other.h"}}},"inner":[
    {"kind":"MetalKernelAttr","range":{"begin":{"offset":90,"file":"demo.metal","includedFrom":{"file":"other.h"}},"end":{"offset":96,"tokLen":1,"file":"demo.metal","includedFrom":{"file":"other.h"}}}},
    {"kind":"CompoundStmt"}
  ]},
  {"kind":"FunctionDecl","name":"plain_main","loc":{"offset":100,"file":"demo.metal"},"range":{"begin":{"offset":90,"file":"demo.metal"},"end":{"offset":130,"tokLen":1,"file":"demo.metal"}},"inner":[{"kind":"CompoundStmt"}]}
]}'
hrow_names=$(fixture="$hdr_fixture" bash dump.sh --kernels --file demo.metal demo.metal | jq -r '.name' | tr '\n' ' ')
[[ $hrow_names == 'hdr_kernel plain_main ' ]]
hrow_prefixed=$(fixture="$hdr_fixture" bash dump.sh --kernels --include-prefix src/metal --file demo.metal demo.metal | jq -r '.name' | tr '\n' ' ')
[[ $hrow_prefixed == 'hdr_kernel main_kernel plain_main ' ]]
hrow_files=$(fixture="$hdr_fixture" bash dump.sh --kernels --include-prefix src/metal --file demo.metal demo.metal | jq -r '"\(.name)=\(.file)=\(.main)"' | tr '\n' ' ')
[[ $hrow_files == 'hdr_kernel=src/metal/qs_common.h=false main_kernel=demo.metal=false plain_main=demo.metal=true ' ]]

# X23: inventory includes implicit casts so a float->half conversion is a site
# and category.rb classifies it as a cast.
inv_cast_fixture='{"loc":{"offset":0,"file":"k.metal"},"kind":"TranslationUnitDecl","inner":[
  {"kind":"FunctionDecl","name":"f","loc":{"offset":0,"file":"k.metal"},"range":{"begin":{"offset":0,"file":"k.metal"},"end":{"offset":12,"tokLen":1,"file":"k.metal"}},"inner":[
    {"kind":"ImplicitCastExpr","castKind":"FloatingCast","range":{"begin":{"offset":4,"file":"k.metal"},"end":{"offset":6,"tokLen":1,"file":"k.metal"}}}
  ]}
]}'
inv_out=$(jq -r --arg file k.metal --argjson base 0 -f inventory.jq <<<"$inv_cast_fixture")
[[ $inv_out == $'k.metal\t0\t12\tFunctionDecl\t\nk.metal\t4\t7\tImplicitCastExpr\t' ]]
[[ $(ruby -I. -rcategory -e 'print MetaLean.category("ImplicitCastExpr", nil)') == cast ]]

printf 'float y = a * b;\n' > "$tmp/in.metal"
bash mutate.sh "$tmp/in.metal" 'a * b' 'b * a' "$tmp/out.metal"
[[ $(cat "$tmp/out.metal") == 'float y = b * a;' ]]
if bash mutate.sh "$tmp/in.metal" 'absent' 'other' "$tmp/out.metal" 2>/dev/null; then exit 1; fi

# Round-trip: dump.sh normalize.jq output (with cast and line fields) parses in extract.zig.
rt_fixture='{"kind":"TranslationUnitDecl","inner":[
  {"kind":"FunctionDecl","name":"f","type":{"qualType":"float (int)"},"loc":{"line":4},"range":{"begin":{"offset":0},"end":{"offset":24,"tokLen":1}},"inner":[
    {"kind":"ParmVarDecl","name":"j","type":{"qualType":"int"}},
    {"kind":"CompoundStmt","inner":[
      {"kind":"ReturnStmt","range":{"begin":{"offset":15},"end":{"offset":22,"tokLen":1}},"inner":[
        {"kind":"ImplicitCastExpr","castKind":"FloatingCast","type":{"qualType":"float"},"range":{"begin":{"offset":22},"end":{"offset":22,"tokLen":1}},"inner":[
          {"kind":"ImplicitCastExpr","castKind":"LValueToRValue","type":{"qualType":"int"},"range":{"begin":{"offset":22},"end":{"offset":22,"tokLen":1}},"inner":[
            {"kind":"DeclRefExpr","name":"j","referencedDecl":{"name":"j"},"type":{"qualType":"int"},"range":{"begin":{"offset":22},"end":{"offset":22,"tokLen":1}}}
          ]}
        ]}
      ]}
    ]}
  ]}
]}'
printf 'float f(int j){return j;}\n' > "$tmp/rt.metal"
fixture="$rt_fixture" bash dump.sh --select '["f"]' "$tmp/rt.metal" > "$tmp/rt.json"
grep -Fq '"cast":"FloatingCast"' "$tmp/rt.json"
cat > "$tmp/rt-spec.json" <<'JSON'
{"lean_output":"Rt.lean","casts":[{"ty":"int","field":"toI32"},{"ty":"float","field":"toF32"}],
 "declarations":[{"name":"f","leaves":[{"from":"j","to":"j"}],
   "rules":[{"op":"return","name":"rtTerm","args":"j"}]}]}
JSON
PATH="$real_path" zig build-exe extract.zig -femit-bin="$tmp/extract"
"$tmp/extract" "$tmp/rt-spec.json" "$tmp" "$tmp/rt.metal" "$tmp/rt.json"
grep -Fq 'def rtTerm (op : Arithmetic α) (j : α) := (op.toF32 (op.toI32 j))' "$tmp/Rt.lean"
# Removing the float cast rule from the same real dump fails closed as unverified.
jq '.casts |= map(select(.ty != "float"))' "$tmp/rt-spec.json" > "$tmp/rt-missing.json"
if "$tmp/extract" "$tmp/rt-missing.json" "$tmp" "$tmp/rt.metal" "$tmp/rt.json" 2> "$tmp/rt-missing.err"; then exit 1; fi
grep -Fq 'unverified(ImplicitCastExpr,' "$tmp/rt-missing.err"
