require_relative 'category'
{
  'IfStmt'=>'branch', 'DoStmt'=>'loop', 'ArraySubscriptExpr'=>'bounds',
  'InitListExpr'=>'initialization', 'LambdaExpr'=>'closure', 'CompoundAssignOperator'=>'arithmetic',
  'ImplicitCastExpr'=>nil, 'MetalAsTypeCastExpr'=>'cast', 'CallExpr'=>'call',
  'CXXOperatorCallExpr'=>'call', 'ReturnStmt'=>'control', 'VarDecl'=>nil, 'FutureNode'=>'unknown'
}.each do |kind, expected|
  abort kind unless MetaLean.category(kind, nil) == expected
end
{'='=>'assignment','&&'=>'predicate','+'=>'arithmetic'}.each do |op, expected|
  abort op unless MetaLean.category('BinaryOperator', op) == expected
end
require_relative 'quicksilver'
abort unless MetaLean.source_path('demo.metal').end_with?(MetaLean::EXTENSION)
abort unless MetaLean.classify('CallExpr', nil, 'checkedCast(x)') == 'cast'
