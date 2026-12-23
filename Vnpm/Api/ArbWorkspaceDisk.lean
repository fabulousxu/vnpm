import Vnpm.Api.ArbWorkspaceMap

namespace Vnpm.Api.ArbWorkspaceDisk

def asFolder (raw : String) :=
  let s := raw.replace "\\" "/"
  if s.endsWith "/" then s else s ++ "/"

def rules : Json := .obj [
  ("absent",.str "mapWorkspaces missing pkg info"),
  ("ignore",.str "**/node_modules/**"),
  ("skip",.arr [.str "ENOENT",.str "ENOTDIR"])]

abbrev Group := String × List String

/-- Names are already interned by JS identity. A repeated match for
    exactly the same path does not create a second workspace. -/
def decode : Json → Option Group
  | .arr [.str name,.arr xs] => do
    let paths ← xs.mapM Json.string?
    guard (!paths.isEmpty)
    return (name, paths.eraseDups)
  | _ => none

def validate (groups : List Group) : Except Error (List String) := do
  if groups.any (fun p => p.2.length > 1) then
    throw {code := "EDUPLICATEWORKSPACE",message := Workspaces.conflictGroups groups}
  return groups.map (fun p => p.2.headD "")

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "folders",.arr keys] => do
    let some names := keys.mapM Json.string? | throw invalid
    return ArbWorkspaceMap.strings (names.map asFolder)
  | .arr [.str "validate",.arr rows] => do
    let some groups := rows.mapM decode | throw invalid
    return ArbWorkspaceMap.strings (← validate groups)
  | _ => .error invalid

end Vnpm.Api.ArbWorkspaceDisk
