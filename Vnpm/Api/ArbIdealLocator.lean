import Vnpm.Api.PackRegistry
import Vnpm.Api.ArbIdealFetch

namespace Vnpm.Api.ArbIdealLocator
open Package

/-- Registry metadata can contain Git's colon-separated SSH spelling,
    which is not an HTTP archive URL. Require an actual Git spec with
    a replayable request. No file path or executable is produced here. -/
def ssh (value : String) : Bool :=
  value.startsWith "git+ssh://" && !value.contains '\x00' &&
    match Spec.parse ⟨"/","/"⟩ value with
    | .ok spec => spec.type == "git" && PackInput.replay ⟨"/","/"⟩ spec
    | .error _ => false

def locator (raw : Json) := (raw.get "dist").text "tarball"

/-- Only the dependency metadata reader uses this compatibility case.
    The ordinary pack and verification plans stay on the HTTP path. -/
def inspect (verify : Bool) (name wanted : String) (times raw : Json) (keys : List Json) : Result := do
  if verify || !ssh (locator raw) then
    return ← PackRegistry.plan (.arr [.str name,.str wanted,times,raw,.arr keys])
  let target ← Packument.target name wanted
  let some versions := keys.mapM Json.string? | throw invalid
  PackRegistry.validate name raw versions
  return .arr [.str (locator raw),.arr (PackRegistry.edits target times raw)]

def plan : Json → Result
  | .arr [.bool verify,.str name,.str wanted,times,.obj raw,.arr keys] =>
    inspect verify name wanted times (.obj raw) keys
  | _ => .error invalid

end Vnpm.Api.ArbIdealLocator
