import Vnpm.Runtime.Trees
import Vnpm.Graph.Explain
import Vnpm.CLI.Explain
import Vnpm.CLI.Usage

namespace Vnpm.ExplainCommand

open CLI Config Vnpm.Runtime

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  if args.isEmpty then return usageError cfg doc
  let project ← match ← projectTree loaded "explain" (allowVirtual := false) (prefixRoot := true) with
    | .error e => return e
    | .ok project => pure project
  let tree := project.tree
  let enabled := cfg.get "workspaces" != some (.flag false)
  let .ok allowed := Graph.Selection.allowed tree project.selected enabled |
    return commandError cfg "" "workspace traversal limit exceeded"
  let selected := Graph.Explain.selected tree loaded.ctx.cwd args allowed
  if selected.isEmpty then
    return commandError cfg "" ("No dependencies found matching " ++ String.intercalate ", " args)
  match Graph.Explain.explain tree selected with
  | .error e => return graphError cfg "explain" tree.opts.root e
  | .ok nodes =>
    if cfg.flag "json" then return .output ((Json.arr nodes).render "  ")
    match nodes.mapM (fun node => Explain.render node (cfg.string "color" == "always") (tree.nodes.size + 1)) with
    | .ok rows => return .output (String.intercalate "\n\n" rows)
    | .error msg => return commandError cfg "" msg

end Vnpm.ExplainCommand
