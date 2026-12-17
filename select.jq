include "normalize";
# Select named declarations from a Clang JSON AST stream (or TranslationUnitDecl).
# For FunctionTemplateDecl:
#   - when $select_instantiated is true, emit instantiated FunctionDecl specializations;
#   - otherwise unwrap the single primary FunctionDecl.
def unwrap_roots:
  if .kind == "TranslationUnitDecl" or .kind == "NamespaceDecl" or .kind == "LinkageSpecDecl" then
    .inner[]? | unwrap_roots
  else . end;

unwrap_roots
| select((.name as $n | ($names | index($n)) != null) and (($templates_only | not) or .kind == "FunctionTemplateDecl"))
| if .kind == "FunctionTemplateDecl" then
    if ($ARGS.named.select_instantiated // false) then
      [.inner[]? | select(.kind == "FunctionDecl" and ([.inner[]?.kind] | index("TemplateArgument") != null))]
      | if length >= 1 then .[] else error("no instantiated template specialization") end
    else
      [.inner[]? | select(.kind == "FunctionDecl" and ([.inner[]?.kind] | index("TemplateArgument") | not))]
      | if length == 1 then .[0] else error("ambiguous primary template") end
    end
  else . end
| node
