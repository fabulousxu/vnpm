import Vnpm.Api.PackRegistry

namespace Vnpm.Api.ArbIdealMissing

/-- Only dependency resolution can retain an incomplete registry response
    between a speculative read and placement. A missing version must reach
    the candidate's load-failure branch. All other cases retain the normal
    manifest inspection, including every verification request. -/
def incomplete (verify : Bool) (name : String) (raw : Json) : Bool :=
  !verify && raw.text "name" == name && !Package.Update.truthy (raw.get "version")

/-- Cache edits concern the caller's original metadata object. The other
    value is the entire record sent to the candidate. It cannot supply a
    version, download address, dependency list or lifecycle commands. -/
def record (name : String) : Json := .obj [("name",.str name)]

def check (verify : Bool) (name wanted : String) (times raw : Json) : Result := do
  if !incomplete verify name raw then return .null
  let target ← Packument.target name wanted
  return .arr [record name,.arr (PackRegistry.edits target times raw)]

def plan : Json → Result
  | .arr [.bool verify,.str name,.str wanted,times,.obj raw] =>
    check verify name wanted times (.obj raw)
  | _ => .error invalid

end Vnpm.Api.ArbIdealMissing
