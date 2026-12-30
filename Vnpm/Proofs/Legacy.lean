import Vnpm.Lockfile.Legacy
import Vnpm.Proofs.Location

namespace Vnpm.Lockfile.Legacy

open Package Graph

theorem resolve_exists {index : Index} {loc name target : String} {data : Json}
    (h : resolve index loc name = some (target, data)) :
    index.lookup target = some data := (Location.first_sound h).1

theorem unresolved_prod (data : Json) : depKey data none = "dependencies" := by
  simp [depKey, Json.get, Json.get?, Json.fields, Update.truthy]

theorem convert_done {ctx : Spec.Context} {pkg : Json} {before after : State}
    {install : Bool} (ok : convert ctx pkg before install = .ok after) :
    after.needsLegacy = false ∧ after.originalVersion = before.originalVersion ∧
    after.version = before.version := by
  unfold convert at ok
  split at ok
  · cases ok
    simp_all
  · cases h : expand ctx "" none before.data {} 1025 install with
    | error err => simp [h, bind, Except.bind] at ok
    | ok index =>
      simp [h, bind, Except.bind, pure, Except.pure] at ok
      cases ok
      simp

theorem convert_idempotent {ctx : Spec.Context} {pkg : Json} {before after : State}
    {install : Bool} (ok : convert ctx pkg before install = .ok after) : convert ctx pkg after install = .ok after := by
  have done := (convert_done ok).1
  simp only [convert, done, Bool.not_false, ↓reduceIte]
  rfl

end Vnpm.Lockfile.Legacy
