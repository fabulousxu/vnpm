import Vnpm.Data.Json
import Vnpm.Config.Paths

namespace Vnpm.Package

def scripts (pkg : Json) : List (String × String) :=
  (pkg.get "scripts").fields.filterMap fun (name, value) =>
    value.string?.map (name, ·)

def unixPath (s : String) : String :=
  String.intercalate "/" (Config.Path.components ((s.replace "\\" "/").replace ":" "/"))

private def binFields (pkg : Json) : Json.Fields :=
  match pkg.get "bin" with
  | .str target =>
    let name := pkg.text "name"
    if name.isEmpty then [] else [(name, .str target)]
  | .arr paths =>
    paths.filterMap fun entry => do
      let path ← entry.string?
      return (((path.splitOn "/").getLast?).getD path, entry)
  | .obj fields => fields
  | _ => []

/-- Normalize package bin declarations as data. No target is executed or trusted. -/
def bins (pkg : Json) : List (String × String) := Id.run do
  let mut entries := (Json.object (binFields pkg)).fields
  for (key, value) in entries do
    let base := ((Config.Path.components (unixPath key)).getLast?).getD ""
    let target := unixPath (value.string?.getD "")
    if base != key || base.isEmpty || target.isEmpty then
      entries := entries.filter (·.1 != key)
    if !base.isEmpty && !target.isEmpty then
      entries := Json.put base (.str target) entries
  return entries.filterMap fun (name, value) => value.string?.map (name, ·)

end Vnpm.Package
