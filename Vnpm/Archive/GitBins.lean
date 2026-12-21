import Vnpm.Archive.GitTree

namespace Vnpm.Archive.GitBins

open Package

def base (pkg : Json) : Option String := do
  let raw := (pkg.get "directories").text "bin"
  guard (!raw.isEmpty && !Update.truthy (pkg.get "bin"))
  return unixPath raw

def relative (root path : String) : Option (List String) := do
  guard (!root.isEmpty && path.startsWith (root ++ "/"))
  let suffix := (path.drop (root.length + 1)).toString
  let parts := suffix.splitOn "/"
  guard (safePath parts && parts.all (!·.startsWith "."))
  return parts

abbrev Index := Std.HashMap String (Std.HashSet String)

/-- Keep directory entries as well as leaf files. Names are collected
    from the selected tree, not from the surrounding checkout. -/
def index (root : String) (paths : Array String) : Index := Id.run do
  let mut dirs : Index := {}
  for path in paths do
    let some parts := relative root path | continue
    let mut parent := root
    for name in parts do
      dirs := dirs.insert parent ((dirs[parent]?.getD {}).insert name)
      parent := Graph.Location.join parent name
  return dirs

def children (dirs : Index) (dir : String) : List String :=
  ((dirs[dir]?.getD {}).toList.mergeSort).reverse

/-- Walk canonical keys, retaining the spelling of directories.bin separately
    because @npmcli/package-json concatenates an additional slash. -/
def fields (dirs : Index) (dir display : String) : Nat → Except String Json.Fields
  | 0 => throw "Git bin search depth exceeded"
  | fuel + 1 => do
    let names := children dirs dir
    let mut out := names.map fun name => (name, Json.str (Graph.Location.join display name))
    for name in names do
      let path := Graph.Location.join dir name
      if dirs.contains path then out := out ++ (← fields dirs path (Graph.Location.join display name) fuel)
    return out

def discover (pkg : Json) (paths : Array String) : Except String (Option Json) := do
  let some dir := base pkg | return none
  let raw := (pkg.get "directories").text "bin"
  let trailing := raw.endsWith "/" || raw.endsWith "\\" || raw.endsWith ":"
  let display := if trailing then dir ++ "/" else dir
  return some (Json.object (← fields (index dir paths) dir display 512))

end Vnpm.Archive.GitBins
