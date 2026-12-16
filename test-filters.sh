#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
fixture='{"inner":[
  {"kind":"FunctionDecl","loc":{"offset":2,"includedFrom":{"file":"other"}},"range":{"begin":{"offset":2},"end":{"offset":4,"tokLen":1}}},
  {"kind":"FunctionDecl","loc":{"offset":6},"range":{"begin":{"offset":6},"end":{"offset":18,"tokLen":1}},"inner":[
    {"kind":"BinaryOperator","type":{"qualType":"float"},"opcode":"-","range":{"begin":{"offset":10},"end":{"offset":14,"tokLen":1}}},
    {"kind":"ImplicitCastExpr","isImplicit":true,"range":{"begin":{"offset":10},"end":{"offset":10,"tokLen":1}}}
  ]}
]}'
actual=$(jq -r --arg file input.metal --argjson base 6 -f inventory.jq <<<"$fixture")
[[ $actual == $'input.metal\t0\t13\tFunctionDecl\t\ninput.metal\t4\t9\tBinaryOperator\t-' ]]
jq -e -L . 'include "normalize"; .inner[1] | node | .children[0] |
    .start == 10 and .stop == 15 and .op == "-" and .ty == "float" and .children == []' <<<"$fixture"
