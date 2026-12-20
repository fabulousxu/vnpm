import Vnpm.Install.Command
import Vnpm.Archive.Tar

namespace Vnpm.Install.Materialize

open Config Graph

/-- Only an actual dependency slot can be retired or replaced. In
    particular, a workspace's physical directory is not a slot. -/
def writable (n : Node) : Bool :=
  n.parent.any (fun owner => n.location == Location.dependency owner n.name) &&
    Archive.safePath (n.location.splitOn "/") && Package.Name.validOld n.name &&
    !(n.location.splitOn "/").any (fun part => part.toLower == ".git")

structure Task where
  edit : Diff.Edit
  safe : writable edit.node = true

def Task.location (t : Task) := t.edit.node.location

def tasks (plan : Diff.Plan) : Except Graph.Error (List Task) := do
  let mut out := #[]
  for change in plan.changes do
    let e := change.edit
    -- Retiring a package also retires all removed descendants.
    if !change.parent.isEmpty && e.desired?.isNone &&
        !e.node.parent.any plan.unchanged.contains then continue
    if h : writable e.node then
      if e.desired?.any (fun n => n.location != e.node.location || !writable n) then
        throw ⟨"EINSTALL", "Mismatched dependency destination: " ++ e.node.location⟩
      out := out.push ⟨e, h⟩
    else throw ⟨"EINSTALL", "Unsafe dependency destination: " ++ e.node.location⟩
  return out.toList

def linkTarget (t : Tree) (n : Node) : String := Id.run do
  let parent := Path.parent n.path
  let some pkg := t.node? "" | return Path.relative parent n.realpath
  let overrides := pkg.pkg.get "overrides"
  if let some raw := (overrides.text n.name).dropPrefix? "file:" then
    return Path.relative parent (Path.absolute t.opts.root raw.toString)
  return Path.relative parent n.realpath

def createsModules (todo : List Task) :=
  todo.any fun task => task.edit.desired?.isSome && task.location.startsWith "node_modules/"

def cleanStore (cfg : Layers) (change : Resolver.Requests.Change) :=
  change.workspaces.isEmpty && cfg.get "workspaces" != some (.flag false) &&
    cfg.string "install-strategy" != "linked" && !cfg.isGlobal

def hasHooks (pkg : Json) (events : List String) : Bool :=
  events.any (fun key => Package.Update.truthy ((pkg.get "scripts").get key))

def rootHooks (cmd : String) (c : Resolver.Requests.Change) (pkg : Json) : Bool :=
  (cmd == "ci" || (cmd == "install" && c.add.isEmpty)) &&
    hasHooks pkg ["preinstall","install","postinstall","prepublish","preprepare","prepare","postprepare"]

end Vnpm.Install.Materialize
