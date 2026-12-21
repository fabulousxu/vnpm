import Vnpm.Api.Protocol
import Vnpm.Lifecycle.Shell

namespace Vnpm.Api.Hook

open Config Lifecycle

/-- The on-disk workspace may be addressed relatively. Node's dirname
    enumerates lexical parents before they are resolved against cwd. -/
def directories (cwd : String) (parents : List String) : List String :=
  parents.map fun dir => Path.absolute (Path.absolute cwd dir) "node_modules/.bin"

/-- Only PATH spellings are needed from process.env. Other inherited
    variables and the caller's secrets stay in the parent process. -/
def pathEnv (fields : Json.Fields) : Environment :=
  fields.filterMap fun (k,v) =>
    if k.toLower == "path" then v.string?.map fun s => (k,s) else none

def build (root cwd : String) (parents : List String) (inherited : Json.Fields)
    (inv : Invocation) : Environment :=
  inv.withPaths root (pathEnv inherited) (directories cwd parents)

def configure (bins : List String) : Json → Result
  | .arr [.str root,.str cwd,.arr (.str path :: parents),.obj fields,
          .str event,.str cmd,pkg] =>
    if path.isEmpty || event.isEmpty || !parents.all (·.string?.isSome) then .error invalid
    else
      let inv : Invocation := {dir := Path.absolute cwd path, event, script := cmd, pkg, bins}
      let env := build root cwd (path :: parents.filterMap Json.string?) fields inv
      .ok (.obj (env.map fun (k,v) => (k,.str v)))
  | _ => .error invalid

def plan : Json → Result
  | .arr [.arr bins,.arr data] =>
    match bins.mapM Json.string? with
    | none => .error invalid
    | some paths => configure paths (.arr data)
  | data => configure [] data

end Vnpm.Api.Hook
