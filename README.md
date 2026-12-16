# MetaLean

MetaLean is a Zig 0.17.1 library and compiler driver for extracting Lean 4
arithmetic terms, Boolean predicates, and rule-selected definitions from Metal.

## Choose a frontend

[ZigLean](https://github.com/davidtai/ziglean) parses Zig source with
`std.zig.Ast`, selects functions and bindings, validates calls and
extracts return expressions and guards. [MetaLean](https://github.com/davidtai/metalean)
runs the Metal compiler, normalizes Clang JSON, and matches declarations,
assignments, casts and reductions. Both lower Boolean composition and
ordered arithmetic. A consumer supplies the leaf and conversion policy.

For example, both frontends lower the grouped source expression

```text
(a + b) * (c - d) / e
```

to the same Lean term when each variable maps to its own name.

```lean
(op.div (op.mul (op.add a b) (op.sub c d)) e)
```

The grouping describes the source tree. Rounding, contraction, side effects
and equivalence to machine code require separate justification.

## From source to definitions

`bash dump.sh --prefix kernel_name --std 3.2 input.metal` prints normalized
JSON lines. Add `--filter select.jq` to process the raw compiler stream
with a project filter. It can use `include "normalize";` and finish with
`node`. The alias `--tag` selects the same compiler filter. With no prefix,
the compiler dumps the translation unit. Use `--inventory --base 0 --file input.metal`
for TSV span inventory instead. The compiler must be available through xcrun.

Use an arena and keep both source and JSON alive. Call `parse(a, row, source)`
on each selected declaration. Configure a `Context` with `allocator` and
`source`. Its `spellings` maps compact member and bitcast spellings to
terms. Its `casts` maps type names to unary operator fields. Its `calls`
maps a callee name and exact arity to a field applied to the first argument.
An empty field means identity. Only authorize projections when discarded
indices, implicit conversions and trailing arguments are separately reviewed.
Treat identifiers and supplied Lean fragments as trusted inputs.

Use `ctx.expr(node)` for recursive arithmetic, or `predicate(a, node, atom)`
for logical AND, OR and negation. For definitions, pass `ctx.terms` a writer,
root and array of rules created with `rule(lhs, op, name, args)`. Set
`requires_ref` or `excludes_ref` to distinguish assignments to the same
destination. Repeated sites must agree and match the specified count.
Use `init` for bindings. Discard the output and recorded sites on error.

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

## Leaf policy and inventory

For reviewed contracts set `Context.leaves` to an explicit table such as
`&.{ .{ "v[i]", "x" }, .{ "scale", "w" } }`. Each reference and subscript
used as a term must match its compact source spelling exactly. A wrong
index, unknown identifier or duplicate match fails. An empty table rejects
all such leaves. The default null table is for trusted input only. It emits
raw reference names and projects subscripts onto their base identifiers,
discarding the index. Review cast, member and call bindings separately.

Require `category.rb` to call `MetaLean.category(kind, op)` on inventory
rows. Calls return `call` for consumer refinement. Ignored nodes return
nil and unfamiliar kinds return `unknown`. Run `ruby test-category.rb`.
