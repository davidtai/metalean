include "normalize";
# Select named declarations from a Clang JSON AST stream (or TranslationUnitDecl).
# For FunctionTemplateDecl:
#   - when $select_instantiated is true, emit instantiated FunctionDecl specializations;
#   - otherwise unwrap the single primary FunctionDecl.
# For CXXRecordDecl (functor structs):
#   - select its operator() method (instantiated or primary) and stamp .name = struct name.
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

($ARGS.named.select_instantiated // false) as $inst |
unwrap_roots
| select((.name as $n | ($names | index($n)) != null) and (($templates_only | not) or .kind == "FunctionTemplateDecl"))
| if .kind == "FunctionTemplateDecl" then
    select_fn_tpl($inst) | node
  elif .kind == "CXXRecordDecl" then
    .name as $sname |
    ([.inner[]? | select(.kind == "FunctionTemplateDecl" and .name == "operator()")]) as $tpls |
    if ($tpls | length) > 0 then
      if $inst then
        [$tpls[] | .inner[]? | select(.kind == "CXXMethodDecl" and ([.inner[]?.kind] | index("TemplateArgument") != null))]
        | if length >= 1 then .[] else error("no instantiated functor operator()") end
      else
        [$tpls[] | .inner[]? | select(.kind == "CXXMethodDecl" and ([.inner[]?.kind] | index("TemplateArgument") | not))]
        | if length == 1 then .[0] else error("ambiguous functor operator()") end
      end
    else
      [.inner[]? | select(.kind == "CXXMethodDecl" and .name == "operator()" and any(.inner[]?; .kind == "CompoundStmt"))]
      | if length == 1 then .[0] else error("ambiguous functor operator()") end
    end
    | node | .name = $sname
  else node end
