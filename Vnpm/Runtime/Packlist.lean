import Vnpm.Archive.Packlist
import Vnpm.Data.Utf8

namespace Vnpm.Runtime.Packlist

open Vnpm.Archive.Packlist

/-- Inspect directory entries without following package-internal links. This
    assumes a stable directory tree between lstat and the subsequent reads. -/
private def visit (root : System.FilePath) (relative : String) (initial : Inventory) (workspaces : Bool) :
    Nat → IO Inventory
  | 0 => throw (IO.userError "package directory depth exceeded")
  | fuel+1 => do
    let mut inv := initial
    for entry in ← (root / relative).readDir do
      let name := entry.fileName
      if name.contains '*' || name.toLower == ".git" ||
          (relative.isEmpty && name.toLower == "node_modules") then continue
      let rel := Graph.Location.join relative name
      let stat ← entry.path.symlinkMetadata
      if stat.type == .dir then
        inv ← visit root rel {inv with dirs := inv.dirs.push rel} workspaces fuel
      else if stat.type == .file then
        if !Archive.safePart name then throw (IO.userError ("unsupported package path: " ++ rel))
        inv := {inv with files := inv.files.push rel}
        if name == ".npmignore" || name == ".gitignore" ||
            (workspaces && !relative.isEmpty && name == "package.json") then
          let bytes ← IO.FS.readBinFile entry.path
          inv := {inv with ignores := inv.ignores.insert rel (Utf8.decode bytes)}
    return inv

def inventory (root : System.FilePath) (workspaces := false) : IO Inventory :=
  visit root "" {} workspaces 512

def read (root : System.FilePath) (pkg : Json) (opts : Options := {})
    (workspaceMap : Option Bool := none) : IO (Except String Selection) :=
  let ws := pkg.get "workspaces"
  let workspaces := workspaceMap.getD (!ws.items.isEmpty || !(ws.get "packages").items.isEmpty)
  return choose (← inventory root workspaces) pkg opts

end Vnpm.Runtime.Packlist
