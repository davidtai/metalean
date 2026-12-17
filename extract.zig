const std = @import("std");
const metalean = @import("root.zig");
const Node = metalean.Node;
const S = []const u8;

const Pair = struct { from: S, to: S };
const CastSpec = struct { ty: S, field: S };
const RoundNearestEven = struct { var_name: S, input: S, name: S };
const DistanceSpec = struct { accumulator: S, callee: S, name: S };
const DeclSpec = struct {
    name: S,
    leaves: ?[]const Pair = null,
    spellings: ?[]const Pair = null,
    casts: ?[]const CastSpec = null,
    calls: ?[]const metalean.Call = null,
    rules: []const metalean.Rule = &.{},
    numbers: ?S = null,
    round_nearest_even: ?RoundNearestEven = null,
    distances: ?DistanceSpec = null,

    fn modeled(d: DeclSpec) bool {
        return d.rules.len != 0 or d.numbers != null or d.round_nearest_even != null or d.distances != null;
    }
};
const Spec = struct {
    lean_output: S = "Metal.lean",
    sites_output: ?S = null,
    spans_output: ?S = null,
    header: S = "",
    footer: S = "",
    alg_type: S = "Arithmetic α",
    spellings: []const Pair = &.{},
    casts: []const CastSpec = &.{},
    calls: []const metalean.Call = &.{},
    declarations: []const DeclSpec,
};

fn eq(x: S, y: S) bool {
    return std.mem.eql(u8, x, y);
}

var mem: std.mem.Allocator = undefined;
var io: std.Io = undefined;
var sites: std.Io.Writer.Allocating = undefined;
var spans: std.Io.Writer.Allocating = undefined;
var unit: S = undefined;
var record_sites: bool = false;

fn fmt(comptime f: S, args: anytype) S {
    return std.fmt.allocPrint(mem, f, args) catch @panic("allocation");
}
fn read(path: S) !S {
    return std.Io.Dir.cwd().readFileAlloc(io, path, mem, .limited(128 * 1024 * 1024));
}
fn save(path: S, bytes: S) !void {
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = bytes });
}
fn record(start: usize, stop: usize, name: S) void {
    sites.writer.print("{s}\t{d}\t{d}\t{s}\n", .{ std.fs.path.basename(unit), start, stop, name }) catch @panic("site output");
}
fn toPairs(items: []const Pair) ![][2]S {
    const out = try mem.alloc([2]S, items.len);
    for (items, 0..) |p, i| out[i] = .{ p.from, p.to };
    return out;
}
fn toCasts(items: []const CastSpec) ![][2]S {
    const out = try mem.alloc([2]S, items.len);
    for (items, 0..) |c, i| out[i] = .{ c.ty, c.field };
    return out;
}
fn lowerRound(ctx: *const metalean.Context, out: *std.Io.Writer, n: *const Node, r: RoundNearestEven) !void {
    var rounded: ?*const Node = null;
    try n.findVar(r.var_name, &rounded);
    const decl = rounded orelse return ctx.unverified(n.*);
    if (decl.children.len == 0) return error.Arity;
    const init = &decl.children[decl.children.len - 1];
    const rounding = try init.strip();
    if (record_sites) record(rounding.start, rounding.stop, r.name);
    const shift = try rounding.sides(">>");
    const plus = try shift[0].sides("+");
    const bias = try plus[0].sides("+");
    const mask = try plus[1].sides("&");
    const retained = try mask[0].sides(">>");
    const bits = try shift[1].int();
    if (bits >= 32 or !eq((try bias[0].strip()).name, r.input) or !eq((try retained[0].strip()).name, r.input) or bits != try retained[1].int() or try mask[1].int() != 1) return error.InvalidRounding;
    const divisor = @as(u32, 1) << @intCast(bits);
    try out.print("def {s} (x : Nat) := (x + {d} + x / {d} % 2) / {d}\n", .{ r.name, try bias[1].int(), divisor, divisor });
    try ctx.accounting.?.markTree(mem, rounded.?);
}
fn lowerCore(ctx: metalean.Context, acc: *metalean.Accounting, out: *std.Io.Writer, decl: DeclSpec, n: *const Node) !void {
    if (decl.round_nearest_even) |r| try lowerRound(&ctx, out, n, r);
    if (decl.numbers) |name| {
        const list = try n.only();
        if (record_sites) record(list.start, list.stop, name);
        try list.emitNumbers(out, name);
        try acc.markTree(mem, n);
    }
    if (decl.rules.len != 0) try ctx.terms(out, n.*, decl.rules);
    if (decl.distances) |d| {
        try out.print("def {s} : List Nat := [", .{d.name});
        var count: usize = 0;
        for (n.children, 0..) |_, i| try ctx.distances(&n.children[i], d.accumulator, d.callee, out, &count);
        try out.writeAll("]\n");
    }
    try metalean.verifyAccounted(acc, ctx.failure, n);
}
fn lowerDecl(out: *std.Io.Writer, source: S, spec: Spec, decl: DeclSpec, n: *const Node) !void {
    if (!decl.modeled()) return error.UnmodeledDeclaration;
    if (spec.spans_output != null) try spans.writer.writeAll(try n.text(source));
    const leaves = try toPairs(decl.leaves orelse &.{});
    const spellings = try toPairs(decl.spellings orelse spec.spellings);
    const casts = try toCasts(decl.casts orelse spec.casts);
    var acc: metalean.Accounting = .{};
    var failure: metalean.Failure = .{};
    const ctx: metalean.Context = .{
        .allocator = mem,
        .source = source,
        .leaves = leaves,
        .spellings = spellings,
        .casts = casts,
        .calls = decl.calls orelse spec.calls,
        .alg_type = spec.alg_type,
        .record = if (record_sites) record else null,
        .accounting = &acc,
        .failure = &failure,
        .verify = false,
    };
    lowerCore(ctx, &acc, out, decl, n) catch |err| {
        if (failure.kind.len != 0) std.debug.print("unverified({s}, {d})\n", .{ failure.kind, failure.line });
        return err;
    };
}

pub fn main(init: std.process.Init) !void {
    mem = init.arena.allocator();
    io = init.io;
    const args = try init.minimal.args.toSlice(mem);
    if (args.len < 5 or (args.len - 3) % 2 != 0) return error.ExpectedSpecOutputAndSourcePairs;
    const spec = try std.json.parseFromSliceLeaky(Spec, mem, try read(args[1]), .{});
    for (spec.casts) |c| if (c.field.len == 0) {
        std.debug.print("cast rule for '{s}' has an empty field\n", .{c.ty});
        return error.EmptyRuleField;
    };
    for (spec.calls) |c| if (c.field.len == 0) {
        std.debug.print("call rule for '{s}' has an empty field\n", .{c.name});
        return error.EmptyRuleField;
    };
    const out_dir = args[2];
    record_sites = spec.sites_output != null;
    spans = std.Io.Writer.Allocating.init(mem);
    sites = std.Io.Writer.Allocating.init(mem);
    var decl_map: std.StringHashMapUnmanaged(DeclSpec) = .empty;
    for (spec.declarations) |decl| {
        for (decl.casts orelse &.{}) |c| if (c.field.len == 0) {
            std.debug.print("cast rule for '{s}' has an empty field\n", .{c.ty});
            return error.EmptyRuleField;
        };
        for (decl.calls orelse &.{}) |c| if (c.field.len == 0) {
            std.debug.print("call rule for '{s}' has an empty field\n", .{c.name});
            return error.EmptyRuleField;
        };
        const entry = try decl_map.getOrPut(mem, decl.name);
        if (entry.found_existing) return error.DuplicateDeclarationSpec;
        entry.value_ptr.* = decl;
    }
    var lean = std.Io.Writer.Allocating.init(mem);
    try lean.writer.writeAll(spec.header);
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var i: usize = 3;
    while (i < args.len) : (i += 2) {
        unit = args[i];
        const source = try read(unit);
        var rows = std.mem.tokenizeScalar(u8, try read(args[i + 1]), 10);
        while (rows.next()) |row| {
            const root = try metalean.parse(mem, row, source);
            const decl = decl_map.get(root.name) orelse {
                std.debug.print("unknown declaration {s}\n", .{root.name});
                return error.UnknownDeclaration;
            };
            if ((try seen.getOrPut(mem, root.name)).found_existing) {
                std.debug.print("ambiguous declaration {s}\n", .{root.name});
                return error.AmbiguousDeclaration;
            }
            lowerDecl(&lean.writer, source, spec, decl, &root) catch |err| {
                std.debug.print("{s}: {s}\n", .{ root.name, @errorName(err) });
                return err;
            };
        }
    }
    if (seen.count() != spec.declarations.len) {
        std.debug.print("expected {d} declarations, got {d}\n", .{ spec.declarations.len, seen.count() });
        return error.MissingDeclaration;
    }
    try lean.writer.writeAll(spec.footer);
    try save(fmt("{s}/{s}", .{ out_dir, spec.lean_output }), lean.written());
    if (spec.sites_output) |name| try save(fmt("{s}/{s}", .{ out_dir, name }), sites.written());
    if (spec.spans_output) |name| try save(fmt("{s}/{s}", .{ out_dir, name }), spans.written());
}
