include "normalize";
# Select named declarations from a Clang JSON AST stream.
# For FunctionTemplateDecl, unwrap the single primary FunctionDecl.
select((.name as $n | ($names | index($n)) != null) and (($templates_only | not) or .kind == "FunctionTemplateDecl"))
| if .kind == "FunctionTemplateDecl" then
    [.inner[]? | select(.kind == "FunctionDecl" and ([.inner[]?.kind] | index("TemplateArgument") | not))]
    | if length == 1 then .[0] else error("ambiguous primary template") end
  else . end
| node
