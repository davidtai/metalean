include "normalize";
# Select named declarations from a Clang JSON AST stream (or TranslationUnitDecl).
# For FunctionTemplateDecl:
#   - when $select_instantiated is true, emit instantiated FunctionDecl specializations;
#   - otherwise unwrap the single primary FunctionDecl.
# For CXXRecordDecl / ClassTemplateDecl:
#   - bare name selects operator() on CXXRecordDecl (functor structs);
#   - qualified Class::method selects method on CXXRecordDecl or ClassTemplateDecl.
def unwrap_roots:
  if .kind == "TranslationUnitDecl" or .kind == "NamespaceDecl" or .kind == "LinkageSpecDecl" then
    .inner[]? | unwrap_roots
  else . end;

def select_fn_tpl($inst):
  if $inst then
    [.inner[]? | select(.kind == "FunctionDecl" and ([.inner[]?.kind] | index("TemplateArgument") != null))]
    | if length >= 1 then .[] else error("no instantiated template specialization") end
  else
    [.inner[]? | select(.kind == "FunctionDecl" and ([.inner[]?.kind] | index("TemplateArgument") | not))]
    | if length == 1 then .[0] else error("ambiguous primary template") end
  end;

def select_method($mname; $inst):
  ([.inner[]? | select(.kind == "FunctionTemplateDecl" and .name == $mname)]) as $tpls |
  if ($tpls | length) > 0 then
    if $inst then
      [$tpls[] | .inner[]? | select(.kind == "CXXMethodDecl" and ([.inner[]?.kind] | index("TemplateArgument") != null))]
      | if length >= 1 then .[] else error("no instantiated method " + $mname) end
    else
      [$tpls[] | .inner[]? | select(.kind == "CXXMethodDecl" and ([.inner[]?.kind] | index("TemplateArgument") | not))]
      | if length == 1 then .[0] else error("ambiguous primary method " + $mname) end
    end
  else
    [.inner[]? | select(.kind == "CXXMethodDecl" and .name == $mname and any(.inner[]?; .kind == "CompoundStmt"))]
    | if length == 1 then .[0] else error("ambiguous method " + $mname) end
  end;

def select_class_record($inst):
  if .kind == "ClassTemplateDecl" then
    if $inst then
      [.inner[]? | select(.kind == "ClassTemplateSpecializationDecl" and .completeDefinition == true)]
      | if length >= 1 then .[] else error("no instantiated class template specialization") end
    else
      [.inner[]? | select(.kind == "CXXRecordDecl" and .completeDefinition == true)]
      | if length == 1 then .[0] else error("ambiguous primary class template") end
    end
  else . end;

def parse_qualified:
  if contains("::") then
    split("::") as $parts |
    if ($parts | length) == 2 and ($parts[0] | length) > 0 and ($parts[1] | length) > 0 then
      {cls: $parts[0], method: $parts[1], full: .}
    else
      error("qualified selector must have exactly two non-empty parts (Class::method): " + .)
    end
  else empty end;

($ARGS.named.select_instantiated // false) as $inst |
([$names[] | parse_qualified]) as $qualified |
unwrap_roots |
. as $decl |
(
  if (($names | index($decl.name)) != null) and (($templates_only | not) or $decl.kind == "FunctionTemplateDecl") then
    if $decl.kind == "FunctionTemplateDecl" then
      $decl | select_fn_tpl($inst) | node
    elif $decl.kind == "CXXRecordDecl" then
      $decl.name as $sname |
      $decl | select_method("operator()"; $inst) | node | .name = $sname
    else
      $decl | node
    end
  else empty end
),
(
  $qualified[] | select(.cls == $decl.name and (($decl.kind == "ClassTemplateDecl") or ((($templates_only | not) and $decl.kind == "CXXRecordDecl")))) |
  . as $q |
  $decl | select_class_record($inst) | select_method($q.method; $inst) | node | .name = $q.full
)
