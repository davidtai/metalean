# metalean

A Zig 0.17.1 library for lowering ordinary and overloaded binary arithmetic
from the Apple Metal compiler's Clang JSON AST to Lean 4 terms.
It maps addition, subtraction, multiplication and division to fields
of an abstract Lean operator record named `op`. Operand order is preserved.
This checks expression structure only. Rounding, contraction and memory
semantics require separate contracts.

Call `try metalean.arithmetic(arena, node, lower)` from your expression visitor.
Nodes supply `kind`, `op`, `name` and `children`. The callback lowers each operand
to a Lean term and handles recursion, casts and domain-specific leaves.
Only use validated identifiers. Unsupported binary operators and malformed arity fail.
See [tests.zig](tests.zig) and run `zig test tests.zig`.

Use `jq -L . 'include "normalize"; node'` on a selected compiler declaration
to obtain nested nodes. For a full translation unit, the optional inventory
helper emits tab-separated file, start byte, exclusive end byte, kind and opcode.

```sh
xcrun -sdk macosx metal -std=metal3.2 -fsyntax-only -Xclang -ast-dump=json kernel.metal |
  jq -r --arg file kernel.metal --argjson base 0 -f inventory.jq
```

Use the appropriate Metal standard for your file. Set base to the byte length
of an injected prefix to exclude the prefix and rebase the remaining offsets.
Template instantiations can share source spans.

## Test coverage

Run `zig test tests.zig` and `ruby coverage.rb` with Zig 0.17.1 and Ruby.
The second command fails below 95% for each measured Zig source. It
instruments emitted Debug LLVM instructions using their source locations,
links a temporary line recorder and runs the resulting program. It needs
no debugger permissions. This is a line metric for the instantiated code
in the fixture. It excludes test drivers, non-Zig files and code the compiler
does not emit. It cannot establish branch, input-space or proof coverage.
The instrumenter is specific to the pinned compiler's textual IR.
Run `bash test-filters.sh` for the jq normalization and inventory fixtures.
