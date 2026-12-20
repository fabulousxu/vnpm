import Vnpm.Lockfile.Hidden
import Vnpm.Config.Paths

namespace Vnpm.Runtime.Hidden

open Config Lockfile Lockfile.Hidden

def millis (t : IO.FS.SystemTime) : Int :=
  t.sec * 1000 + (t.nsec.toNat + 500000) / 1000000

structure Scan where
  seen : Std.HashSet String := {}
  observations : List Fact := []

def Scan.record (s : Scan) (fact : Fact) : Scan :=
  let seen := (fact.location?.map s.seen.insert).getD s.seen
  ⟨seen, fact :: s.observations⟩

private def statFailure (path : String) (err : IO.Error) : Fact :=
  match err with
  | .noFileOrDirectory .. =>
    .failure ⟨"ENOENT", s!"ENOENT: no such file or directory, stat '{path}'"⟩
  | _ => .failure ⟨"", err.toString⟩

private def inspectDir (root loc : String) (state : Scan) : Nat → IO Scan
  | 0 => return state.record (.failure ⟨"", "hidden lock search depth exceeded"⟩)
  | depth + 1 => do
    let dir := System.FilePath.mk (Path.absolute root loc)
    let info ← match ← dir.metadata.toBaseIO with
      | .error err => return state.record (statFailure dir.toString err)
      | .ok info => pure info
    let mut scan := state.record (.directory loc (millis info.modified))
    let parent := if container loc then dir else dir / "node_modules"
    let .ok entries ← parent.readDir.toBaseIO | return scan
    for entry in entries.toList.mergeSort (fun a b => a.fileName <= b.fileName) do
      let child := Path.relative root entry.path.toString
      let .ok stat ← entry.path.symlinkMetadata.toBaseIO | continue
      if stat.type == .dir && !entry.fileName.startsWith "." then
        scan ← inspectDir root child scan depth
      else if stat.type == .symlink then
        scan := scan.record (.seen child)
        let .ok dest ← (IO.FS.realPath entry.path).toBaseIO | continue
        let target := Path.relative root dest.toString
        if !scan.seen.contains target && (← dest.isDir) then
          scan ← inspectDir root target scan depth
    return scan

def gather (root : String) (packages : Json) : IO (List Fact) := do
  let extra := Lockfile.Hidden.extra packages
  let mut scan ← inspectDir root "node_modules" (({} : Scan).record (.seen "")) 512
  for loc in extra.marked do scan := scan.record (.seen loc)
  for dir in extra.dirs do
    let loc := Path.relative root (Path.absolute root dir)
    scan ← inspectDir root loc scan 512
  return scan.observations.reverse

def validateInput (root : String) (path : System.FilePath) (input : Input) : IO Input := do
  let packages := input.data.get "packages"
  if !Package.Update.truthy packages then return input
  let .ok stat ← path.metadata.toBaseIO |
    return reject input ⟨"ENOENT", s!"ENOENT: no such file or directory, stat '{path}'"⟩
  return check input (millis stat.modified) (← gather root packages)

end Vnpm.Runtime.Hidden
