import Vnpm.Package.Document
import Vnpm.CLI.PackageError

namespace Vnpm.Runtime

open Config CLI Workspaces

def readDocument (cfg : Layers) (dir : String) (wrapped := true) : IO (Except Result Package.Document) := do
  let path := Path.absolute dir "package.json"
  if ← (System.FilePath.mk path).isDir then return .error (PackageError.directory cfg wrapped)
  match ← (IO.FS.readFile path).toBaseIO with
  | .error (.noFileOrDirectory ..) => return .error (PackageError.missing cfg path wrapped)
  | .error err => return .error (commandError cfg "" err.toString)
  | .ok raw => return (Package.decode path raw).mapError (PackageError.malformed cfg · wrapped)

structure Target where
  path : String
  workspace : Option String := none
  deriving BEq, Repr

def targets (loaded : Loaded) (ignoreImplicit := false) (arborist := false) :
    IO (Except Result (List Target)) := do
  let cfg := loaded.config
  let root := loaded.paths.localPrefix
  if !requested cfg ignoreImplicit then return .ok [{ path := root }]
  let pkg ← match ← readDocument cfg root with
    | .error err => return .error err
    | .ok doc => pure doc.content
  let request := selection cfg root loaded.ctx.cwd arborist
  match ← selectMembers request pkg with
  | .ok members => return .ok (members.map fun m => ⟨m.path, some m.name⟩)
  | .error err =>
    match err with
    | .noneFound msg | .io msg => return .error (commandError cfg "" msg)
    | .config msg =>
      let code := if msg == "pattern.match is not a function" then "" else "EWORKSPACESCONFIG"
      return .error (commandError cfg code msg)
    | .duplicate msg => return .error (commandError cfg "EDUPLICATEWORKSPACE" msg)
    | .invalidManifest dir reason =>
      if let .error err ← readDocument cfg dir then return .error err
      return .error (commandError cfg "EJSONPARSE" reason)

end Vnpm.Runtime
