const std = @import("std");
const arithmetic = @import("root.zig").arithmetic;
const Node0 = struct {
    kind: []const u8 = "DeclRefExpr",
    op: []const u8 = "",
    name: []const u8 = "",
    children: []const Node0 = &.{},
};
fn leaf0(node: Node0) []const u8 {
    return node.name;
}
test "ordinary and overloaded arithmetic preserve operand order" {
    const heap = std.testing.allocator;
    const args = [_]Node0{ .{ .name = "operator-" }, .{ .name = "x" }, .{ .name = "y" } };
    try std.testing.expectError(error.UnsupportedNode, arithmetic(heap, args[0], leaf0));
    var n = Node0{ .kind = "BinaryOperator", .op = "-", .children = args[1..] };
    const term = try arithmetic(heap, n, leaf0);
    defer heap.free(term);
    try std.testing.expectEqualStrings("(op.sub x y)", term);
    n.op = "%";
    try std.testing.expectError(error.UnsupportedOperator, arithmetic(heap, n, leaf0));
    n.kind = "CXXOperatorCallExpr";
    try std.testing.expectError(error.Arity, arithmetic(heap, n, leaf0));
    n.children = &args;
    const overloaded = try arithmetic(heap, n, leaf0);
    defer heap.free(overloaded);
    try std.testing.expectEqualStrings(term, overloaded);
}

const m = @import("root.zig");
const N = m.Node;
const S = []const u8;
const expect = std.testing.expectEqualStrings;
const rejects = std.testing.expectError;
fn ref(name: S) N {
    return .{ .kind = "DeclRefExpr", .name = name };
}
fn bin(op: S, children: []const N) N {
    return .{ .kind = "BinaryOperator", .op = op, .children = children };
}
fn atom(n: N) !S {
    if (!n.is("DeclRefExpr")) return error.UnknownAtom;
    return n.name;
}
const a = ref("a");
const b = ref("b");
const one: N = .{ .kind = "IntegerLiteral", .value = "1" };

test "normalized declarations, span validation, literals and reductions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const root = try m.parse(alloc,
        \\{"kind":"VarDecl","name":"v","start":0,"stop":2,"children":[{"kind":"IntegerLiteral","value":"1"}]}
    , "v1");
    try expect("v1", try root.text("v1"));
    try rejects(error.InvalidSpan, root.text("v"));
    try rejects(error.MissingDeclaration, m.parse(alloc,
        \\{"kind":"VarDecl","stop":1}
    , "v"));
    var found: ?N = null;
    try root.findInit("v", &found);
    try std.testing.expectEqual(@as(u32, 1), try found.?.int());
    try rejects(error.DuplicateBinding, root.findInit("v", &found));
    var var_found: ?*const N = null;
    try root.findVar("v", &var_found);
    try std.testing.expect(var_found != null);
    try rejects(error.DuplicateBinding, root.findVar("v", &var_found));
    try rejects(error.Arity, a.only());
    try rejects(error.ExpectedInteger, a.int());
    try rejects(error.InvalidBinary, a.sides("+"));
    var out = std.Io.Writer.Allocating.init(alloc);
    try root.emitNumbers(&out.writer, "values");
    const ctx: m.Context = .{ .allocator = alloc, .source = "acc+=shuf(acc,8);acc+=shuf(acc,8)" };
    var count: usize = 0;
    const reduction: N = .{ .kind = "CompoundAssignOperator", .op = "+=", .children = &.{ a, .{ .kind = "CallExpr", .children = &.{ ref("shuffle"), a, one } } } };
    try ctx.distances(&reduction, "a", "shuffle", &out.writer, &count);
    try ctx.distances(&reduction, "a", "shuffle", &out.writer, &count);
    try expect("def values : List Nat := [1]\n1, 1", out.written());
    try rejects(error.InvalidReduction, ctx.distances(&reduction, "a", "other", &out.writer, &count));
    const bad: N = .{ .kind = "CompoundAssignOperator", .op = "+=" };
    try rejects(error.Arity, ctx.distances(&bad, "a", "shuffle", &out.writer, &count));
    // X18: a guarded shuffle step makes the unit unverified.
    const guarded: N = .{ .kind = "IfStmt", .children = &.{ .{ .kind = "BinaryOperator", .op = "<" }, reduction } };
    try rejects(error.UnverifiedNode, ctx.distances(&guarded, "a", "shuffle", &out.writer, &count));
}

test "Boolean composition and grouped arithmetic" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const leaves = [_][2]S{ .{ "a", "a" }, .{ "b", "b" }, .{ "c", "c" }, .{ "d", "d" }, .{ "e", "e" } };
    const ctx: m.Context = .{ .allocator = alloc, .source = "a", .leaves = &leaves };
    const conj = bin("&&", &.{ a, .{ .kind = "UnaryOperator", .op = "!", .children = &.{b} } });
    try expect("((a && (!b)) || b)", try m.predicate(alloc, bin("||", &.{ conj, b }), atom));
    try rejects(error.UnknownAtom, m.predicate(alloc, one, atom));
    const sum: N = .{ .kind = "ParenExpr", .children = &.{bin("+", &.{ a, b })} };
    const diff: N = .{ .kind = "CXXOperatorCallExpr", .children = &.{ ref("operator-"), ref("c"), ref("d") } };
    const fleft: N = .{ .kind = "DeclRefExpr", .name = "e", .ty = "float" };
    const div_node: N = .{ .kind = "BinaryOperator", .op = "/", .ty = "float", .children = &.{ bin("*", &.{ sum, diff }), fleft } };
    try expect("(op.div (op.mul (op.add a b) (op.sub c d)) e)", try ctx.expr(div_node));
    try rejects(error.Arity, ctx.expr(bin("*", &.{a})));
    try rejects(error.UnverifiedNode, ctx.expr(one));
    try rejects(error.UnverifiedNode, ctx.expr(bin(",", &.{ a, b })));
}

var recorded: usize = 0;
fn record(start: usize, stop: usize, _: S) void {
    recorded += stop - start;
}

test "typed calls, casts, rules and fail-closed accounting" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const src = "v[i]=(w*a)v[i]+=bu[i]=av[i]+=0t=bw*T(a)";
    const ctx: m.Context = .{
        .allocator = alloc,
        .source = src,
        .record = record,
        .leaves = &.{ .{ "v[i]", "v" }, .{ "u[i]", "u" }, .{ "w", "w" }, .{ "a", "a" }, .{ "b", "b" }, .{ "t", "t" } },
        .casts = &.{ .{ "T", "T" } },
        .calls = &.{ .{ .name = "sqrt", .arity = 1, .field = "sqrt" } },
    };
    const lhs: N = .{ .kind = "ArraySubscriptExpr", .stop = 4, .children = &.{ ref("v"), ref("i") } };
    const ulhs: N = .{ .kind = "ArraySubscriptExpr", .start = 17, .stop = 21, .children = &.{ ref("u"), ref("i") } };
    const cast_a: N = .{ .kind = "DeclRefExpr", .name = "a", .start = 8, .stop = 9 };
    const b_in_sum: N = .{ .kind = "DeclRefExpr", .name = "b", .start = 16, .stop = 17 };
    const b_in_t: N = .{ .kind = "DeclRefExpr", .name = "b", .start = 32, .stop = 33 };
    const cast: N = .{ .kind = "CXXFunctionalCastExpr", .ty = "T", .children = &.{a} };
    try expect("(op.T a)", try ctx.expr(.{ .kind = "CXXStaticCastExpr", .ty = "T", .children = &.{a} }));
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "CXXStaticCastExpr", .ty = "int", .children = &.{a} }));
    // X11: implicit narrowing cast is not stripped; it needs an explicit rule.
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "ImplicitCastExpr", .ty = "half", .children = &.{a} }));
    // A rule with an empty field is refused.
    const empty_cast_ctx: m.Context = .{ .allocator = alloc, .source = src, .leaves = &.{.{ "a", "a" }}, .casts = &.{.{ "float", "" }} };
    try rejects(error.UnverifiedNode, empty_cast_ctx.expr(.{ .kind = "CXXFunctionalCastExpr", .ty = "float", .children = &.{a} }));
    const call: N = .{ .kind = "CallExpr", .children = &.{ ref("sqrt"), cast } };
    try expect("(op.T (op.sqrt (op.T a)))", try ctx.expr(.{ .kind = "CXXUnresolvedConstructExpr", .ty = "T", .children = &.{call} }));
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "MetalAsTypeCastExpr", .stop = 4 }));
    try rejects(error.Arity, ctx.expr(.{ .kind = "CallExpr" }));
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "CallExpr", .children = &.{ a, b } }));
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "CallExpr", .children = &.{ .{ .kind = "ImplicitCastExpr", .children = &.{ref("sqrt")} }, a } }));
    try rejects(error.Arity, ctx.expr(.{ .kind = "CXXFunctionalCastExpr", .ty = "T" }));
    try rejects(error.Arity, ctx.expr(.{ .kind = "ArraySubscriptExpr" }));
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "ArraySubscriptExpr", .children = &.{ one, a } }));
    // X13: multi-argument calls cannot be erased to one argument.
    const sum_call: N = .{ .kind = "CallExpr", .children = &.{ ref("sum5"), a, b, a, b, a } };
    const sum_ctx: m.Context = .{ .allocator = alloc, .source = src, .leaves = &.{ .{ "a", "a" }, .{ "b", "b" } }, .calls = &.{.{ .name = "sum5", .arity = 5, .field = "" }} };
    try rejects(error.UnverifiedNode, sum_ctx.expr(sum_call));

    const val_a: N = .{ .kind = "DeclRefExpr", .name = "a", .start = 22, .stop = 23 };
    const cast_in: N = .{ .kind = "CXXFunctionalCastExpr", .ty = "T", .start = 7, .stop = 10, .children = &.{cast_a} };
    const mul_expr: N = .{ .kind = "BinaryOperator", .op = "*", .start = 5, .stop = 10, .children = &.{ .{ .kind = "DeclRefExpr", .name = "w", .start = 6, .stop = 7 }, cast_in } };
    const unmatched = bin("=", &.{ ulhs, val_a });
    const weighted: N = .{ .kind = "BinaryOperator", .op = "=", .start = 0, .stop = 10, .children = &.{ lhs, mul_expr } };
    const sum_stmt: N = .{ .kind = "CompoundAssignOperator", .op = "+=", .start = 10, .stop = 17, .children = &.{ lhs, b_in_sum } };
    const root: N = .{ .kind = "CompoundStmt", .children = &.{
        weighted,
        sum_stmt,
        .{ .kind = "VarDecl", .name = "t", .start = 30, .stop = 33, .children = &.{b_in_t} },
        .{ .kind = "NullStmt" },
    } };
    var out = std.Io.Writer.Allocating.init(alloc);
    recorded = 0;
    try ctx.terms(&out.writer, &root, &.{ m.rule("v[i]", "=", "weighted", "w a"), m.rule("v[i]", "+=", "sum", "v b"), m.rule("t", "init", "copy", "b") });
    try expect(
        \\def weighted (op : Arithmetic α) (w a : α) := (op.mul w (op.T a))
        \\def sum (op : Arithmetic α) (v b : α) := (op.add v b)
        \\def copy (op : Arithmetic α) (b : α) := b
        \\
    , out.written());
    // X15: an unmatched statement in the unit is unverified, not silently skipped.
    var f: m.Failure = .{};
    var c2 = ctx;
    c2.failure = &f;
    const with_unmatched: N = .{ .kind = "CompoundStmt", .children = &.{ weighted, unmatched, sum_stmt, .{ .kind = "VarDecl", .name = "t", .start = 30, .stop = 33, .children = &.{b_in_t} } } };
    try rejects(error.UnverifiedNode, c2.terms(&out.writer, &with_unmatched, &.{ m.rule("v[i]", "=", "weighted", "w a"), m.rule("v[i]", "+=", "sum", "v b"), m.rule("t", "init", "copy", "b") }));
    try expect("BinaryOperator", f.kind);
    // All sites of one rule must agree.
    const mixed: N = .{ .kind = "CompoundStmt", .children = &.{ weighted, .{ .kind = "BinaryOperator", .op = "=", .start = 17, .stop = 23, .children = &.{ lhs, val_a } } } };
    try rejects(error.InconsistentSites, ctx.terms(&out.writer, &mixed, &.{m.rule("v[i]", "=", "weighted", "w a")}));
    try rejects(error.SiteCount, ctx.terms(&out.writer, &root, &.{ .{ .lhs = "v[i]", .op = "=", .name = "weighted", .args = "w a", .count = 2 } }));
    try rejects(error.InvalidRule, ctx.terms(&out.writer, &root, &.{ .{ .lhs = "v[i]", .op = "=", .name = "x", .args = "w a", .count = 0 } }));
    const bad_arity: N = bin("=", &.{a});
    try rejects(error.Arity, ctx.terms(&out.writer, &bad_arity, &.{ m.rule("v[i]", "=", "weighted", "w a") }));
    try rejects(error.Arity, ctx.terms(&out.writer, &.{ .kind = "ReturnStmt" }, &.{ .{ .op = "return", .name = "r", .args = "a" } }));
}

test "strict leaves distinguish indices, names, and empty tables" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var ctx: m.Context = .{ .allocator = arena.allocator(), .source = "v[i]v[j]ab", .leaves = &.{ .{ "v[i]", "x" }, .{ "a", "weight" } } };
    const x: N = .{ .kind = "ArraySubscriptExpr", .stop = 4, .children = &.{ ref("v"), ref("i") } };
    const y: N = .{ .kind = "ArraySubscriptExpr", .start = 4, .stop = 8, .children = &.{ ref("v"), ref("j") } };
    const unspanned_x: N = .{ .kind = "ArraySubscriptExpr", .children = &.{ ref("v"), ref("i") } };
    const weight: N = .{ .kind = "DeclRefExpr", .name = "a", .start = 8, .stop = 9 };
    const other: N = .{ .kind = "DeclRefExpr", .name = "b", .start = 9, .stop = 10 };
    const bad_name: N = .{ .kind = "DeclRefExpr", .name = "a", .start = 9, .stop = 10 };
    try expect("(op.mul weight x)", try ctx.expr(bin("*", &.{ weight, x })));
    try rejects(error.UnverifiedNode, ctx.expr(y));
    try rejects(error.UnverifiedNode, ctx.expr(other));
    try rejects(error.UnverifiedNode, ctx.expr(unspanned_x));
    try rejects(error.UnverifiedNode, ctx.expr(bad_name));
    ctx.leaves = &.{};
    try rejects(error.UnverifiedNode, ctx.expr(x));
    ctx.leaves = &.{ .{ "a", "w" }, .{ "a", "a" } };
    try rejects(error.DuplicateLeaf, ctx.expr(weight));
}

test "multi-arg qualified calls, unary/ternary/cmp, C casts, literals, and return/switch rules" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const src = "metal::precise::rsqrt metal::fast::rsqrt metal::fma fmax 0.0f 1.0f";
    const leaves = [_][2]S{ .{ "a", "a" }, .{ "b", "b" } };
    const ctx: m.Context = .{
        .allocator = alloc,
        .source = src,
        .leaves = &leaves,
        .alg_type = "OpAlg α",
        .spellings = &.{ .{ "0.0f", "op.zero" } },
        .casts = &.{.{ "float", "toF32" }},
        .calls = &.{
            .{ .name = "metal::precise::rsqrt", .arity = 1, .field = "preciseRsqrt", .qualified = true },
            .{ .name = "metal::fma", .arity = 3, .field = "fma" },
            .{ .name = "fmax", .arity = 2, .field = "fmax" },
        },
    };
    const rsqrt_ok: N = .{ .kind = "DeclRefExpr", .name = "rsqrt", .start = 0, .stop = 21 };
    const rsqrt_fast: N = .{ .kind = "DeclRefExpr", .name = "rsqrt", .start = 22, .stop = 40 };
    const fma_ref: N = .{ .kind = "DeclRefExpr", .name = "fma", .start = 41, .stop = 51 };
    const fmax_ref: N = .{ .kind = "DeclRefExpr", .name = "fmax", .start = 52, .stop = 56 };
    const flit: N = .{ .kind = "FloatingLiteral", .value = "0.0", .start = 57, .stop = 61 };
    const flit_bad: N = .{ .kind = "FloatingLiteral", .value = "1.0", .start = 62, .stop = 66 };
    const ccast: N = .{ .kind = "CStyleCastExpr", .ty = "float", .children = &.{a} };
    try expect("(op.toF32 a)", try ctx.expr(ccast));
    try expect("(op.preciseRsqrt a)", try ctx.expr(.{ .kind = "CallExpr", .children = &.{ rsqrt_ok, a } }));
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "CallExpr", .children = &.{ rsqrt_fast, a } }));
    // Unqualified profile entry `rsqrt` must fail closed against both precise and fast namespaced calls.
    const unqual_ctx: m.Context = .{
        .allocator = alloc,
        .source = src,
        .leaves = &leaves,
        .calls = &.{.{ .name = "rsqrt", .arity = 1, .field = "rsqrt" }},
    };
    try rejects(error.QualifiedCalleeMismatch, unqual_ctx.expr(.{ .kind = "CallExpr", .children = &.{ rsqrt_ok, a } }));
    try rejects(error.QualifiedCalleeMismatch, unqual_ctx.expr(.{ .kind = "CallExpr", .children = &.{ rsqrt_fast, a } }));
    try expect("(op.fma a b op.zero)", try ctx.expr(.{ .kind = "CallExpr", .children = &.{ fma_ref, a, b, flit } }));
    try expect("(op.fmax a a)", try ctx.expr(.{ .kind = "CallExpr", .children = &.{ fmax_ref, a, a } }));
    try rejects(error.UnverifiedNode, ctx.expr(flit_bad));
    try expect("(op.neg a)", try ctx.expr(.{ .kind = "UnaryOperator", .op = "-", .children = &.{a} }));
    try expect("(op.not a)", try ctx.expr(.{ .kind = "UnaryOperator", .op = "!", .children = &.{a} }));
    try expect("(op.bitNot a)", try ctx.expr(.{ .kind = "UnaryOperator", .op = "~", .children = &.{a} }));
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "UnaryOperator", .op = "*", .children = &.{a} }));
    try expect("(op.select (op.lt a b) a b)", try ctx.expr(.{ .kind = "ConditionalOperator", .children = &.{ bin("<", &.{ a, b }), a, b } }));
    try rejects(error.Arity, ctx.expr(.{ .kind = "ConditionalOperator", .children = &.{ a, b } }));
    try expect("(op.or_ (op.and_ (op.eq a b) (op.ne a b)) (op.ge a b))", try ctx.expr(bin("||", &.{ bin("&&", &.{ bin("==", &.{ a, b }), bin("!=", &.{ a, b }) }), bin(">=", &.{ a, b }) })));
    try expect("(op.and_ (op.le a b) (op.gt a b))", try ctx.expr(bin("&&", &.{ bin("<=", &.{ a, b }), bin(">", &.{ a, b }) })));

    const ret0: N = .{ .kind = "ReturnStmt", .children = &.{.{ .kind = "CallExpr", .start = 0, .stop = 21, .children = &.{ rsqrt_ok, a } }} };
    const ret1: N = .{ .kind = "ReturnStmt", .children = &.{.{ .kind = "UnaryOperator", .op = "-", .start = 0, .stop = 1, .children = &.{a} }} };
    const sw: N = .{ .kind = "SwitchStmt", .children = &.{
        a,
        .{ .kind = "CaseStmt", .children = &.{ .{ .kind = "ConstantExpr", .value = "0" }, ret0 } },
        .{ .kind = "CaseStmt", .children = &.{ .{ .kind = "ImplicitCastExpr", .children = &.{one} }, ret1 } },
        .{ .kind = "DefaultStmt", .line = 4, .children = &.{ret1} },
    } };
    var r0: m.Rule = .{ .op = "return", .name = "caseZero", .args = "a", .case_label = "0" };
    const r1: m.Rule = .{ .op = "return", .name = "caseOne", .args = "a", .case_label = "1" };
    const r_def: m.Rule = .{ .op = "return", .name = "defaultRet", .args = "a", .case_label = "default" };
    const r_plain: m.Rule = .{ .op = "return", .name = "directRet", .args = "a" };
    var out = std.Io.Writer.Allocating.init(alloc);
    try ctx.terms(&out.writer, &sw, &.{ r0, r1, r_def });
    try ctx.terms(&out.writer, &ret1, &.{r_plain});
    try expect(
        \\def caseZero (op : OpAlg α) (a : α) := (op.preciseRsqrt a)
        \\def caseOne (op : OpAlg α) (a : α) := (op.neg a)
        \\def defaultRet (op : OpAlg α) (a : α) := (op.neg a)
        \\def directRet (op : OpAlg α) (a : α) := (op.neg a)
        \\
    , out.written());
    r0.case_label = "9";
    try rejects(error.SiteCount, ctx.terms(&out.writer, &sw, &.{r0}));
    // An unhandled switch arm or an unlowered discriminant stays unverified.
    r0.case_label = "0";
    try rejects(error.UnverifiedNode, ctx.terms(&out.writer, &sw, &.{ r0, r1 }));
    var f: m.Failure = .{};
    var c3 = ctx;
    c3.failure = &f;
    c3.leaves = &.{.{ "b", "b" }};
    try rejects(error.UnverifiedNode, c3.terms(&out.writer, &sw, &.{r0}));
    try expect("DeclRefExpr", f.kind);
    try rejects(error.Arity, ctx.terms(&out.writer, &.{ .kind = "SwitchStmt", .children = &.{a} }, &.{r0}));
    // An unhandled case arm fails closed even when another label is requested.
    const sw_missing: N = .{ .kind = "SwitchStmt", .children = &.{
        a,
        .{ .kind = "CaseStmt", .children = &.{ .{ .kind = "ConstantExpr", .value = "0" }, ret0 } },
        .{ .kind = "CaseStmt", .children = &.{ .{ .kind = "ConstantExpr", .value = "1" }, ret1 } },
    } };
    try rejects(error.UnverifiedNode, ctx.terms(&out.writer, &sw_missing, &.{r0}));
    const r_other: m.Rule = .{ .op = "return", .name = "caseOther", .args = "a", .case_label = "1" };
    var sm_out = std.Io.Writer.Allocating.init(alloc);
    try ctx.terms(&sm_out.writer, &sw_missing, &.{ r0, r_other });
    try expect(
        \\def caseZero (op : OpAlg α) (a : α) := (op.preciseRsqrt a)
        \\def caseOther (op : OpAlg α) (a : α) := (op.neg a)
        \\
    , sm_out.written());
}

test "normalized Clang rows with cast and line fields parse without unknown fields" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const row =
        \\{"kind":"FunctionDecl","op":"","name":"plain","ty":"void ()","value":"","cast":"","is_constexpr":false,"line":2,"start":0,"stop":5,"children":[{"kind":"ImplicitCastExpr","op":"","name":"","ty":"float","value":"","cast":"FloatingCast","is_constexpr":false,"line":0,"start":2,"stop":3,"children":[{"kind":"DeclRefExpr","op":"","name":"j","ty":"float","value":"","cast":"","is_constexpr":false,"line":0,"start":2,"stop":3,"children":[]}]}]}
    ;
    const root = try m.parse(alloc, row, "p=j+k");
    try std.testing.expectEqual(@as(usize, 2), root.line);
    try std.testing.expectEqualStrings("FloatingCast", root.children[0].cast);
}

test "typed shift/mod/div, bitwise ops, template unwrapping, compound ops, guards and if_cond" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const src = "bits==4 bits==2 a b";
    const leaves = [_][2]S{ .{ "a", "a" }, .{ "b", "b" }, .{ "bits", "bits" } };
    const ctx: m.Context = .{
        .allocator = alloc,
        .source = src,
        .leaves = &leaves,
        .alg_type = "BitAlg α",
        .spellings = &.{ .{ "1", "op.one" }, .{ "2", "op.two" }, .{ "4", "op.four" } },
        .record = record,
    };
    const subst: N = .{ .kind = "SubstNonTypeTemplateParmExpr", .children = &.{.{ .kind = "ConstantExpr", .children = &.{one} }} };
    try expect("op.one", try ctx.expr(subst));
    try expect("(op.bitOr (op.bitAnd a b) (op.bitXor a b))", try ctx.expr(bin("|", &.{ bin("&", &.{ a, b }), bin("^", &.{ a, b }) })));
    try expect("(op.shl a b)", try ctx.expr(bin("<<", &.{ a, b })));

    // Type-preserving >> / % / /: uint >> and int >> must never lower to the same op.
    const ua: N = .{ .kind = "DeclRefExpr", .name = "a", .ty = "const unsigned int", .start = 16, .stop = 17 };
    const ub: N = .{ .kind = "DeclRefExpr", .name = "b", .ty = "uint", .start = 18, .stop = 19 };
    const sa: N = .{ .kind = "DeclRefExpr", .name = "a", .ty = "int", .start = 16, .stop = 17 };
    const sb: N = .{ .kind = "DeclRefExpr", .name = "b", .ty = "int", .start = 18, .stop = 19 };
    const fa: N = .{ .kind = "DeclRefExpr", .name = "a", .ty = "float", .start = 16, .stop = 17 };
    const fb: N = .{ .kind = "DeclRefExpr", .name = "b", .ty = "float", .start = 18, .stop = 19 };

    const u_shr = try ctx.expr(.{ .kind = "BinaryOperator", .op = ">>", .ty = "uint", .children = &.{ ua, ub } });
    const s_shr = try ctx.expr(.{ .kind = "BinaryOperator", .op = ">>", .ty = "int", .children = &.{ sa, sb } });
    try expect("(op.shr_u a b)", u_shr);
    try expect("(op.shr_s a b)", s_shr);
    try std.testing.expect(!std.mem.eql(u8, u_shr, s_shr));
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "BinaryOperator", .op = ">>", .ty = "float", .children = &.{ fa, fb } }));
    try rejects(error.UnverifiedNode, ctx.expr(bin(">>", &.{ a, b })));

    try expect("(op.mod_u a b)", try ctx.expr(.{ .kind = "BinaryOperator", .op = "%", .ty = "uint", .children = &.{ ua, ub } }));
    try expect("(op.mod_s a b)", try ctx.expr(.{ .kind = "BinaryOperator", .op = "%", .ty = "int", .children = &.{ sa, sb } }));
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "BinaryOperator", .op = "%", .ty = "uint", .children = &.{ ua, sb } }));
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "BinaryOperator", .op = "%", .ty = "float", .children = &.{ fa, fb } }));

    try expect("(op.div a b)", try ctx.expr(.{ .kind = "BinaryOperator", .op = "/", .ty = "float", .children = &.{ fa, fb } }));
    try expect("(op.div_u a b)", try ctx.expr(.{ .kind = "BinaryOperator", .op = "/", .ty = "uint", .children = &.{ ua, ub } }));
    try expect("(op.div_s a b)", try ctx.expr(.{ .kind = "BinaryOperator", .op = "/", .ty = "int", .children = &.{ sa, sb } }));
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "BinaryOperator", .op = "/", .ty = "float", .children = &.{ fa, sb } }));
    try rejects(error.UnverifiedNode, ctx.expr(bin("/", &.{ a, b })));

    const bits_ref: N = .{ .kind = "DeclRefExpr", .name = "bits", .ty = "int" };
    const four_lit: N = .{ .kind = "IntegerLiteral", .value = "4", .ty = "int" };
    const two_lit: N = .{ .kind = "IntegerLiteral", .value = "2", .ty = "int" };
    const cond4: N = .{ .kind = "BinaryOperator", .op = "==", .ty = "bool", .start = 0, .stop = 7, .children = &.{ bits_ref, four_lit } };
    const cond2: N = .{ .kind = "BinaryOperator", .op = "==", .ty = "bool", .start = 8, .stop = 15, .children = &.{ bits_ref, two_lit } };
    const sub_assign: N = .{ .kind = "CompoundAssignOperator", .op = "-=", .ty = "float", .start = 16, .stop = 19, .children = &.{ fa, fb } };
    const div_assign: N = .{ .kind = "CompoundAssignOperator", .op = "/=", .ty = "uint", .start = 16, .stop = 19, .children = &.{ ua, ub } };
    const else_assign: N = .{ .kind = "BinaryOperator", .op = "=", .ty = "float", .start = 16, .stop = 19, .children = &.{ fa, fb } };
    const runtime_branch: N = .{ .kind = "IfStmt", .is_constexpr = false, .line = 3, .children = &.{ cond2, div_assign, else_assign } };
    const constexpr_branch: N = .{ .kind = "IfStmt", .is_constexpr = true, .line = 2, .children = &.{ cond4, sub_assign, runtime_branch } };

    // Runtime `if` without an explicit path emits unverified(IfStmt, line).
    var out = std.Io.Writer.Allocating.init(alloc);
    var f: m.Failure = .{};
    var c2 = ctx;
    c2.failure = &f;
    try rejects(error.UnverifiedNode, c2.terms(&out.writer, &constexpr_branch, &.{
        .{ .lhs = "a", .op = "/=", .name = "q2Step", .args = "a b", .if_cond = "bits==2" },
    }));
    try expect("IfStmt", f.kind);
    try std.testing.expectEqual(@as(usize, 3), f.line);

    // Compile-time `if constexpr` needs no path; runtime `if` with explicit path tags both def & site.
    recorded = 0;
    const rules = [_]m.Rule{
        .{ .lhs = "a", .op = "-=", .name = "q4Step", .args = "a b", .if_cond = "bits==4" },
        .{ .lhs = "a", .op = "/=", .name = "q2Step", .args = "a b", .if_cond = "bits==2", .path = "bits2" },
        .{ .lhs = "a", .op = "=", .name = "fallbackStep", .args = "b", .if_cond = "bits==2", .if_else = true, .path = "other" },
    };
    try ctx.terms(&out.writer, &constexpr_branch, &rules);
    try expect(
        \\def q4Step (op : BitAlg α) (a b : α) := (op.sub a b)
        \\def q2Step_bits2 (op : BitAlg α) (a b : α) := (op.div_u a b)
        \\def fallbackStep_other (op : BitAlg α) (b : α) := b
        \\
    , out.written());
    try std.testing.expectEqual(@as(usize, 7), recorded);

    const missing_else: m.Rule = .{ .lhs = "a", .op = "=", .name = "noElse", .args = "b", .if_cond = "bits==9", .if_else = true };
    try rejects(error.SiteCount, ctx.terms(&out.writer, &constexpr_branch, &.{missing_else}));
    const no_else_if: N = .{ .kind = "IfStmt", .is_constexpr = true, .children = &.{ cond4, sub_assign } };
    const missing_else2: m.Rule = .{ .lhs = "a", .op = "=", .name = "noElse", .args = "b", .if_cond = "bits==4", .if_else = true };
    try rejects(error.SiteCount, ctx.terms(&out.writer, &no_else_if, &.{missing_else2}));

    // X16: every compound assignment emits (op.<typed base> lhs rhs), never rhs alone.
    const compound_src = "abcdefghijkl";
    const leafpairs = [_][2]S{ .{ "a", "a" }, .{ "b", "b" }, .{ "c", "c" }, .{ "d", "d" }, .{ "e", "e" }, .{ "f", "f" }, .{ "g", "g" }, .{ "h", "h" }, .{ "i", "i" }, .{ "j", "j" }, .{ "k", "k" }, .{ "l", "l" } };
    const c = m.Context{ .allocator = alloc, .source = compound_src, .leaves = &leafpairs };
    const x: N = .{ .kind = "DeclRefExpr", .name = "a", .ty = "float", .start = 0, .stop = 1 };
    const y: N = .{ .kind = "DeclRefExpr", .name = "b", .ty = "float", .start = 1, .stop = 2 };
    const ui: N = .{ .kind = "DeclRefExpr", .name = "c", .ty = "uint", .start = 2, .stop = 3 };
    const uj: N = .{ .kind = "DeclRefExpr", .name = "d", .ty = "uint", .start = 3, .stop = 4 };
    const si: N = .{ .kind = "DeclRefExpr", .name = "e", .ty = "int", .start = 4, .stop = 5 };
    const sj: N = .{ .kind = "DeclRefExpr", .name = "f", .ty = "int", .start = 5, .stop = 6 };
    const kas: N = .{ .kind = "DeclRefExpr", .name = "g", .ty = "uint", .start = 6, .stop = 7 };
    const la: N = .{ .kind = "DeclRefExpr", .name = "h", .ty = "uint", .start = 7, .stop = 8 };
    const cases = [_]struct { op: S, n: N, want: S }{
        .{ .op = "-=", .n = .{ .kind = "CompoundAssignOperator", .op = "-=", .ty = "float", .start = 0, .stop = 2, .children = &.{ x, y } }, .want = "(op.sub a b)" },
        .{ .op = "*=", .n = .{ .kind = "CompoundAssignOperator", .op = "*=", .ty = "float", .start = 0, .stop = 2, .children = &.{ x, y } }, .want = "(op.mul a b)" },
        .{ .op = "%=", .n = .{ .kind = "CompoundAssignOperator", .op = "%=", .ty = "uint", .start = 2, .stop = 4, .children = &.{ ui, uj } }, .want = "(op.mod_u c d)" },
        .{ .op = "<<=", .n = .{ .kind = "CompoundAssignOperator", .op = "<<=", .ty = "uint", .start = 2, .stop = 4, .children = &.{ ui, uj } }, .want = "(op.shl c d)" },
        .{ .op = ">>=", .n = .{ .kind = "CompoundAssignOperator", .op = ">>=", .ty = "uint", .start = 2, .stop = 4, .children = &.{ ui, uj } }, .want = "(op.shr_u c d)" },
        .{ .op = "&=", .n = .{ .kind = "CompoundAssignOperator", .op = "&=", .ty = "uint", .start = 2, .stop = 4, .children = &.{ ui, uj } }, .want = "(op.bitAnd c d)" },
        .{ .op = "|=", .n = .{ .kind = "CompoundAssignOperator", .op = "|=", .ty = "uint", .start = 2, .stop = 4, .children = &.{ ui, uj } }, .want = "(op.bitOr c d)" },
        .{ .op = "^=", .n = .{ .kind = "CompoundAssignOperator", .op = "^=", .ty = "uint", .start = 2, .stop = 4, .children = &.{ ui, uj } }, .want = "(op.bitXor c d)" },
        .{ .op = "/=", .n = .{ .kind = "CompoundAssignOperator", .op = "/=", .ty = "int", .start = 4, .stop = 6, .children = &.{ si, sj } }, .want = "(op.div_s e f)" },
        .{ .op = "-=", .n = .{ .kind = "CompoundAssignOperator", .op = "-=", .ty = "uint", .start = 6, .stop = 8, .children = &.{ kas, la } }, .want = "(op.sub g h)" },
    };
    for (cases) |case| {
        const node: N = .{ .kind = "CompoundStmt", .children = &.{case.n} };
        out.clearRetainingCapacity();
        try c.terms(&out.writer, &node, &.{.{ .lhs = case.n.children[0].name, .op = case.op, .name = "t", .args = "a b" }});
        const prefix = try std.fmt.allocPrint(alloc, "def t (op : Arithmetic α) (a b : α) := {s}\n", .{case.want});
        try expect(prefix, out.written());
    }
    // A typed compound op with mixed operand types is unverified, not dropped.
    const mixed_div: N = .{ .kind = "CompoundAssignOperator", .op = "/=", .ty = "float", .start = 1, .stop = 2, .children = &.{ x, sj } };
    try rejects(error.UnverifiedNode, c.expr(mixed_div));

    // X14: control flow around a lowered statement is never silently traversed.
    const gsrc = "abababababababababab";
    const gleaves = [_][2]S{ .{ "a", "a" }, .{ "b", "b" } };
    const g = m.Context{ .allocator = alloc, .source = gsrc, .leaves = &gleaves };
    const gx: N = .{ .kind = "DeclRefExpr", .name = "a", .ty = "float", .start = 0, .stop = 1 };
    const gy: N = .{ .kind = "DeclRefExpr", .name = "b", .ty = "float", .start = 1, .stop = 2 };
    const gsub: N = .{ .kind = "CompoundAssignOperator", .op = "-=", .ty = "float", .start = 2, .stop = 4, .children = &.{ gx, gy } };
    const in_loop: N = .{ .kind = "ForStmt", .children = &.{gsub} };
    try rejects(error.UnverifiedNode, g.terms(&out.writer, &in_loop, &.{ .{ .lhs = "a", .op = "-=", .name = "loopStep", .args = "a b" } }));
    const guarded_site: N = .{ .kind = "IfStmt", .children = &.{ gsub } };
    try rejects(error.UnverifiedNode, g.terms(&out.writer, &guarded_site, &.{ .{ .lhs = "a", .op = "-=", .name = "ifStep", .args = "a b" } }));
    // X12: ArraySubscriptExpr indices are never dropped; k[qi+j] and k[qi+j+1] are distinct.
    const arr_src = "k[qi+j]k[qi+j+1]";
    const arr_leaves = [_][2]S{ .{ "k[qi+j]", "k" }, .{ "k[qi+j+1]", "k1" } };
    const ac = m.Context{ .allocator = alloc, .source = arr_src, .leaves = &arr_leaves };
    const arr0: N = .{ .kind = "ArraySubscriptExpr", .start = 0, .stop = 7, .children = &.{ ref("k"), ref("qi") } };
    const arr1: N = .{ .kind = "ArraySubscriptExpr", .start = 7, .stop = 16, .children = &.{ ref("k"), ref("qi") } };
    try expect("k", try ac.expr(arr0));
    try expect("k1", try ac.expr(arr1));
}

test "real Metal Clang decay casts on call callee and array base fail closed on value casts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    // Real Metal Clang spans: `metal::precise::rsqrt(x)+x_row[h]arr[h]` and `missing==1`.
    const src = "metal::precise::rsqrt(x)+x_row[h]arr[h]missing==1";
    const leaves = [_][2]S{ .{ "x", "x" }, .{ "x_row[h]", "row" }, .{ "arr[h]", "arr" }, .{ "h", "h" } };
    const ctx: m.Context = .{
        .allocator = alloc,
        .source = src,
        .leaves = &leaves,
        .casts = &.{.{ "float", "toF32" }},
        .calls = &.{.{ .name = "metal::precise::rsqrt", .arity = 1, .field = "preciseRsqrt", .qualified = true }},
    };
    const callee_decay: N = .{ .kind = "ImplicitCastExpr", .cast = "FunctionToPointerDecay", .ty = "float (*)(float)", .start = 0, .stop = 21, .children = &.{.{ .kind = "DeclRefExpr", .name = "rsqrt", .ty = "float (float)", .start = 0, .stop = 21 }} };
    const arg_lvalue: N = .{ .kind = "ImplicitCastExpr", .cast = "LValueToRValue", .ty = "float", .start = 22, .stop = 23, .children = &.{.{ .kind = "DeclRefExpr", .name = "x", .start = 22, .stop = 23 }} };
    const call: N = .{ .kind = "CallExpr", .ty = "float", .children = &.{ callee_decay, arg_lvalue } };
    try expect("(op.preciseRsqrt (op.toF32 x))", try ctx.expr(call));
    // The callee is matched as a whole including its qualifier span.
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "CallExpr", .children = &.{ .{ .kind = "ImplicitCastExpr", .cast = "FloatingCast", .ty = "float", .children = &.{.{ .kind = "DeclRefExpr", .name = "rsqrt", .start = 0, .stop = 21 }} }, arg_lvalue } }));
    // Arguments are never stripped: a value cast on an argument stays unverified.
    const half_arg: N = .{ .kind = "ImplicitCastExpr", .cast = "FloatingCast", .ty = "half", .children = &.{arg_lvalue} };
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "CallExpr", .children = &.{ callee_decay, half_arg } }));
    // Real Clang wraps the callee and array base in pointer/lvalue decay casts.
    const ptr_base: N = .{ .kind = "ImplicitCastExpr", .cast = "LValueToRValue", .ty = "const device float *", .start = 25, .stop = 30, .children = &.{.{ .kind = "DeclRefExpr", .name = "x_row", .ty = "const device float *", .start = 25, .stop = 30 }} };
    const idx_lvalue: N = .{ .kind = "ImplicitCastExpr", .cast = "LValueToRValue", .ty = "uint", .start = 31, .stop = 32, .children = &.{.{ .kind = "DeclRefExpr", .name = "h", .ty = "uint", .start = 31, .stop = 32 }} };
    const subscript_lvalue: N = .{ .kind = "ArraySubscriptExpr", .start = 25, .stop = 33, .ty = "const device float", .children = &.{ ptr_base, idx_lvalue } };
    try expect("row", try ctx.expr(subscript_lvalue));
    const ptr_wrap: N = .{ .kind = "ImplicitCastExpr", .cast = "LValueToRValue", .ty = "float", .children = &.{subscript_lvalue} };
    const sum: N = .{ .kind = "BinaryOperator", .op = "+", .ty = "float", .children = &.{ call, ptr_wrap } };
    try expect("(op.add (op.preciseRsqrt (op.toF32 x)) (op.toF32 row))", try ctx.expr(sum));
    const arr_decay: N = .{ .kind = "ImplicitCastExpr", .cast = "ArrayToPointerDecay", .ty = "float *", .start = 33, .stop = 36, .children = &.{.{ .kind = "DeclRefExpr", .name = "arr", .ty = "float[4]", .start = 33, .stop = 36 }} };
    const arr_idx: N = .{ .kind = "ImplicitCastExpr", .cast = "LValueToRValue", .ty = "uint", .start = 37, .stop = 38, .children = &.{.{ .kind = "DeclRefExpr", .name = "h", .ty = "uint", .start = 37, .stop = 38 }} };
    const arr_sub: N = .{ .kind = "ArraySubscriptExpr", .start = 33, .stop = 39, .children = &.{ arr_decay, arr_idx } };
    try expect("arr", try ctx.expr(arr_sub));
    // A value cast on the array base is not decay and fails closed.
    try rejects(error.UnverifiedNode, ctx.expr(.{ .kind = "ArraySubscriptExpr", .start = 33, .stop = 39, .children = &.{ .{ .kind = "ImplicitCastExpr", .cast = "FloatingCast", .children = &.{.{ .kind = "DeclRefExpr", .name = "arr" }} }, arr_idx } }));
    // Implicit float->half stays unverified with the cast kind recorded.
    var failure: m.Failure = .{};
    var c2 = ctx;
    c2.failure = &failure;
    try rejects(error.UnverifiedNode, c2.expr(.{ .kind = "ImplicitCastExpr", .cast = "FloatingCast", .ty = "half", .line = 7, .children = &.{arg_lvalue} }));
    try expect("ImplicitCastExpr", failure.kind);
    try std.testing.expectEqual(@as(usize, 7), failure.line);
    // An if_cond condition must lower; an unlowerable condition stays unverified.
    const branch_cond: N = .{ .kind = "BinaryOperator", .op = "==", .ty = "bool", .start = 39, .stop = 49, .children = &.{ .{ .kind = "DeclRefExpr", .name = "missing", .ty = "int" }, .{ .kind = "IntegerLiteral", .value = "1", .ty = "int" } } };
    const body_assign: N = .{ .kind = "BinaryOperator", .op = "=", .ty = "float", .start = 22, .stop = 23, .children = &.{ .{ .kind = "DeclRefExpr", .name = "x", .ty = "float", .start = 22, .stop = 23 }, arg_lvalue } };
    const branch: N = .{ .kind = "IfStmt", .is_constexpr = true, .children = &.{ branch_cond, body_assign } };
    var out2 = std.Io.Writer.Allocating.init(alloc);
    try rejects(error.UnverifiedNode, c2.terms(&out2.writer, &branch, &.{.{ .lhs = "x", .op = "=", .name = "step", .args = "x", .if_cond = "missing==1" }}));
}
