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
    | .invalidManifest p _ | .invalidContent p _ | .directory p =>
      return .arr [.str "manifest",.str (Path.absolute p "package.json")]
    | .config why =>
      pure {name := "TypeError",message := why,
            code := Workspaces.configCode why}
    | .duplicate why => pure {message := why,code := "EDUPLICATEWORKSPACE"}
    | .io why | .noneFound why => pure {message := why}
  return .arr [.str "failure",problem.json]

def discover (raw : Json) : IO Result := do
  let .ok s := parse raw | return .error invalid
  let b := locate s (← markers s)
  let some base := b.dir | return output b .null
  for marker in b.candidates do
    if !marker.packageFile then continue
    let .ok pkg ← readPackage marker.path | continue
    let declaration := pkg.get "workspaces"
    if [.null,.bool false,.str "",.num 0].contains declaration then continue
    match ← workspaceMap marker.path pkg with
    | .error why => return output b (describe why)
    | .ok members =>
      if let some root := promote base marker.path members then
        let warn ← isFile (Path.absolute base ".npmrc")
        return output b (.arr [.str "workspace",.str root,.bool warn])
  return output b .null

end Vnpm.Runtime.ApiConfigRoot
