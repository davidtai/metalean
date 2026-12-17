# MetaLean

MetaLean is a generic Metal AST frontend that runs Apple's Metal Clang
compiler, normalizes Clang JSON ASTs, classifies AST nodes, mutates source
fixtures, and lowers grouped arithmetic, Boolean expressions, numeric tables,
rounding expressions, and reduction distances into Lean 4 terms driven by a
consumer-supplied JSON specification.

## Components

- `root.zig`: generic Clang-JSON AST library (`parse`, `Node`, `predicate`,
  `arithmetic`, `Call`, `Rule`, `Context`).
- `extract.zig`: generic JSON-spec-driven CLI extractor
  (`extract <spec.json> <out_dir> <source1> <dump1> [<source2> <dump2> ...]`).
- `dump.sh`: runs `xcrun -sdk macosx metal -fsyntax-only -Xclang -ast-dump=json`
  and applies `normalize.jq`, `select.jq` (`--select`, `--templates-only`),
  `kernels.jq` (`--kernels`), a custom `--filter`, or `inventory.jq`
  (`--inventory`), with optional `-I` include directories, `--include-prefix`
  local header path prefixes for `--kernels` discovery, `--prelude` header
  prepending, `--instantiate` concrete template instantiations, `--std`,
  `--prefix`, `--file`, and `--base`.
- `normalize.jq`, `select.jq`, `inventory.jq`, `kernels.jq`: generic Clang-JSON
  filters.
- `category.rb`: defines `MetaLean::EXTENSION` (`'.metal'`),
  `MetaLean.category(kind, op)`, and `MetaLean.classify(kind, op, text)`
  (refining Metal/C++ cast calls such as `as_type`, `static_cast`,
  `reinterpret_cast`, `const_cast`, and `bit_cast` to `'cast'`).
- `mutate.sh`: literal substring source mutator that fails if the target site
  is missing.

## Generic CLI workflow

1. Dump normalized Clang JSON for declarations listed in a consumer manifest:
   `bash dump.sh --std 3.2 --select targets.json kernel.metal > dump.json`
2. Compile `extract.zig` once (`zig build-exe extract.zig -O Debug -femit-bin=metalean-extract`)
   or invoke `zig run extract.zig -- targets.json out_dir kernel.metal dump.json`.

Consumers keep their own target manifests, contracts, mutation lists, and
fixtures outside MetaLean.

## Inventory & classification

Run `bash dump.sh --inventory --std 3.2 --file kernel.metal kernel.metal` to
emit tab-separated source-node spans. Require `category.rb` to classify rows
with `MetaLean.category(kind, op)` or `MetaLean.classify(kind, op, text)`.

## Tests & coverage

Run `zig test tests.zig`, `ruby coverage.rb`, `bash test-filters.sh`, and
`ruby test-category.rb` with Zig 0.17.1, Ruby, and `jq`. `coverage.rb`
requires at least 95% emitted Debug line coverage across `root.zig` and
`extract.zig`.

## Quickpack integration

Install with `qpk add github:davidtai/metalean@<commit>` and run declared
scripts (`test`, `coverage`, `extract`, `dump`, `mutate`).
