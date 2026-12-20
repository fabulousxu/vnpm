import Vnpm.Lockfile.Serialize
import Vnpm.Runtime.Write

namespace Vnpm.Runtime

open Lockfile

/-- Write only the npm lock. The caller supplies the bytes it inspected, or
    none for a new file. Recheck before overwriting existing content. -/
def savePackageLock (root cwd : String) (s : State) (expected : Option String)
    (format := Format.inferLayout) : IO (List String) := do
  let file := System.FilePath.mk root / s.options.filename
  let text := stringify s format
  match expected with
  | none => replaceFile file none text none
  | some raw => updateFile file raw text
  return warnings s (Config.Path.relative cwd file.toString)

end Vnpm.Runtime
