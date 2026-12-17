// Preserve operand order in a Lean algebra with fields add/sub/mul/div.
// The adapter controls conversion of leaves, calls and typed casts.
const std = @import("std");
pub fn arithmetic(allocator: std.mem.Allocator, node: anytype, comptime lower: anytype) ![]const u8 {
    const special = std.mem.eql(u8, node.kind, "CXXOperatorCallExpr");
    if (!special and !std.mem.eql(u8, node.kind, "BinaryOperator")) return error.UnsupportedNode;
    const start: usize = @intFromBool(special);
    if (node.children.len != start + 2) return error.Arity;
    const args = node.children[start..];
    const sym = if (special) node.children[0].name else node.op;
    const field = try operator(sym);
    return std.fmt.allocPrint(allocator, "(op.{s} {s} {s})", .{ field, lower(args[0]), lower(args[1]) });
}

fn operator(sym: S) !S {
    for ([_][3][]const u8{ .{ "+", "operator+", "add" }, .{ "-", "operator-", "sub" }, .{ "*", "operator*", "mul" }, .{ "/", "operator/", "div" } }) |p| {
        if (std.mem.eql(u8, sym, p[0]) or std.mem.eql(u8, sym, p[1]))
            return p[2];
    }
    return error.UnsupportedOperator;
}

const TypeClass = enum { float, unsigned_int, signed_int, unknown };

fn classifyType(raw: S) TypeClass {
    var t = std.mem.trim(u8, raw, " \t");
    while (true) {
        const prev = t;
        for ([_]S{ "const ", "volatile ", "device ", "thread ", "constant ", "threadgroup " }) |q| {
            if (std.mem.startsWith(u8, t, q)) t = std.mem.trimStart(u8, t[q.len..], " \t");
        }
        if (t.len == prev.len) break;
    }
    for ([_]S{ "float", "half", "bfloat", "bfloat16_t", "double", "float2", "float4", "half2", "half4", "bfloat2", "bfloat4" }) |f| {
        if (eq(t, f)) return .float;
    }
    for ([_]S{ "uint", "unsigned int", "unsigned short", "unsigned char", "unsigned long", "ushort", "uchar", "ulong", "size_t", "uint8_t", "uint16_t", "uint32_t", "uint64_t" }) |u| {
        if (eq(t, u)) return .unsigned_int;
    }
    for ([_]S{ "int", "short", "char", "long", "ptrdiff_t", "int8_t", "int16_t", "int32_t", "int64_t" }) |i| {
        if (eq(t, i)) return .signed_int;
    }
    return .unknown;
}

fn typedBinaryOperator(sym: S, res_ty: S, lhs_ty: S, rhs_ty: S) !S {
    const res_cls = classifyType(if (res_ty.len != 0) res_ty else lhs_ty);
    const lhs_cls = if (lhs_ty.len != 0) classifyType(lhs_ty) else res_cls;
    const rhs_cls = if (rhs_ty.len != 0) classifyType(rhs_ty) else res_cls;
    if (eq(sym, ">>")) {
        return switch (lhs_cls) {
            .unsigned_int => "shr_u",
            .signed_int => "shr_s",
            .float, .unknown => error.AmbiguousOperandType,
        };
    }
    if (eq(sym, "%")) {
        if (lhs_cls != rhs_cls) return error.MixedOperandTypes;
        return switch (res_cls) {
            .unsigned_int => "mod_u",
            .signed_int => "mod_s",
            .float, .unknown => error.AmbiguousOperandType,
        };
    }
    if (eq(sym, "/") or eq(sym, "operator/")) {
        if (lhs_cls != rhs_cls) return error.MixedOperandTypes;
        return switch (res_cls) {
            .float => "div",
            .unsigned_int => "div_u",
            .signed_int => "div_s",
            .unknown => error.AmbiguousOperandType,
        };
    }
    return exprOperator(sym);
}

fn exprOperator(sym: S) !S {
    for ([_][2][]const u8{
        .{ "==", "eq" }, .{ "!=", "ne" }, .{ "<", "lt" }, .{ "<=", "le" },
        .{ ">", "gt" }, .{ ">=", "ge" }, .{ "&&", "and_" }, .{ "||", "or_" },
        .{ "&", "bitAnd" }, .{ "|", "bitOr" }, .{ "^", "bitXor" }, .{ "<<", "shl" },
    }) |p| {
        if (std.mem.eql(u8, sym, p[0])) return p[1];
    }
    return operator(sym);
}

const S = []const u8;
const Allocator = std.mem.Allocator;
fn eq(a: S, b: S) bool {
    return std.mem.eql(u8, a, b);
}

fn transparent(kind: S) bool {
    return eq(kind, "ParenExpr") or eq(kind, "SubstNonTypeTemplateParmExpr") or eq(kind, "ConstantExpr");
}

fn container(kind: S) bool {
    return eq(kind, "CompoundStmt") or eq(kind, "DeclStmt");
}

fn control(kind: S) bool {
    for ([_]S{ "IfStmt", "SwitchStmt", "CaseStmt", "DefaultStmt", "ForStmt", "WhileStmt", "DoStmt" }) |k| {
        if (eq(kind, k)) return true;
    }
    return false;
}

fn ignored(kind: S) bool {
    if (eq(kind, "ParmVarDecl") or eq(kind, "TemplateArgument") or eq(kind, "NullStmt")) return true;
    if (std.mem.endsWith(u8, kind, "Attr") or std.mem.endsWith(u8, kind, "Comment")) return true;
    return false;
}

fn compoundBase(op: S) ?S {
    if (op.len < 2 or op[op.len - 1] != '=') return null;
    const base = op[0 .. op.len - 1];
    for ([_]S{ "+", "-", "*", "/", "%", "<<", ">>", "&", "|", "^" }) |b| {
        if (eq(base, b)) return b;
    }
    return null;
}

pub const Node = struct {
    kind: S,
    op: S = "",
    name: S = "",
    ty: S = "",
    value: S = "",
    cast: S = "",
    is_constexpr: bool = false,
    start: usize = 0,
    stop: usize = 0,
    line: usize = 0,
    children: []const Node = &.{},

    pub fn is(n: Node, k: S) bool {
        return eq(n.kind, k);
    }

    pub fn text(n: Node, source: S) !S {
        if (n.stop <= n.start or n.stop > source.len) return error.InvalidSpan;
        return source[n.start..n.stop];
    }

    pub fn only(n: Node) !Node {
        if (n.children.len != 1) return error.Arity;
        return n.children[0];
    }

    pub fn strip(n: Node) !Node {
        var a = n;
        while (transparent(a.kind)) a = try a.only();
        return a;
    }

    pub fn sides(n: Node, op: S) ![]const Node {
        const a = try n.strip();
        if (!a.is("BinaryOperator") or !eq(a.op, op) or a.children.len != 2) return error.InvalidBinary;
        return a.children;
    }

    pub fn int(n: Node) !u32 {
        const a = try n.strip();
        if (!a.is("IntegerLiteral")) return error.ExpectedInteger;
        return std.fmt.parseInt(u32, a.value, 10);
    }

    pub fn findInit(n: Node, name: S, found: *?Node) !void {
        if (n.is("VarDecl") and eq(n.name, name)) {
            if (found.* != null) return error.DuplicateBinding;
            found.* = try n.only();
        }
        for (n.children) |c| try c.findInit(name, found);
    }

    pub fn findVar(n: *const Node, name: S, found: *?*const Node) !void {
        if (n.is("VarDecl") and eq(n.name, name)) {
            if (found.* != null) return error.DuplicateBinding;
            found.* = n;
        }
        for (n.children, 0..) |_, i| try (&n.children[i]).findVar(name, found);
    }

    pub fn emitNumbers(n: Node, out: *std.Io.Writer, name: S) !void {
        try out.print("def {s} : List Nat := [", .{name});
        for (n.children, 0..) |v, i| try out.print("{s}{d}", .{ if (i == 0) @as(S, "") else ", ", try v.int() });
        try out.writeAll("]\n");
    }
};

pub const Accounting = struct {
    consumed: std.AutoHashMapUnmanaged(usize, void) = .empty,

    pub fn mark(self: *Accounting, allocator: Allocator, n: *const Node) !void {
        _ = try self.consumed.getOrPut(allocator, @intFromPtr(n));
    }

    pub fn has(self: *const Accounting, n: *const Node) bool {
        return self.consumed.get(@intFromPtr(n)) != null;
    }

    pub fn markTree(self: *Accounting, allocator: Allocator, n: *const Node) !void {
        try self.mark(allocator, n);
        for (n.children, 0..) |_, i| try self.markTree(allocator, &n.children[i]);
    }
};

pub const Failure = struct { kind: S = "", line: usize = 0 };

fn findFresh(failure: ?*Failure, n: *const Node) error{UnverifiedNode} {
    if (failure) |f| {
        f.kind = n.kind;
        f.line = n.line;
    }
    return error.UnverifiedNode;
}

fn verifyNode(acc: *const Accounting, failure: ?*Failure, n: *const Node) anyerror!void {
    if (container(n.kind)) {
        for (n.children, 0..) |_, i| try verifyNode(acc, failure, &n.children[i]);
        return;
    }
    if (ignored(n.kind)) return;
    if (acc.has(n)) {
        if (control(n.kind)) for (n.children, 0..) |_, i| try verifyNode(acc, failure, &n.children[i]);
        return;
    }
    if (transparent(n.kind)) {
        for (n.children, 0..) |_, i| try verifyNode(acc, failure, &n.children[i]);
        return;
    }
    return findFresh(failure, n);
}

pub fn verifyAccounted(acc: *const Accounting, failure: ?*Failure, root: *const Node) !void {
    if (root.is("FunctionDecl") or root.is("CXXMethodDecl") or root.is("VarDecl")) {
        for (root.children, 0..) |_, i| try verifyNode(acc, failure, &root.children[i]);
        return;
    }
    try verifyNode(acc, failure, root);
}

pub fn parse(a: Allocator, row: S, source: S) !Node {
    const n = try std.json.parseFromSliceLeaky(Node, a, row, .{});
    _ = try n.text(source);
    if (n.kind.len == 0 or n.name.len == 0) return error.MissingDeclaration;
    return n;
}

pub fn predicate(a: Allocator, node: Node, comptime atom: anytype) !S {
    const n = try node.strip();
    if (n.is("UnaryOperator") and eq(n.op, "!"))
        return std.fmt.allocPrint(a, "(!{s})", .{try predicate(a, try n.only(), atom)});
    if (n.is("BinaryOperator") and (eq(n.op, "&&") or eq(n.op, "||"))) {
        const args = try n.sides(n.op);
        return std.fmt.allocPrint(a, "({s} {s} {s})", .{ try predicate(a, args[0], atom), n.op, try predicate(a, args[1], atom) });
    }
    return atom(n);
}

pub const Call = struct { name: S, arity: usize, field: S, qualified: bool = false };
pub const Rule = struct {
    lhs: S = "",
    op: S,
    name: S,
    args: S,
    count: usize = 1,
    case_label: ?S = null,
    if_cond: ?S = null,
    if_else: bool = false,
    path: ?S = null,
};

pub fn rule(lhs: S, op: S, name: S, args: S) Rule {
    return .{ .lhs = lhs, .op = op, .name = name, .args = args };
}

fn caseMatches(n: Node, label: S) bool {
    if ((n.is("ConstantExpr") or n.is("IntegerLiteral")) and eq(n.value, label)) return true;
    for (n.children) |c| if (caseMatches(c, label)) return true;
    return false;
}

pub const Context = struct {
    allocator: Allocator,
    source: S,
    leaves: []const [2]S = &.{},
    spellings: []const [2]S = &.{},
    casts: []const [2]S = &.{},
    calls: []const Call = &.{},
    alg_type: S = "Arithmetic α",
    record: ?*const fn (usize, usize, S) void = null,
    accounting: ?*Accounting = null,
    failure: ?*Failure = null,
    verify: bool = true,

    pub fn unverified(ctx: Context, n: Node) error{UnverifiedNode} {
        if (ctx.failure) |f| {
            f.kind = n.kind;
            f.line = n.line;
        }
        return error.UnverifiedNode;
    }

    pub fn mark(ctx: Context, n: *const Node) !void {
        if (ctx.accounting) |acc| try acc.mark(ctx.allocator, n);
    }

    fn compact(ctx: Context, n: Node) !S {
        const raw = try n.text(ctx.source);
        var out: std.ArrayList(u8) = .empty;
        for (raw) |ch| if (!std.ascii.isWhitespace(ch)) {
            try out.append(ctx.allocator, ch);
        };
        return out.items;
    }

    fn apply(ctx: Context, field: S, v: S) !S {
        return std.fmt.allocPrint(ctx.allocator, "(op.{s} {s})", .{ field, v });
    }

    fn leaf(ctx: Context, n: Node, base: S) !S {
        const spanned = n.stop > n.start and n.stop <= ctx.source.len;
        if (n.is("ArraySubscriptExpr") and !spanned) return ctx.unverified(n);
        const raw = if (spanned) try ctx.compact(n) else base;
        if (n.is("DeclRefExpr") and !eq(raw, n.name)) return ctx.unverified(n);
        if (n.is("ArraySubscriptExpr") and (!std.mem.startsWith(u8, raw, base) or raw.len <= base.len or raw[base.len] != '[')) return ctx.unverified(n);
        var found: ?S = null;
        for (ctx.leaves) |entry| {
            if (!eq(entry[0], raw)) continue;
            if (found != null) return error.DuplicateLeaf;
            found = entry[1];
        }
        return found orelse ctx.unverified(n);
    }

    pub fn expr(ctx: Context, node: Node) anyerror!S {
        const n = try node.strip();
        if (n.is("DeclRefExpr")) {
            if (n.name.len == 0) return ctx.unverified(n);
            return ctx.leaf(n, n.name);
        }
        if (n.is("ArraySubscriptExpr")) {
            if (n.children.len != 2) return error.Arity;
            const raw_base = try n.children[0].strip();
            const base = if (raw_base.is("ImplicitCastExpr") and (eq(raw_base.cast, "LValueToRValue") or eq(raw_base.cast, "ArrayToPointerDecay")))
                try (try raw_base.only()).strip()
            else
                raw_base;
            if (!base.is("DeclRefExpr") or base.name.len == 0) return ctx.unverified(n);
            return ctx.leaf(n, base.name);
        }
        if (n.is("MemberExpr") or n.is("MetalAsTypeCastExpr") or n.is("FloatingLiteral") or n.is("IntegerLiteral") or n.is("CXXBoolLiteralExpr")) {
            if (ctx.spellings.len != 0) {
                const raw = if (n.stop > n.start) try ctx.compact(n) else n.value;
                for (ctx.spellings) |p| if (eq(raw, p[0])) return p[1];
            }
            return ctx.unverified(n);
        }
        if (n.is("ImplicitCastExpr") or n.is("CStyleCastExpr") or n.is("CXXStaticCastExpr") or n.is("CXXFunctionalCastExpr") or n.is("CXXUnresolvedConstructExpr")) {
            for (ctx.casts) |p| {
                if (!eq(n.ty, p[0])) continue;
                if (p[1].len == 0) return ctx.unverified(n);
                return ctx.apply(p[1], try ctx.expr(try n.only()));
            }
            return ctx.unverified(n);
        }
        if (n.is("UnaryOperator")) {
            if (eq(n.op, "-")) return ctx.apply("neg", try ctx.expr(try n.only()));
            if (eq(n.op, "!")) return ctx.apply("not", try ctx.expr(try n.only()));
            if (eq(n.op, "~")) return ctx.apply("bitNot", try ctx.expr(try n.only()));
            return ctx.unverified(n);
        }
        if (n.is("ConditionalOperator")) {
            if (n.children.len != 3) return error.Arity;
            return std.fmt.allocPrint(ctx.allocator, "(op.select {s} {s} {s})", .{
                try ctx.expr(n.children[0]), try ctx.expr(n.children[1]), try ctx.expr(n.children[2]),
            });
        }
        if (n.is("CallExpr")) {
            if (n.children.len < 2) return error.Arity;
            const raw_callee = try n.children[0].strip();
            const callee_node = if (raw_callee.is("ImplicitCastExpr") and eq(raw_callee.cast, "FunctionToPointerDecay"))
                try (try raw_callee.only()).strip()
            else
                raw_callee;
            if (!callee_node.is("DeclRefExpr")) return ctx.unverified(n.children[0]);
            const callee = callee_node.name;
            const spelling = if (n.children[0].stop > n.children[0].start) try ctx.compact(n.children[0]) else callee;
            const is_namespaced = std.mem.indexOf(u8, spelling, "::") != null;
            for (ctx.calls) |p| {
                if (n.children.len - 1 != p.arity) continue;
                const rule_qualified = p.qualified or std.mem.indexOf(u8, p.name, "::") != null;
                if (rule_qualified) {
                    if (!eq(spelling, p.name)) continue;
                } else {
                    if (!eq(callee, p.name)) continue;
                    if (is_namespaced) {
                        std.debug.print("qualified callee '{s}' cannot match unqualified call entry '{s}'\n", .{ spelling, p.name });
                        return error.QualifiedCalleeMismatch;
                    }
                }
                if (p.field.len == 0) return ctx.unverified(n);
                var buf: std.ArrayList(u8) = .empty;
                try buf.appendSlice(ctx.allocator, "(op.");
                try buf.appendSlice(ctx.allocator, p.field);
                for (n.children[1..]) |arg| {
                    try buf.append(ctx.allocator, ' ');
                    try buf.appendSlice(ctx.allocator, try ctx.expr(arg));
                }
                try buf.append(ctx.allocator, ')');
                return buf.items;
            }
            return ctx.unverified(n);
        }
        if (n.is("BinaryOperator") or n.is("CXXOperatorCallExpr")) {
            const offset: usize = @intFromBool(n.is("CXXOperatorCallExpr"));
            if (n.children.len != offset + 2) return error.Arity;
            const symbol = if (offset == 1) (try n.children[0].strip()).name else n.op;
            const field = typedBinaryOperator(symbol, n.ty, n.children[offset].ty, n.children[offset + 1].ty) catch return ctx.unverified(n);
            return std.fmt.allocPrint(ctx.allocator, "(op.{s} {s} {s})", .{
                field, try ctx.expr(n.children[offset]), try ctx.expr(n.children[offset + 1]),
            });
        }
        return ctx.unverified(n);
    }

    const Result = struct { seen: usize = 0, term: ?S = null };
    fn visit(ctx: Context, n: *const Node, r: Rule, result: *Result) !void {
        if (r.case_label) |label| {
            if (n.is("SwitchStmt")) {
                if (n.children.len < 2) return error.Arity;
                try ctx.mark(n);
                // The switch discriminant is part of the unit and must lower/verify.
                _ = try ctx.expr(n.children[0]);
                try ctx.mark(&n.children[0]);
                for (n.children[1..], 1..) |_, i| try ctx.visit(&n.children[i], r, result);
                return;
            }
            if (n.is("CaseStmt") and n.children.len >= 2 and caseMatches(n.children[0], label)) {
                try ctx.mark(n);
                try ctx.mark(&n.children[0]);
                var inner_rule = r;
                inner_rule.case_label = null;
                for (n.children[1..], 1..) |_, i| try ctx.visit(&n.children[i], inner_rule, result);
                return;
            }
            if (n.is("DefaultStmt") and eq(label, "default")) {
                try ctx.mark(n);
                var inner_rule = r;
                inner_rule.case_label = null;
                for (n.children, 0..) |_, i| try ctx.visit(&n.children[i], inner_rule, result);
                return;
            }
            for (n.children, 0..) |_, i| try ctx.visit(&n.children[i], r, result);
            return;
        }
        if (r.if_cond) |cond| {
            if (n.is("IfStmt") and n.children.len >= 2 and eq(try ctx.compact(n.children[0]), cond)) {
                if (!n.is_constexpr) {
                    const p = r.path orelse return ctx.unverified(n.*);
                    if (p.len == 0) return ctx.unverified(n.*);
                }
                try ctx.mark(n);
                // The condition is part of the unit and must lower/verify.
                _ = try ctx.expr(n.children[0]);
                try ctx.mark(&n.children[0]);
                var inner_rule = r;
                inner_rule.if_cond = null;
                inner_rule.if_else = false;
                if (r.if_else) {
                    if (n.children.len >= 3) try ctx.visit(&n.children[2], inner_rule, result);
                } else {
                    try ctx.visit(&n.children[1], inner_rule, result);
                }
                return;
            }
            for (n.children, 0..) |_, i| try ctx.visit(&n.children[i], r, result);
            return;
        }
        for (n.children, 0..) |_, i| try ctx.visit(&n.children[i], r, result);
        const rhs: *const Node = if (eq(r.op, "return")) blk: {
            if (!n.is("ReturnStmt")) return;
            if (n.children.len != 1) return error.Arity;
            break :blk &n.children[0];
        } else if (eq(r.op, "init")) blk: {
            if (!n.is("VarDecl") or !eq(n.name, r.lhs)) return;
            if (n.children.len == 0) return error.Arity;
            break :blk &n.children[n.children.len - 1];
        } else blk: {
            if (!eq(n.op, r.op)) return;
            if (n.children.len != 2) return error.Arity;
            if (!eq(try ctx.compact(n.children[0]), r.lhs)) return;
            break :blk &n.children[1];
        };
        const inner = try rhs.strip();
        var term = try ctx.expr(rhs.*);
        const compound_field: ?S = if (compoundBase(r.op)) |base| try typedBinaryOperator(base, n.ty, n.children[0].ty, n.children[1].ty) else null;
        if (compound_field) |field| {
            term = try std.fmt.allocPrint(ctx.allocator, "(op.{s} {s} {s})", .{ field, try ctx.expr(n.children[0]), term });
        }
        if (result.term) |old| if (!eq(old, term)) return error.InconsistentSites;
        const site = if (compound_field != null) n else &inner;
        _ = try site.text(ctx.source);
        try ctx.mark(n);
        if (ctx.record) |record| {
            const site_name = if (r.path) |p| try std.fmt.allocPrint(ctx.allocator, "{s}[path={s}]", .{ r.name, p }) else r.name;
            record(site.start, site.stop, site_name);
        }
        result.term = term;
        result.seen += 1;
    }

    pub fn terms(ctx: Context, out: *std.Io.Writer, root: *const Node, rules: []const Rule) !void {
        var local: Accounting = .{};
        var c = ctx;
        if (c.accounting == null) c.accounting = &local;
        for (rules) |r| {
            if (r.op.len == 0 or r.count == 0) return error.InvalidRule;
            var result: Result = .{};
            var check_ctx = c;
            check_ctx.record = null;
            try check_ctx.visit(root, r, &result);
            if (result.seen != r.count) return error.SiteCount;
        }
        if (c.verify) try verifyAccounted(c.accounting.?, ctx.failure, root);
        for (rules) |r| {
            var result: Result = .{};
            try c.visit(root, r, &result);
            if (r.path) |p| {
                try out.print("def {s}_{s} (op : {s}) ({s} : α) := {s}\n", .{ r.name, p, ctx.alg_type, r.args, result.term.? });
            } else {
                try out.print("def {s} (op : {s}) ({s} : α) := {s}\n", .{ r.name, ctx.alg_type, r.args, result.term.? });
            }
        }
    }

    pub fn distances(ctx: Context, n: *const Node, accumulator: S, name: S, out: *std.Io.Writer, count: *usize) !void {
        if (control(n.kind)) return ctx.unverified(n.*);
        if (n.is("CompoundAssignOperator") and eq(n.op, "+=")) {
            if (n.children.len != 2) return error.Arity;
            const v = try n.children[1].strip();
            if (eq((try n.children[0].strip()).name, accumulator) and v.is("CallExpr")) {
                if (v.children.len != 3 or !eq((try v.children[0].strip()).name, name) or
                    !eq((try v.children[1].strip()).name, accumulator)) return error.InvalidReduction;
                try out.print("{s}{d}", .{ if (count.* == 0) @as(S, "") else ", ", try v.children[2].int() });
                count.* += 1;
                if (ctx.accounting) |acc| try acc.markTree(ctx.allocator, n);
                return;
            }
        }
        for (n.children, 0..) |_, i| try ctx.distances(&n.children[i], accumulator, name, out, count);
    }
};
