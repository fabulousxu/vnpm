import Vnpm.Api.ArbIdealLocator
import Vnpm.Api.ArbSpec

namespace Vnpm.Api.ArbIdealDamaged
open Package ArbIdealLocator

/-- Loose semver discards non-comparator words. A number in prose
    can thus yield a range, but never a file or Git source. -/
def inert (value : String) : Except Spec.Error Spec.Result → Bool
  | .error e => e.code == "EINVALIDTAGNAME"
  | .ok ⟨_,.registry (.range _)⟩ => (SemVer.Range.parse value).isNone
  | .ok _ => false

/-- A nonempty, unparseable piece of text in a dist record. Never
    interpret it as a path, alias, URL, absent field or alternate spec. -/
def damaged (value : String) : Bool :=
  value.contains ' ' && !value.contains '/' && !value.contains '\\' && !value.contains ':' &&
  value.toList.all (fun ch => ch.toNat ≥ 32 && ch.toNat != 127) &&
  (Registry.Address.parse value).isNone &&
  match Spec.parseRequest value with
  | .error _ => false
  | .ok req =>
    !req.rawSpec.toLower.startsWith "npm:" &&
    inert value (Spec.resolveRequest ⟨"/","/"⟩ req)

/-- Preserve the explicit field in the tree for reify's damaged-node
    branch. No resolved download address is returned to the caller. -/
def inspect (verify : Bool) (name wanted : String) (times raw : Json) (keys : List Json) : Result := do
  if verify || !damaged (locator raw) then
    return ← ArbIdealLocator.inspect verify name wanted times raw keys
  let target ← Packument.target name wanted
  let some versions := keys.mapM Json.string? | throw invalid
  PackRegistry.validate name raw versions
  return .arr [.null,.arr (PackRegistry.edits target times raw)]

def plan : Json → Result
  | .arr [.bool verify,.str name,.str wanted,times,.obj raw,.arr keys] =>
    inspect verify name wanted times (.obj raw) keys
  | _ => .error invalid

end Vnpm.Api.ArbIdealDamaged
