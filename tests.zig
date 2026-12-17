const std = @import("std");
const arithmetic = @import("root.zig").arithmetic;
const Node = struct {
    kind: []const u8 = "DeclRefExpr",
    op: []const u8 = "",
    name: []const u8 = "",
    children: []const Node = &.{},
};
fn leaf(node: Node) []const u8 {
    return node.name;
}
test "ordinary and overloaded arithmetic preserve operand order" {
    const heap = std.testing.allocator;
    const args = [_]Node{ .{ .name = "operator-" }, .{ .name = "x" }, .{ .name = "y" } };
    try std.testing.expectError(error.UnsupportedNode, arithmetic(heap, args[0], leaf));
    var n = Node{ .kind = "BinaryOperator", .op = "-", .children = args[1..] };
    const term = try arithmetic(heap, n, leaf);
    defer heap.free(term);
    try std.testing.expectEqualStrings("(op.sub x y)", term);
    n.op = "%";
    try std.testing.expectError(error.UnsupportedOperator, arithmetic(heap, n, leaf));
    n.kind = "CXXOperatorCallExpr";
    try std.testing.expectError(error.Arity, arithmetic(heap, n, leaf));
    n.children = &args;
    const overloaded = try arithmetic(heap, n, leaf);
    defer heap.free(overloaded);
    try std.testing.expectEqualStrings(term, overloaded);
}

const m = @import("root.zig");
const N = m.Node;
const S = []const u8;
const expect = std.testing.expectEqualStrings;
const rejects = std.testing.expectError;
fn ref(name: S) N {
    return .{ .kind = "DeclRefExpr", .name = name, .stop = 1 };
}
fn bin(op: S, children: []const N) N {
    return .{ .kind = "BinaryOperator", .op = op, .children = children, .stop = 1 };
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
    try rejects(error.Arity, a.only());
    try rejects(error.ExpectedInteger, a.int());
    try rejects(error.InvalidBinary, a.sides("+"));
    var out = std.Io.Writer.Allocating.init(alloc);
    try root.emitNumbers(&out.writer, "values");
    var count: usize = 0;
    const reduction: N = .{ .kind = "CompoundAssignOperator", .op = "+=", .children = &.{ a, .{ .kind = "CallExpr", .children = &.{ ref("shuffle"), a, one } } } };
    try reduction.distances("a", "shuffle", &out.writer, &count);
    try reduction.distances("a", "shuffle", &out.writer, &count);
    try expect("def values : List Nat := [1]\n1, 1", out.written());
    try rejects(error.InvalidReduction, reduction.distances("a", "other", &out.writer, &count));
    const bad: N = .{ .kind = "CompoundAssignOperator", .op = "+=" };
    try rejects(error.Arity, bad.distances("a", "shuffle", &out.writer, &count));
}

test "Boolean composition and grouped arithmetic" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const ctx: m.Context = .{ .allocator = alloc, .source = "a" };
    const conj = bin("&&", &.{ a, .{ .kind = "UnaryOperator", .op = "!", .children = &.{b} } });
    try expect("((a && (!b)) || b)", try m.predicate(alloc, bin("||", &.{ conj, b }), atom));
    try rejects(error.UnknownAtom, m.predicate(alloc, one, atom));
    const sum: N = .{ .kind = "ParenExpr", .children = &.{bin("+", &.{ a, b })} };
    const diff: N = .{ .kind = "CXXOperatorCallExpr", .children = &.{ ref("operator-"), ref("c"), ref("d") } };
    var div_node = bin("/", &.{ bin("*", &.{ sum, diff }), ref("e") });
    div_node.ty = "float";
    try expect("(op.div (op.mul (op.add a b) (op.sub c d)) e)", try ctx.expr(div_node));
    try rejects(error.Arity, ctx.expr(bin("*", &.{a})));
    try rejects(error.UnsupportedOperator, ctx.expr(bin(",", &.{ a, b })));
    try rejects(error.UnsupportedNode, ctx.expr(one));
}

var recorded: usize = 0;
fn record(start: usize, stop: usize, _: S) void {
    recorded += stop - start;
}

test "typed calls, assignment filters, duplicate and conflicting sites" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const ctx: m.Context = .{
        .allocator = alloc,
        .source = "v [i]",
        .record = record,
        .casts = &.{ .{ "float", "" }, .{ "Half", "T" } },
        .calls = &.{.{ .name = "sqrt", .arity = 1, .field = "sqrt" }},
        .spellings = &.{.{ "v[i]", "val" }},
    };
    const lhs: N = .{ .kind = "ArraySubscriptExpr", .stop = 5, .children = &.{ ref("v"), ref("i") } };
    const cast: N = .{ .kind = "CXXFunctionalCastExpr", .ty = "Half", .children = &.{a} };
    try expect("(op.T a)", try ctx.expr(.{ .kind = "CXXStaticCastExpr", .ty = "Half", .children = &.{a} }));
    try rejects(error.UnsupportedCast, ctx.expr(.{ .kind = "CXXStaticCastExpr", .ty = "int", .children = &.{a} }));
    const call: N = .{ .kind = "CallExpr", .children = &.{ ref("sqrt"), cast } };
    try expect("(op.sqrt (op.T a))", try ctx.expr(.{ .kind = "CXXUnresolvedConstructExpr", .ty = "float", .children = &.{call} }));
    try expect("val", try ctx.expr(.{ .kind = "MetalAsTypeCastExpr", .stop = 5 }));
    try rejects(error.Arity, ctx.expr(.{ .kind = "CallExpr" }));
    try rejects(error.UnsupportedCall, ctx.expr(.{ .kind = "CallExpr", .children = &.{ a, b } }));
    try rejects(error.UnsupportedCast, ctx.expr(.{ .kind = "CXXFunctionalCastExpr", .ty = "int" }));
    try rejects(error.Arity, ctx.expr(.{ .kind = "ArraySubscriptExpr" }));
    try rejects(error.InvalidBase, ctx.expr(.{ .kind = "ArraySubscriptExpr", .children = &.{ one, a } }));
    const plain = bin("=", &.{ lhs, a });
    const weighted = bin("=", &.{ lhs, bin("*", &.{ ref("weight"), cast }) });
    const root: N = .{ .kind = "CompoundStmt", .children = &.{ plain, weighted, bin("+=", &.{ lhs, b }), .{ .kind = "VarDecl", .name = "t", .children = &.{b} } } };
    var yes = m.rule("v[i]", "=", "weighted", "weight a");
    yes.requires_ref = "weight";
    var no = m.rule("v[i]", "=", "plain", "a");
    no.excludes_ref = "weight";
    var out = std.Io.Writer.Allocating.init(alloc);
    recorded = 0;
    try ctx.terms(&out.writer, root, &.{ yes, no, m.rule("v[i]", "+=", "sum", "v b"), m.rule("t", "init", "copy", "b") });
    try std.testing.expectEqual(@as(usize, 4), recorded);
    try expect(
        \\def weighted (op : Arithmetic α) (weight a : α) := (op.mul weight (op.T a))
        \\def plain (op : Arithmetic α) (a : α) := a
        \\def sum (op : Arithmetic α) (v b : α) := (op.add v b)
        \\def copy (op : Arithmetic α) (b : α) := b
        \\
    , out.written());
    yes.requires_ref = null;
    try rejects(error.InconsistentSites, ctx.terms(&out.writer, root, &.{yes}));
    yes.binary_only = true;
    try ctx.terms(&out.writer, root, &.{yes});
    yes.count = 2;
    try rejects(error.SiteCount, ctx.terms(&out.writer, root, &.{yes}));
    yes.count = 0;
    try rejects(error.InvalidRule, ctx.terms(&out.writer, root, &.{yes}));
    try rejects(error.Arity, ctx.terms(&out.writer, bin("=", &.{a}), &.{no}));
}

test "strict leaves distinguish indices, names, and empty tables" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var ctx: m.Context = .{ .allocator = arena.allocator(), .source = "v [i]v[j]ab", .leaves = &.{ .{ "v[i]", "x" }, .{ "a", "weight" } } };
    const x: N = .{ .kind = "ArraySubscriptExpr", .stop = 5, .children = &.{ ref("v"), ref("i") } };
    const y: N = .{ .kind = "ArraySubscriptExpr", .start = 5, .stop = 9, .children = &.{ ref("v"), ref("j") } };
    const weight: N = .{ .kind = "DeclRefExpr", .name = "a", .start = 9, .stop = 10 };
    const other: N = .{ .kind = "DeclRefExpr", .name = "b", .start = 10, .stop = 11 };
    try expect("(op.mul weight x)", try ctx.expr(bin("*", &.{ weight, x })));
    try rejects(error.UnknownLeaf, ctx.expr(y));
    try rejects(error.UnknownLeaf, ctx.expr(other));
    ctx.leaves = &.{};
    try rejects(error.UnknownLeaf, ctx.expr(x));
    ctx.leaves = &.{ .{ "a", "w" }, .{ "a", "a" } };
    try rejects(error.DuplicateLeaf, ctx.expr(weight));
}

test "multi-arg qualified calls, unary/ternary/cmp, C casts, literals, and return/switch rules" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const src = "metal::precise::rsqrt metal::fast::rsqrt metal::fma fmax 0.0f 1.0f";
    const ctx: m.Context = .{
        .allocator = alloc,
        .source = src,
        .alg_type = "OpAlg α",
        .spellings = &.{ .{ "0.0f", "op.zero" }, .{ "1", "op.one" } },
        .casts = &.{.{ "float", "toF32" }},
        .calls = &.{
            .{ .name = "metal::precise::rsqrt", .arity = 1, .field = "preciseRsqrt", .qualified = true },
            .{ .name = "metal::fma", .arity = 3, .field = "fma" },
            .{ .name = "fmax", .arity = 2, .field = "fmax" },
            .{ .name = "pass", .arity = 1, .field = "" },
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
    try rejects(error.UnsupportedCall, ctx.expr(.{ .kind = "CallExpr", .children = &.{ rsqrt_fast, a } }));
    // Unqualified profile entry `rsqrt` must fail closed against both precise and fast namespaced calls.
    const unqual_ctx: m.Context = .{
        .allocator = alloc,
        .source = src,
        .calls = &.{.{ .name = "rsqrt", .arity = 1, .field = "rsqrt" }},
    };
    try rejects(error.QualifiedCalleeMismatch, unqual_ctx.expr(.{ .kind = "CallExpr", .children = &.{ rsqrt_ok, a } }));
    try rejects(error.QualifiedCalleeMismatch, unqual_ctx.expr(.{ .kind = "CallExpr", .children = &.{ rsqrt_fast, a } }));
    try expect("(op.fma a b op.zero)", try ctx.expr(.{ .kind = "CallExpr", .children = &.{ fma_ref, a, b, flit } }));
    try expect("(op.fmax a op.one)", try ctx.expr(.{ .kind = "CallExpr", .children = &.{ fmax_ref, a, one } }));
    try expect("a", try ctx.expr(.{ .kind = "CallExpr", .children = &.{ ref("pass"), a } }));
    try rejects(error.UnsupportedNode, ctx.expr(flit_bad));
    try expect("(op.neg a)", try ctx.expr(.{ .kind = "UnaryOperator", .op = "-", .children = &.{a} }));
    try expect("(op.not a)", try ctx.expr(.{ .kind = "UnaryOperator", .op = "!", .children = &.{a} }));
    try expect("(op.bitNot a)", try ctx.expr(.{ .kind = "UnaryOperator", .op = "~", .children = &.{a} }));
    try rejects(error.UnsupportedOperator, ctx.expr(.{ .kind = "UnaryOperator", .op = "*", .children = &.{a} }));
    try expect("(op.select (op.lt a b) a b)", try ctx.expr(.{ .kind = "ConditionalOperator", .children = &.{ bin("<", &.{ a, b }), a, b } }));
    try rejects(error.Arity, ctx.expr(.{ .kind = "ConditionalOperator", .children = &.{ a, b } }));
    try expect("(op.or_ (op.and_ (op.eq a b) (op.ne a b)) (op.ge a b))", try ctx.expr(bin("||", &.{ bin("&&", &.{ bin("==", &.{ a, b }), bin("!=", &.{ a, b }) }), bin(">=", &.{ a, b }) })));
    try expect("(op.and_ (op.le a b) (op.gt a b))", try ctx.expr(bin("&&", &.{ bin("<=", &.{ a, b }), bin(">", &.{ a, b }) })));

    const ret0: N = .{ .kind = "ReturnStmt", .children = &.{.{ .kind = "CallExpr", .start = 0, .stop = 21, .children = &.{ rsqrt_ok, a } }} };
    const ret1: N = .{ .kind = "ReturnStmt", .children = &.{.{ .kind = "UnaryOperator", .op = "-", .start = 0, .stop = 1, .children = &.{a} }} };
    const sw: N = .{ .kind = "SwitchStmt", .children = &.{
        .{ .kind = "CaseStmt", .children = &.{ .{ .kind = "ConstantExpr", .value = "0" }, ret0 } },
        .{ .kind = "CaseStmt", .children = &.{ .{ .kind = "ImplicitCastExpr", .children = &.{one} }, ret1 } },
    } };
    var r0: m.Rule = .{ .op = "return", .name = "caseZero", .args = "a", .case_label = "0" };
    const r1: m.Rule = .{ .op = "return", .name = "caseOne", .args = "a", .case_label = "1" };
    const r_plain: m.Rule = .{ .op = "return", .name = "directRet", .args = "a" };
    var out = std.Io.Writer.Allocating.init(alloc);
    try ctx.terms(&out.writer, sw, &.{ r0, r1 });
    try ctx.terms(&out.writer, ret1, &.{r_plain});
    try expect(
        \\def caseZero (op : OpAlg α) (a : α) := (op.preciseRsqrt a)
        \\def caseOne (op : OpAlg α) (a : α) := (op.neg a)
        \\def directRet (op : OpAlg α) (a : α) := (op.neg a)
        \\
    , out.written());
    r0.case_label = "9";
    try rejects(error.SiteCount, ctx.terms(&out.writer, sw, &.{r0}));
}

test "typed shift/mod/div, bitwise ops, template unwrapping, compound -= /=, and if_cond soundness" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const src = "bits==4 bits==2 a b";
    const ctx: m.Context = .{
        .allocator = alloc,
        .source = src,
        .alg_type = "BitAlg α",
        .spellings = &.{.{ "1", "op.one" }},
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
    try rejects(error.AmbiguousOperandType, ctx.expr(.{ .kind = "BinaryOperator", .op = ">>", .ty = "float", .children = &.{ fa, fb } }));
    try rejects(error.AmbiguousOperandType, ctx.expr(bin(">>", &.{ a, b })));

    try expect("(op.mod_u a b)", try ctx.expr(.{ .kind = "BinaryOperator", .op = "%", .ty = "uint", .children = &.{ ua, ub } }));
    try expect("(op.mod_s a b)", try ctx.expr(.{ .kind = "BinaryOperator", .op = "%", .ty = "int", .children = &.{ sa, sb } }));
    try rejects(error.MixedOperandTypes, ctx.expr(.{ .kind = "BinaryOperator", .op = "%", .ty = "uint", .children = &.{ ua, sb } }));
    try rejects(error.AmbiguousOperandType, ctx.expr(.{ .kind = "BinaryOperator", .op = "%", .ty = "float", .children = &.{ fa, fb } }));

    try expect("(op.div a b)", try ctx.expr(.{ .kind = "BinaryOperator", .op = "/", .ty = "float", .children = &.{ fa, fb } }));
    try expect("(op.div_u a b)", try ctx.expr(.{ .kind = "BinaryOperator", .op = "/", .ty = "uint", .children = &.{ ua, ub } }));
    try expect("(op.div_s a b)", try ctx.expr(.{ .kind = "BinaryOperator", .op = "/", .ty = "int", .children = &.{ sa, sb } }));
    try rejects(error.MixedOperandTypes, ctx.expr(.{ .kind = "BinaryOperator", .op = "/", .ty = "float", .children = &.{ fa, sb } }));
    try rejects(error.AmbiguousOperandType, ctx.expr(bin("/", &.{ a, b })));

    const cond4: N = .{ .kind = "BinaryOperator", .op = "==", .start = 0, .stop = 7 };
    const cond2: N = .{ .kind = "BinaryOperator", .op = "==", .start = 8, .stop = 15 };
    const sub_assign: N = .{ .kind = "CompoundAssignOperator", .op = "-=", .ty = "float", .start = 16, .stop = 19, .children = &.{ fa, fb } };
    const div_assign: N = .{ .kind = "CompoundAssignOperator", .op = "/=", .ty = "uint", .start = 16, .stop = 19, .children = &.{ ua, ub } };
    const else_assign: N = .{ .kind = "BinaryOperator", .op = "=", .ty = "float", .start = 16, .stop = 19, .children = &.{ fa, fb } };
    const runtime_branch: N = .{ .kind = "IfStmt", .is_constexpr = false, .children = &.{ cond2, div_assign, else_assign } };
    const constexpr_branch: N = .{ .kind = "IfStmt", .is_constexpr = true, .children = &.{ cond4, sub_assign, runtime_branch } };

    // Runtime `if` without an explicit path must fail closed.
    var out = std.Io.Writer.Allocating.init(alloc);
    try rejects(error.RuntimeIfRequiresPath, ctx.terms(&out.writer, constexpr_branch, &.{
        .{ .lhs = "a", .op = "/=", .name = "q2Step", .args = "a b", .if_cond = "bits==2" },
    }));
    try rejects(error.RuntimeIfRequiresPath, ctx.terms(&out.writer, constexpr_branch, &.{
        .{ .lhs = "a", .op = "/=", .name = "q2Step", .args = "a b", .if_cond = "bits==2", .path = "" },
    }));

    // Compile-time `if constexpr` needs no path; runtime `if` with explicit path tags both def & site.
    recorded = 0;
    const rules = [_]m.Rule{
        .{ .lhs = "a", .op = "-=", .name = "q4Step", .args = "a b", .if_cond = "bits==4" },
        .{ .lhs = "a", .op = "/=", .name = "q2Step", .args = "a b", .if_cond = "bits==2", .path = "bits2" },
        .{ .lhs = "a", .op = "=", .name = "fallbackStep", .args = "b", .if_cond = "bits==2", .if_else = true, .path = "other" },
    };
    try ctx.terms(&out.writer, constexpr_branch, &rules);
    try expect(
        \\def q4Step (op : BitAlg α) (a b : α) := (op.sub a b)
        \\def q2Step_bits2 (op : BitAlg α) (a b : α) := (op.div_u a b)
        \\def fallbackStep_other (op : BitAlg α) (b : α) := b
        \\
    , out.written());
    try std.testing.expectEqual(@as(usize, 7), recorded);

    const missing_else: m.Rule = .{ .lhs = "a", .op = "=", .name = "noElse", .args = "b", .if_cond = "bits==9", .if_else = true };
    try rejects(error.SiteCount, ctx.terms(&out.writer, constexpr_branch, &.{missing_else}));
    const no_else_if: N = .{ .kind = "IfStmt", .is_constexpr = true, .children = &.{ cond4, sub_assign } };
    const missing_else2: m.Rule = .{ .lhs = "a", .op = "=", .name = "noElse", .args = "b", .if_cond = "bits==4", .if_else = true };
    try rejects(error.SiteCount, ctx.terms(&out.writer, no_else_if, &.{missing_else2}));

    // Dependent-template compound assignments lower as CXXOperatorCallExpr when an overloaded
    // operator+= is in scope (e.g. MLX complex.h alongside rms_single_row).
    const cxx_op_add: N = .{ .kind = "UnresolvedLookupExpr", .name = "operator+=" };
    const cxx_op_mul: N = .{ .kind = "UnresolvedLookupExpr", .name = "operator*" };
    const cxx_op_other: N = .{ .kind = "UnresolvedLookupExpr", .name = "operator-=" };
    const cxx_unary: N = .{ .kind = "CXXOperatorCallExpr", .children = &.{ cxx_op_other, fa } };
    const cxx_wrong_op: N = .{ .kind = "CXXOperatorCallExpr", .start = 16, .stop = 19, .children = &.{ cxx_op_other, fa, fb } };
    const cxx_wrong_lhs: N = .{ .kind = "CXXOperatorCallExpr", .start = 16, .stop = 19, .children = &.{ cxx_op_add, fb, fa } };
    const cxx_mul_rhs: N = .{ .kind = "CXXOperatorCallExpr", .children = &.{ cxx_op_mul, fb, fb } };
    const cxx_add_assign: N = .{ .kind = "CXXOperatorCallExpr", .start = 16, .stop = 19, .children = &.{ cxx_op_add, fa, cxx_mul_rhs } };
    const cxx_block: N = .{ .kind = "CompoundStmt", .children = &.{ cxx_unary, cxx_wrong_op, cxx_wrong_lhs, cxx_add_assign } };
    var cxx_out = std.Io.Writer.Allocating.init(alloc);
    try ctx.terms(&cxx_out.writer, cxx_block, &.{
        .{ .lhs = "a", .op = "+=", .name = "accStep", .args = "a b" },
    });
    try expect("def accStep (op : BitAlg α) (a b : α) := (op.add a (op.mul b b))\n", cxx_out.written());
}
