import Vnpm.Package.Init.Create
import Vnpm.Config.WorkspaceSelection
import Vnpm.Lifecycle.AllowScripts

namespace Vnpm.Package.Init.External

open Config

/-- These workspace filters denote paths to create, including paths
    without manifests. Existing workspace glob selection does not apply. -/
inductive Scope
  | current
  | members (includeRoot : Bool) (dirs : List String)
  deriving Repr, BEq

def scope (cfg : Layers) (root : String) : Scope :=
  if Workspaces.requested cfg then
    let filters := (cfg.values "workspace").map Value.render
    .members (cfg.flag "include-workspace-root") (filters.map (Path.absolute root))
  else .current

def privacy (cfg : Layers) : Option Bool :=
  (cfg.find "init-private").bind fun (src, value) =>
    if src == .defaults then none else some (value == .flag true)

structure Request where
  initializer : Create.Plan
  packages : List String
  call : String
  deriving Repr, BEq

/-- init.js passes the flat options unchanged to libnpmexec. Thus
    packages (plural) supplies any additional tools. It does not use the
    exec command's special --package and --call handling. -/
def request (ctx : Spec.Context) (cfg : Layers) (name : String) (rest : List String) :
    Except Spec.Error Request := do
  let initializer ← Create.plan ctx name rest (privacy cfg)
  return {initializer, packages := (cfg.values "packages").map Value.render, call := cfg.string "call"}

/-- The init wrapper supplies a flat list of strings, not a policy of
    boolean grants. No string value passes Arborist's strict true check. -/
def policy : Lifecycle.AllowScripts.Resolution := {}

end Vnpm.Package.Init.External
