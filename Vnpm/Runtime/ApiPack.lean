import Vnpm.Api.PackTree
import Vnpm.Runtime.PackCommand
import Vnpm.Runtime.ApiFunding

namespace Vnpm.Runtime.ApiPack

open Vnpm.Api

/-- Library requests have no extension host. Do not execute code from
    a discovered .npm-extension module when inspecting the bundle. -/
def tree (dir : String) : IO (Except Error Graph.Tree) := do
  let result ← loadActual {root := dir, home := (← IO.getEnv "HOME").getD ""}
  return result.mapError (ApiFunding.graphError dir)

def normalize (dir : String) (raw : Json) : IO Result := do
  match ← normalizeChecked dir raw with
  | .ok pkg => return .ok pkg
  | .error message =>
    return .error {name := if Package.Update.truthy raw then "TypeError" else "Error", message}

/-- As in loadLock, invalid or absent root metadata is optional during
    legacy conversion. Do not run any package scripts or extensions. -/
def lockRoot : Json → IO Result
  | .str dir => do
    if !Api.Pack.absolute dir then return .error invalid
    try
      let .ok raw ← readPackage dir | return .ok (.obj [])
      let .ok pkg ← normalizeChecked dir raw | return .ok (.obj [])
      return .ok pkg
    catch _ => return .ok (.obj [])
  | _ => pure (.error invalid)

def manifest : Json → IO Result
  | .arr [.str dir,raw,.bool initial] => do
    if !Api.Pack.absolute dir then return .error invalid
    try
      match ← normalize dir raw with
      | .error e => return .error e
      | .ok pkg => return .ok (.arr [pkg,.bool (initial && Vnpm.Archive.PackPlan.inspectOverrides pkg)])
    catch e => return .error {message := e.toString}
  | _ => pure (.error invalid)

def check : Json → IO Result
  | .str dir => do
    if !Api.Pack.absolute dir then return .error invalid
    try
      match ← tree dir with
      | .error e => return .error e
      | .ok t => return (Api.Pack.checkOverrides t).map (fun _ => .null)
    catch e => return .error {message := e.toString}
  | _ => pure (.error invalid)

def build (dir : String) (before : Json) (top : String) (members : List String)
    (globalIgnore : String) (input : Option (Json × Vnpm.Archive.Bundles.Supplied) := none) :
    IO Wire.Reply := do
  let file := System.FilePath.mk dir / "package.json"
  let info ← match ← file.symlinkMetadata.toBaseIO with
    | .ok info => pure info
    | .error (.noFileOrDirectory ..) =>
      let e := ApiFunding.fsError "ENOENT" (-2) "no such file or directory" "open" file.toString
      return .error {e with message := "Could not read package.json: Error: " ++ e.message}
    | .error (.inappropriateType ..) => return .error (ApiFunding.notDir "open" file.toString)
    | .error e => throw e
  if info.type != .file then
    return .error {code := "EUNSAFEFILE", message := "Expected a regular file"}
  if info.byteSize.toNat > limit then return .error tooLarge
  let raw ← IO.FS.readFile file
  let doc ← match Package.decode file.toString raw with
    | .error message => return .error {code := "EJSONPARSE", message}
    | .ok doc => pure doc
  match doc.content with
  | .arr _ | .obj _ => pure ()
  | _ =>
    let detail := "Cannot use 'in' operator to search for 'patchedDependencies' in "
    return .error {name := "TypeError",message := detail ++ Inspect.asString doc.content}
  let (pkg, observed) ← match input with
    | some (pkg,_) => pure (pkg,none)
    | none => do
      let pkg ← match ← normalize dir doc.content with
        | .error e => return .error e
        | .ok pkg => pure pkg
      match ← tree dir with
      | .error e => return .error e
      | .ok t => pure (pkg,some t)
  let inherited ← PackCommand.inherited top dir members
  let opts : Vnpm.Archive.Packlist.Options := {globalIgnore, inherited}
  let home := (observed.map (·.opts.home)).getD ""
  match ← Runtime.Pack.directory dir doc pkg opts home observed (some before) (input.map Prod.snd) with
  | .error message => return .error {code := "EINVALIDPACKLIST", message}
  | .ok data => return Api.Pack.archive data.entries data.warnings Runtime.Archive.limit

def tar (data : Json) (body : ByteArray) : IO Wire.Reply := do
  let .arr (.str dir :: before :: .str top :: .arr workspaces :: .str globalIgnore :: more) := data |
    return .error invalid
  let some members := workspaces.mapM Json.string? | return .error invalid
  if !body.isEmpty || !Api.Pack.absolute dir || !Api.Pack.absolute top ||
      !members.all Api.Pack.absolute then return .error invalid
  let input ← match more with
    | [] => pure none
    | [raw] =>
      match PackTree.supplied dir raw with
      | .ok item => pure (some item)
      | .error e => return .error e
    | _ => return .error invalid
  try build dir before top members globalIgnore input
  catch e => return .error {message := e.toString}

end Vnpm.Runtime.ApiPack
