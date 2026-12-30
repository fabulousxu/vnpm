import Vnpm.Runtime.Hidden
import Vnpm.Lockfile.Legacy
import Vnpm.Runtime.PackageFacts
import Vnpm.Lockfile.Load
import Vnpm.Config.Paths

namespace Vnpm.Runtime

open Lockfile

def optionalText (file : System.FilePath) : IO String := do
  match ← (IO.FS.readFile file).toBaseIO with
  | .ok raw => return raw
  | .error (.noFileOrDirectory ..) => return ""
  | .error err => throw err

/-- npm 12's root lock source excludes npm-shrinkwrap.json. Yarn data is
    auxiliary and does not count as an npm lock for loadVirtual. -/
def lockInput (root : String) (opts : Options) : IO Input := do
  try
    let dir := System.FilePath.mk root
    let file := dir / opts.filename
    let raw ← optionalText file
    let yarn ← if opts.hidden then pure "" else optionalText (dir / "yarn.lock")
    let input := { Lockfile.parse raw with hasYarn := !yarn.isEmpty, yarnRaw := yarn }
    if opts.hidden then return ← Hidden.validateInput root file input
    return input
  catch e =>
    let err := if e matches .inappropriateType .. then
        ⟨"EISDIR", "EISDIR: illegal operation on a directory, read"⟩
      else ⟨"", e.toString⟩
    return { opened := false, loadingError := some err }

def loadLock (root home : String) (opts : Options := {}) (install := false) : IO (Except Error State) := do
  let state ← match Lockfile.load opts (← lockInput root opts) with
    | .error e => return .error e
    | .ok state => pure state
  if !state.needsLegacy then return .ok state
  -- Legacy conversion tolerates an absent or invalid root manifest.
  let pkg ← match ← readPackage root with
    | .ok pkg => normalizedPackage root pkg
    | .error _ => pure (.obj [])
  return Legacy.convert ⟨root, home⟩ pkg state install

end Vnpm.Runtime
