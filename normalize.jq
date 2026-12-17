# Preserve semantic nodes and byte spans. Omit pointer IDs and host paths.
def node:
  ($ARGS.named.base // 0) as $b |
  (.range.begin.expansionLoc // .range.begin) as $rb |
  (.range.end.expansionLoc // .range.end) as $re |
  ($rb.offset // 0) as $raw_start |
  (($re.offset // 0) + ($re.tokLen // 0)) as $raw_stop |
  {
    kind:(.kind//""), op:(.opcode//""), name:(.referencedDecl.name//.name//""),
    ty:(.type.qualType//""), value:(.value//""|tostring), cast:(.castKind//""),
    is_constexpr:(.isConstexpr//false),
    line:(.loc.line // .range.begin.expansionLoc.line // .range.begin.line // 0),
    start:(if $raw_start >= $b then ($raw_start - $b) else 0 end),
    stop:(if $raw_stop >= $b then ($raw_stop - $b) else 0 end),
    children:[.inner[]?|node]
  };
