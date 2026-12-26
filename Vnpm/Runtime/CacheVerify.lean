import Vnpm.Cache.Verify
import Vnpm.Runtime.Cache
import Vnpm.Runtime.Write

namespace Vnpm.Runtime.DiskCache

open Cache Integrity System

/-- A whole-cache deletion only applies to a fixed subdirectory. The caller
    checks --force. Symlinks inside the tree are unlinked without traversal. -/
def removeTree (root : FilePath) : IO Unit := do
  let some parent := root.parent | throw (IO.userError "missing cache parent")
  unless (root.fileName == some "_npx" || root.fileName == some "_cacache") &&
      root.isAbsolute && parent.toString != "/" do throw (IO.userError s!"invalid cache location: {root}")
  if (← type? parent).isNone then return
  if ← directory root [] then IO.FS.removeDirAll root

def removeNpx (root : FilePath) (key : String) : IO Unit := do
  unless root.fileName == some "_npx" && !key.isEmpty && key != "." && key != ".." &&
      !key.contains '/' && !key.contains '\\' do throw (IO.userError "invalid npx path")
  unless ← directory root [] do throw (IO.userError "missing npx directory")
  match ← type? (root / key) with
  | some .dir => IO.FS.removeDirAll (root / key)
  | some .file => IO.FS.removeFile (root / key)
  | _ => throw (IO.userError "invalid npx entry")

def removeKey (root : FilePath) (key : String) : IO Bool := do
  let .ok (_, checked) ← get root key | return false
  let some parts := content checked.measured | throw (IO.userError "invalid content path")
  let some path ← pathFor root parts | return false
  forget root key
  IO.FS.removeFile path
  return true

private def contentFiles (dir : FilePath) (depth : Nat) : IO (Array FilePath) := do
  let mut paths := #[]
  for de in ← dir.readDir do
    if de.fileName.startsWith "." then continue
    match ← type? de.path with
    | some .file => paths := paths.push de.path
    | some .dir =>
      match depth with
      | 0 => throw (IO.userError s!"unexpected directory in cache: {de.path}")
      | n+1 => paths := paths ++ (← contentFiles de.path n)
    | _ => throw (IO.userError s!"unexpected content type: {de.path}")
  return paths

private def marks (root : FilePath) (entries : Index) : IO (Std.HashMap String Hash) := do
  let mut out := {}
  for (_, e) in entries.toList do
    for field in e.integrity.splitToList SemVer.whitespace do
      if field.isEmpty then continue
      let some h := parseHash field | throw (IO.userError "unknown digest in cache")
      let some parts := content h | throw (IO.userError "invalid digest in cache")
      out := out.insert (child root parts).toString h
  return out

private def sweep (root : FilePath) (entries : Index) : IO Stats := do
  let marked ← marks root entries
  unless ← directory root ["content-v2"] do return {}
  let mut stats := {}
  for path in ← contentFiles (root / "content-v2") 3 do
    let bytes ← IO.FS.readBinFile path
    let expected := marked[path.toString]?
    let (wanted, measured) ← match expected with
      | none => pure ("", "")
      | some h => pure (h.digest, (← measure h.alg bytes).digest)
    let decision := classify expected.isSome wanted measured
    if decision != .keep then IO.FS.removeFile path
    stats := Stats.add stats decision bytes.size
  return stats

private def compact (root : FilePath) (entries : Index) (stats : Stats) : IO Stats := do
  let mut stats := stats
  for (key, e) in entries.toList do
    let parts := bucket (← digest .sha256 key.toUTF8)
    let some path ← pathFor root parts | throw (IO.userError "cache bucket missing")
    let original ← IO.FS.readFile path
    let expected := Integrity.parse e.integrity
    let some alg := strongest expected | throw (IO.userError "unknown integrity")
    let some hash := expected.find? (·.alg == alg) | throw (IO.userError "no digest")
    let some parts := content hash | throw (IO.userError "invalid digest")
    let present := (← pathFor root parts).isSome
    let mut row := ""
    if present then
      let payload := e.encode.render
      row := "\n" ++ Binary.hex (← digest .sha1 payload.toUTF8) ++ "\t" ++ payload
    if original != row then replaceFile path (some original) row none
    stats := stats.record present
  return stats

/-- UTC milliseconds at the same boundaries used by cacache.verify.
    Capture the marker write separately from the end of verification. -/
structure VerificationTimes where
  start : Int
  marked : Int
  prepared : Int
  collected : Int
  rebuilt : Int
  cleaned : Int
  written : Int
  stop : Int

def verifyTimed (root : FilePath) : IO (Stats × VerificationTimes) := do
  let start ← clock
  let marked ← clock
  prepare root
  let prepared ← clock
  let live ← entries root
  let swept ← sweep root live
  let collected ← clock
  let stats ← compact root live swept
  let rebuilt ← clock
  if ← directory root ["tmp"] then IO.FS.removeDirAll (root / "tmp")
  let cleaned ← clock
  let previous ← match ← pathFor root ["_lastverified"] with
    | none => pure none
    | some file => pure (some (← IO.FS.readFile file))
  replaceFile (root / "_lastverified") previous (toString (← clock)) none
  let written ← clock
  let stop ← clock
  return (stats, {start, marked, prepared, collected, rebuilt, cleaned, written, stop})

def verifyAll (root : FilePath) : IO Stats := do
  return (← verifyTimed root).1

end Vnpm.Runtime.DiskCache
