import Vnpm.Runtime.Actual
import Vnpm.Resolver.Requests

namespace Vnpm.Runtime.Global

open Graph Resolver Config

def validate (c : Requests.Change) : Except Graph.Error Unit :=
  if !c.workspaces.isEmpty then .error ⟨"", "Cannot operate on workspaces in global mode"⟩
  else if !c.mutates then .error ⟨"", "global requires add, rm, or update option"⟩
  else .ok ()

def selected (c : Requests.Change) (name : String) : Bool :=
  (c.updateAll || c.update.contains name) &&
    !(name.splitOn "/").any (·.startsWith ".")

def explicit (t : Tree) (c : Requests.Change) : List EdgeId :=
  (t.edgesOut "").filterMap fun e =>
    if t.opts.global && c.update.contains e.name then some (idOf e) else none

def request (path : String) (link : Option String) : String :=
  match link with
  | none => "*"
  | some target => "file:" ++ Path.absolute (Path.parent path) target

def spec (path : String) : IO (Except Graph.Error String) := do
  let .ok st ← (System.FilePath.mk path).symlinkMetadata.toBaseIO | return .ok (request path none)
  if st.type != .symlink then return .ok (request path none)
  let r ← IO.Process.output {
    cmd := "/usr/bin/readlink", args := #["-n", "--", path], inheritEnv := false }
  if r.exitCode != 0 then return .error ⟨"EREADLINK", "Cannot read global link " ++ path⟩
  return .ok (request path (some r.stdout))

/-- The filesystem scan resolves ordinary paths first, then the extra
    scope directory and links. In each group keep readdir order. -/
def scanned (deps : Json) : Json :=
  let (links, normal) := deps.fields.partition (fun pair => pair.2.string?.any (·.startsWith "file:"))
  let (scopes, plain) := normal.partition (fun pair => pair.1.startsWith "@")
  Json.object (plain ++ scopes ++ links)

/-- update-all starts from an empty synthetic root. A named update
    retains unrelated global dependencies loaded from the actual tree. -/
def update (t : Tree) (c : Requests.Change) : IO (Except Graph.Error Tree) := do
  if !t.opts.global || (!c.updateAll && c.update.isEmpty) then return .ok t
  let some root := t.node? "" | return .error ⟨"EINVALIDTREE", "Missing global root"⟩
  let mut deps := scanned (root.pkg.get "dependencies" (.obj []))
  for name in (← Actual.childNames root.path).filter (selected c) do
    let path := Path.absolute root.path (Location.dependency "" name)
    match ← spec path with
    | .error e => return .error e
    | .ok value => deps := deps.set name (.str value)
  let pkg := root.pkg.set "dependencies" deps
  let nodes := t.all.map (fun n => if n.isRoot then {n with pkg} else n)
  return Tree.build t.opts nodes

end Vnpm.Runtime.Global
