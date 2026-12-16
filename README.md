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

## Lower a normalized expression

Save this as `example.zig` beside [root.zig](root.zig) and run
`zig test example.zig` with Zig 0.17.1. The fixture represents the
expression `x - y`. This path needs neither Xcode nor Lean.

```zig
const std = @import("std");
const m = @import("root.zig");

test "preserve operand order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const ctx: m.Context = .{
        .allocator = arena.allocator(),
        .source = "x - y",
        .leaves = &.{ .{ "x", "x" }, .{ "y", "y" } },
    };
    const expr: m.Node = .{
        .kind = "BinaryOperator", .op = "-", .start = 0, .stop = 5,
        .children = &.{
            .{ .kind = "DeclRefExpr", .name = "x", .start = 0, .stop = 1 },
            .{ .kind = "DeclRefExpr", .name = "y", .start = 4, .stop = 5 },
        },
    };
    try std.testing.expectEqualStrings("(op.sub x y)", try ctx.expr(expr));
}
```

Spans are byte offsets into the exact source, with an exclusive end.
For real declarations, keep the compiler input unchanged when reading
those spans. See [tests.zig](tests.zig) for rule emission and invalid indices.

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

The lower-level `arithmetic(a, node, lower)` handles one binary node.
Its callback supplies the two operand terms. `Context.expr` handles recursion
and strips parentheses and implicit casts. Its arithmetic subset accepts
ordinary and overloaded addition, subtraction, multiplication and division.
Unsupported operators, unlisted explicit casts and unmatched calls fail.
The frontend cannot infer whether discarding an implicit cast is sound
for a particular proof.

## Leaf policy

For reviewed contracts set `Context.leaves` to an explicit table such as
`&.{ .{ "v[i]", "x" }, .{ "scale", "w" } }`. Each reference and subscript
used as a term must match its compact source spelling exactly. A wrong
index, unknown identifier or duplicate match fails. An empty table rejects
all such leaves. The default null table is for trusted input only. It emits
raw reference names and projects subscripts onto their base identifiers,
discarding the index. Review cast, member and call bindings separately.

## A cross-language proof within Quicksilver

In [Quicksilver’s pinned RMSNorm example](https://github.com/quicksilver-ai/quicksilver/blob/b7abd96319aa35040b9acaef693778816994d37e/packages/quicklean/QuicksilverProofs/MathOrder.lean#L98-L105),
the consumer maps a Zig BF16 round trip and a Metal conversion to the same
abstract operator `op.T`. The [generated definitions](https://github.com/quicksilver-ai/quicksilver/blob/b7abd96319aa35040b9acaef693778816994d37e/packages/quicklean/QuicksilverProofs/GeneratedMathOrder.lean)
all reduce to `op.mul w (op.T (op.mul x inv))` after argument binding.
The theorem `rms_order` compares scalar and vector Metal scaling to the
Zig reference and checks an independent scalar formula. Moving the
conversion outside the final multiply changes the term. Lean checks this
ordering with abstract operations. GPU arithmetic and the choice of
bindings need separate validation.

Both sources belong to Quicksilver. The Zig function is its executable
reference, and the Metal assignments are from its own kernel. Separately,
the project pins upstream MLX source files by digest and compares Lean
models. The longer-term goal is to extract corresponding branches and
arithmetic from both MLX and Quicksilver and prove that the same inputs
select equivalent computations. The RMSNorm theorem covers only the
Quicksilver expressions above.

## Inventory

Run `bash dump.sh --inventory input.metal` for tab-separated file, start
byte, exclusive end byte, kind and opcode. With an injected prelude, set
`--base` to its byte length to rebase offsets. Template instantiations
can share spans. Inventory requires an unfiltered translation unit.

Require `category.rb` to call `MetaLean.category(kind, op)` on inventory
rows. Calls return `call` for consumer refinement. Ignored nodes return
nil and unfamiliar kinds return `unknown`. Run `ruby test-category.rb`.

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

## Quickpack integration

Install with `qpk add github:davidtai/metalean@<commit>`. The generic API remains
in `root.zig`. The optional [Quicksilver profile](quicksilver.zig) owns the
source selectors and expression bindings for this language. Compile it from
the resolved package directory with `zig build-exe quicksilver.zig`.
It emits a Lean fragment, source links and the ordered source spans used
by the consumer for drift detection. No QuickLean checkout is required.
