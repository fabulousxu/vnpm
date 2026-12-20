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
    return { Lockfile.parse raw with hasYarn := !yarn.isEmpty }
  catch e =>
    let err := if e matches .inappropriateType .. then
        ⟨"EISDIR", "EISDIR: illegal operation on a directory, read"⟩
      else ⟨"", e.toString⟩
    return { opened := false, loadingError := some err }

end Vnpm.Runtime
