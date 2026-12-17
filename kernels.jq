# Discover Metal kernels, templates, explicit instantiations, helper functions,
# functor structs and class templates from a Clang JSON AST dump.
# Emits declarations from the main file at byte offset >= $base and from
# included local project headers (under --include-prefix or outside system
# paths). System SDK and toolchain headers are never emitted, and included
# files whose origin cannot be determined are skipped.
def loc_pos(p): (p.expansionLoc // p);

def loc_file:
  if type != "object" then null
  elif .expansionLoc != null then (.expansionLoc | loc_file)
  elif .spellingLoc != null then (.spellingLoc | loc_file)
  elif .file != null then .file
  else null end;

def node_file:
  (if .loc? != null then (.loc | loc_file) else null end)
  // (if .range?.begin? != null then (.range.begin | loc_file) else null end)
  // (if .range?.end? != null then (.range.end | loc_file) else null end)
  // null;

def in_system($f):
  ($f == null)
  or ($f | test("(^/usr/)|(^/Library/Developer/)|(^/Applications/Xcode)|(^/System/)|(^<)|(/SDKs/)|(/lib/clang/)"));

def included_ok($f; $prefixes):
  ($f != null) and (
    (in_system($f) | not)
    or any($prefixes[]; . as $p | ($f | startswith($p)))
  );

def origin($a; $b; $cur; $label; $prefixes):
  if ($a.offset == null) or ($b.offset == null) then {ok: false}
  elif ($a.includedFrom == null) and ($b.includedFrom == null) then
    if $a.offset >= $base then {ok: true, file: $label, off: $base, main: true} else {ok: false} end
  elif included_ok($cur; $prefixes) then {ok: true, file: $cur, off: 0, main: false}
  else {ok: false} end;

def span_start($a; $off): ($a.offset - $off);
def span_stop($b; $off): ($b.offset + ($b.tokLen // 0) - $off);

def qual($ns; $name):
  if $ns == "" then $name else "\($ns)::\($name)" end;

def collect_attrs($off):
  [.inner[]? | select((.kind // "") | test("Attr$")) |
    (loc_pos(.range.begin // {})) as $a |
    (loc_pos(.range.end // {})) as $b |
    {
      kind: .kind,
      start: (if $a.offset != null then ($a.offset - $off) else -1 end),
      stop: (if $b.offset != null then ($b.offset + ($b.tokLen // 0) - $off) else -1 end),
      strings: [.. | objects | select(.kind == "StringLiteral") | (.value // "")]
    }
  ];

def has_kernel_attr:
  any(.inner[]?; (.kind // "") | test("KernelAttr$"));

def host_name_from_attrs($attrs):
  ([$attrs[] | select(.kind | test("HostNameAttr$")) | .strings[]?] | first // "");

def has_host_name_attr($attrs):
  any($attrs[]; .kind | test("HostNameAttr$"));

def template_args:
  [.inner[]? | select(.kind == "TemplateArgument") |
    if .value != null then (.value | tostring)
    elif .type.qualType != null then .type.qualType
    else "" end
  ];

def switch_cases:
  [.. | objects | select(.kind == "CaseStmt") |
    (.inner[0] // null) |
    if . == null then empty
    elif .kind == "ConstantExpr" and .value != null then (.value | tostring)
    else ([.. | objects | select(.kind == "IntegerLiteral") | (.value | tostring)] | first // empty)
    end
  ];

def has_body:
  any(.inner[]?; .kind == "CompoundStmt");

def subtree_end($cur):
  reduce (.. | objects | node_file) as $f ($cur; if $f != null then $f else . end);

def walk_decl($ns; $cur; $prefixes):
  def walk_list($ns; $cur):
    reduce .[] as $d ({cur: $cur, rows: []};
      ($d | node_file) as $f |
      ($f // .cur) as $nf |
      ($d | walk_decl($ns; $nf; $prefixes)) as $r |
      .cur = ($d | subtree_end($nf)) |
      .rows += $r.rows
    );
  if .isImplicit == true then {rows: [], cur: $cur}
  elif .kind == "NamespaceDecl" then
    (if (.name // "") != "" then qual($ns; .name) else $ns end) as $next_ns |
    ((.inner // []) | walk_list($next_ns; $cur))
  elif .kind == "LinkageSpecDecl" then
    ((.inner // []) | walk_list($ns; $cur))
  elif .kind == "FunctionDecl" then
    (loc_pos(.range.begin // {})) as $a |
    (loc_pos(.range.end // {})) as $b |
    origin($a; $b; $cur; $file; $prefixes) as $o |
    if $o.ok then
      (collect_attrs($o.off)) as $attrs |
      (has_kernel_attr) as $is_k |
      (has_host_name_attr($attrs)) as $has_hn |
      {cur: $cur,
       rows: (if ($is_k or $has_hn or has_body) then [{
          file: $o.file,
          kind: (if $is_k then "kernel" else "function" end),
          name: qual($ns; (.name // "")),
          short_name: (.name // ""),
          host_name: host_name_from_attrs($attrs),
          template_args: [],
          main: $o.main,
          start: span_start($a; $o.off),
          stop: span_stop($b; $o.off),
          switch_cases: switch_cases,
          attrs: $attrs
        }] else [] end)}
    else {rows: [], cur: $cur} end
  elif .kind == "FunctionTemplateDecl" then
    (loc_pos(.range.begin // {})) as $ta |
    (loc_pos(.range.end // {})) as $tb |
    origin($ta; $tb; $cur; $file; $prefixes) as $to |
    (.name // "") as $tname |
    ([.inner[]? | select(.kind == "FunctionDecl" and ([.inner[]?.kind] | index("TemplateArgument") | not))] | first // null) as $primary |
    ($primary != null and ($primary | has_kernel_attr)) as $tpl_is_k |
    ((if $primary != null then $primary | collect_attrs($to.off) else [] end)) as $pattrs |
    ($to.ok and ($primary != null) and ($tpl_is_k or ($primary | has_body))) as $primary_ok |
    (if $primary_ok then [{
       file: $to.file,
       kind: (if $tpl_is_k then "kernel_template" else "function_template" end),
       name: qual($ns; $tname),
       short_name: $tname,
       host_name: "",
       template_args: [],
       main: $to.main,
       start: span_start($ta; $to.off),
       stop: span_stop($tb; $to.off),
       switch_cases: ($primary | switch_cases),
       attrs: $pattrs
     }] else [] end) as $tpl_rows |
    ([.inner[]? | select(.kind == "FunctionDecl" and .isImplicit != true and ([.inner[]?.kind] | index("TemplateArgument") != null)) |
      (loc_pos(.range.begin // {})) as $sa |
      (loc_pos(.range.end // {})) as $sb |
      origin($sa; $sb; $cur; $file; $prefixes) as $so |
      (collect_attrs($so.off)) as $sattrs |
      select($so.ok and ($tpl_is_k or (has_kernel_attr) or (has_host_name_attr($sattrs)))) |
      {
        file: $so.file,
        kind: "kernel_instantiation",
        name: qual($ns; (.name // $tname)),
        short_name: (.name // $tname),
        host_name: host_name_from_attrs($sattrs),
        template_args: template_args,
        main: $so.main,
        start: span_start($sa; $so.off),
        stop: span_stop($sb; $so.off),
        template_start: (if $to.ok then span_start($ta; $to.off) else -1 end),
        template_stop: (if $to.ok then span_stop($tb; $to.off) else -1 end),
        switch_cases: switch_cases,
        attrs: $sattrs
      }]) as $inst_rows |
    {cur: $cur, rows: ($tpl_rows + $inst_rows)}
  elif .kind == "CXXRecordDecl" then
    (loc_pos(.range.begin // {})) as $a |
    (loc_pos(.range.end // {})) as $b |
    origin($a; $b; $cur; $file; $prefixes) as $o |
    if $o.ok and (.completeDefinition == true) and ((.name // "") != "") then
      if any(.inner[]?; (.kind == "CXXMethodDecl" or .kind == "FunctionTemplateDecl") and (.name == "operator()" or .name == "apply")) then
        {cur: $cur, rows: [{
          file: $o.file,
          kind: "functor_struct",
          name: qual($ns; .name),
          short_name: .name,
          host_name: "",
          template_args: [],
          main: $o.main,
          start: span_start($a; $o.off),
          stop: span_stop($b; $o.off),
          switch_cases: switch_cases,
          attrs: []
        }]}
      else {rows: [], cur: $cur} end
    else {rows: [], cur: $cur} end
  elif .kind == "ClassTemplateDecl" then
    (loc_pos(.range.begin // {})) as $ta |
    (loc_pos(.range.end // {})) as $tb |
    origin($ta; $tb; $cur; $file; $prefixes) as $o |
    (.name // "") as $tname |
    ([.inner[]? | select(.kind == "CXXRecordDecl" and .completeDefinition == true)] | first // null) as $rec |
    if $o.ok and ($rec != null) and ($tname != "") then
      {cur: $cur, rows: [{
        file: $o.file,
        kind: "class_template",
        name: qual($ns; $tname),
        short_name: $tname,
        host_name: "",
        template_args: [],
        main: $o.main,
        start: span_start($ta; $o.off),
        stop: span_stop($tb; $o.off),
        switch_cases: ($rec | switch_cases),
        attrs: []
      }]}
    else {rows: [], cur: $cur} end
  else {rows: [], cur: $cur} end;

($ARGS.named.include_prefixes // []) as $include_prefixes |
(if .kind == "TranslationUnitDecl" then (.inner // []) else [.] end)
| reduce .[] as $d ({cur: null, rows: []};
    ($d | node_file) as $f |
    ($f // .cur) as $nf |
    ($d | walk_decl(""; $nf; $include_prefixes)) as $r |
    .cur = ($d | subtree_end($nf)) |
    .rows += $r.rows
  )
| .rows[]
