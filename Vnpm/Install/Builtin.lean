import Vnpm.Install.GlobalLayout
import Vnpm.Config.Ini

namespace Vnpm.Install.Builtin

open Config Graph

def slot := "node_modules/npm"

/-- Use the unexpanded input of the builtin layer. Files loaded via project,
    user and global configuration must never supply this data. -/
def content (raw : String) : String :=
  (Ini.encode (Ini.decode raw)).trimAscii.toString ++ "\n"

def payload (cfg : Layers) (tree : Tree) (plan : Diff.Plan) : Option String :=
  if tree.opts.global && plan.selected.all (·.contains slot) && (tree.node? slot).isSome then
    (cfg.atSource .builtin).raw.map content
  else none

/-- A regular directory must occupy the expected slot. Only a link created
    for an explicitly requested directory may redirect the builtin write.
    A dry-run can still see the previous, regular installation. -/
def owner? (base : String) (tree : Tree) (node : Node) (actual : String)
    (allowed : List String) : Option String :=
  if !GlobalLayout.top base tree node || node.location != slot then none
  else if actual == node.path then some actual
  else if node.isLink && node.realpath == actual && allowed.contains actual then some actual
  else none

def target? (base : String) (tree : Tree) (actual : String) (allowed : List String) : Option String := do
  let node ← tree.node? slot
  let dir ← owner? base tree node actual allowed
  return Path.absolute dir "npmrc"

end Vnpm.Install.Builtin
