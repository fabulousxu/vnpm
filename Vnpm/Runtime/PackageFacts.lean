import Vnpm.Package.Init.Metadata
import Vnpm.Runtime.PackageFile

namespace Vnpm.Runtime

open Config Package

def listNames (dir : System.FilePath) : IO (List String) := do
  let children ← dir.readDir
  return (children.toList.map (·.fileName)).mergeSort

def namesIfPresent (dir : System.FilePath) : IO (List String) := do
  match ← (listNames dir).toBaseIO with
  | .ok entries => return entries
  | .error (.noFileOrDirectory ..) | .error (.inappropriateType ..) => return []
  | .error e => throw e

private def binTree (root : System.FilePath) (rel : String) : Nat → IO Json.Fields
  | 0 => throw (IO.userError s!"Bin search depth exceeded at {root}")
  | depth + 1 => do
    let mut fields := []
    let mut dirs := []
    for name in (← namesIfPresent root).reverse do
      if name.startsWith "." then continue
      let path := root / name
      let value := rel ++ "/" ++ name
      fields := (name, Json.str value) :: fields
      if (← path.symlinkMetadata).type == .dir then dirs := (path, value) :: dirs
    let mut out := fields.reverse
    for (dir, value) in dirs.reverse do
      out := out ++ (← binTree dir value depth)
    return out

def discoveredBins (dir : String) (pkg : Json) : IO (Option Json) := do
  let bin := (pkg.get "directories").text "bin"
  if bin.isEmpty || Update.truthy (pkg.get "bin") then return none
  let rel := unixPath bin
  if rel.isEmpty then return some (.obj [])
  let root := System.FilePath.mk (Path.absolute dir rel)
  if let .ok stat ← root.symlinkMetadata.toBaseIO then
    if stat.type != .dir then return some (.obj [])
  return some (Json.object (← binTree root rel 512))

def normalizedPackage (dir : String) (pkg : Json) : IO Json := do
  return Normalize.withBins pkg (← discoveredBins dir pkg)

def normalizeChecked (dir : String) (pkg : Json) : IO (Except String Json) := do
  if !Update.truthy pkg then return .error "Can not normalize without content"
  match pkg with
  | .arr _ | .obj _ => return .ok (← normalizedPackage dir pkg)
  | _ => return .error ("Cannot use 'in' operator to search for 'bundleDependencies' in " ++ Inspect.asString pkg)

private def readRegular (path : System.FilePath) : IO String := do
  match ← path.symlinkMetadata.toBaseIO with
  | .ok info =>
    if info.type != .file then return ""
    IO.FS.readFile path
  | .error (.noFileOrDirectory ..) | .error (.inappropriateType ..) => return ""
  | .error e => throw e

private def readmeFile (entries : List String) : Option String :=
  (entries.reverse.find? (fun n => ["readme.md", "readme.markdown", "readme.mdown",
    "readme.mkd"].contains n.toLower)).or (entries.find? (· == "README"))

def initFacts (dir : String) (pkg : Json) : IO Init.Facts := do
  let path := System.FilePath.mk dir
  let basename := path.fileName.getD ""
  let entries ← listNames path
  let bin ← if Update.truthy (pkg.get "bin") then pure [] else namesIfPresent (path / "bin")
  let installed ← if Update.truthy (pkg.get "scripts") then pure [] else namesIfPresent (path / "node_modules")
  let gitConfig ← if Update.truthy (pkg.get "repository") then pure ""
    else readRegular (path / ".git" / "config")
  let readme ← match readmeFile entries with
    | none => pure ""
    | some file => if Update.truthy (pkg.get "readme") then pure "" else readRegular (path / file)
  return { basename, entries, bin, installed, gitConfig, readme }

end Vnpm.Runtime
