import Vnpm.Lockfile.Serialize
import Vnpm.Runtime.Write
import Vnpm.Runtime.NodePath
import Vnpm.Runtime.PackageOrder

namespace Vnpm.Runtime

open Lockfile

/-- Only property names in non-ASCII groups cross the locale boundary.
    Reuse the configured executable during reification. -/
def lockText (s : State) (format := Format.inferLayout) (node : Option String := none) :
    IO (Except String String) := do
  let data := commit s
  let names := orderNames data
  if names.isEmpty then return .ok (renderCanonical s format (canonical data))
  let exe ← match node with
    | some path => pure path
    | none => currentNode
  let order ← match ← PackageOrder.tableFor exe names with
    | .error message => return .error message
    | .ok order => pure order
  let some result := checkedCanonical order data | return .error "Incomplete lockfile ordering"
  return .ok (renderCanonical s format result)

/-- Write only the npm lock. The caller supplies the bytes it inspected, or
    none for a new file. Recheck before overwriting existing content. -/
def saveLockBytes (root cwd : String) (s : State) (expected : Option String)
    (format := Format.inferLayout) : IO (List String × String) := do
  let file := System.FilePath.mk root / s.options.filename
  let text ← match ← lockText s format with
    | .error reason => throw (IO.userError reason)
    | .ok text => pure text
  match expected with
  | none => replaceFile file none text none
  | some raw => updateFile file raw text
  return (warnings s (Config.Path.relative cwd file.toString),text)

def savePackageLock (root cwd : String) (s : State) (expected : Option String)
    (format := Format.inferLayout) : IO (List String) := do
  return (← saveLockBytes root cwd s expected format).1

end Vnpm.Runtime
