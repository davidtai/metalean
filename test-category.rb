require_relative 'category'

abort 'extension' unless MetaLean::EXTENSION == '.metal'
{
  'IfStmt'=>'branch', 'DoStmt'=>'loop', 'ArraySubscriptExpr'=>'bounds',
  'InitListExpr'=>'initialization', 'LambdaExpr'=>'closure', 'CompoundAssignOperator'=>'arithmetic',
  'ImplicitCastExpr'=>'cast', 'MetalAsTypeCastExpr'=>'cast', 'CallExpr'=>'call',
  'CXXOperatorCallExpr'=>'call', 'ReturnStmt'=>'control', 'VarDecl'=>nil, 'FutureNode'=>'unknown'
}.each do |kind, expected|
  abort kind unless MetaLean.category(kind, nil) == expected
end
{'='=>'assignment','&&'=>'predicate','+'=>'arithmetic'}.each do |op, expected|
  abort op unless MetaLean.category('BinaryOperator', op) == expected
end
abort 'as_type' unless MetaLean.classify('CallExpr', nil, 'as_type<float>(x)') == 'cast'
abort 'metal::as_type' unless MetaLean.classify('CallExpr', nil, 'metal::as_type<uint>(v)') == 'cast'
abort 'static_cast' unless MetaLean.classify('CallExpr', nil, 'static_cast<float>(x)') == 'cast'
abort 'reinterpret_cast' unless MetaLean.classify('CallExpr', nil, 'reinterpret_cast<device float*>(p)') == 'cast'
abort 'const_cast' unless MetaLean.classify('CallExpr', nil, 'const_cast<float*>(p)') == 'cast'
abort 'bit_cast' unless MetaLean.classify('CallExpr', nil, 'bit_cast<uint>(x)') == 'cast'
abort 'zig @as must not be cast' unless MetaLean.classify('CallExpr', nil, '@as(u32, x)') == 'call'
abort 'zig @truncate must not be cast' unless MetaLean.classify('CallExpr', nil, '@truncate(x)') == 'call'
abort 'plain call' unless MetaLean.classify('CallExpr', nil, 'rsqrt(x)') == 'call'
abort 'non-call' unless MetaLean.classify('BinaryOperator', '*', 'x * y') == 'arithmetic'
