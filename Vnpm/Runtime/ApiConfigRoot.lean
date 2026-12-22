import Vnpm.Api.ConfigRoot
import Vnpm.Runtime.Workspaces

namespace Vnpm.Runtime.ApiConfigRoot

open Vnpm.Api Config ConfigRoot

def markers (s : Search) : IO (List Marker) := do
  let mut rows := #[]
  let mut located := s.previous.isSome
  for p in directories s do
    let pkg ← isFile (Path.absolute p "package.json")
    let modules ← if located || pkg then pure false
      else (System.FilePath.mk (Path.absolute p "node_modules")).isDir
    let row : Marker := ⟨p,pkg,modules⟩
    rows := rows.push row
    if !located && row.isProject then
      located := true
      if s.disabled then break
  return rows.toList

def describe (e : WorkspaceError) : Json := Id.run do
  let problem : Api.Error ← match e with
    | .invalidManifest p _ => return .arr [.str "manifest",.str (Path.absolute p "package.json")]
    | .config why =>
      pure {name := "TypeError",message := why,
            code := if why == "workspaces config expects an Array" then "EWORKSPACESCONFIG" else ""}
    | .duplicate why => pure {message := why,code := "EDUPLICATEWORKSPACE"}
    | .io why | .noneFound why => pure {message := why}
  return .arr [.str "failure",problem.json]

private def normalized (path : String) : IO (Except String Json) := do
  let result ← readPackage path
  return result.bind fun pkg =>
    if [.null,.bool false,.num 0,.str ""].contains pkg then .error "Can not normalize without content"
    else .ok pkg

def discover (raw : Json) : IO Result := do
  let .ok s := parse raw | return .error invalid
  let b := locate s (← markers s)
  let some base := b.dir | return output b .null
  for marker in b.candidates do
    if !marker.packageFile then continue
    let .ok pkg ← readPackage marker.path | continue
    let declaration := pkg.get "workspaces"
    if [.null,.bool false,.str "",.num 0].contains declaration then continue
    let items := match declaration.get "packages" with
      | .arr xs => xs
      | _ => match declaration with | .arr xs => xs | _ => []
    if items.find? (·.string?.isNone) == some .null then
      return output b (describe (.config "Cannot read properties of null (reading 'match')"))
    match ← workspaceMapWith normalized marker.path pkg with
    | .error why => return output b (describe why)
    | .ok members =>
      if let some root := promote base marker.path members then
        let warn ← isFile (Path.absolute base ".npmrc")
        return output b (.arr [.str "workspace",.str root,.bool warn])
  return output b .null

end Vnpm.Runtime.ApiConfigRoot
