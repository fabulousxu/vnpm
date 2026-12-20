import Vnpm.Resolver.Requests

namespace Vnpm.Resolver.Requests

open Graph Package

theorem names_only (ctx : Spec.Context) (raw : String) (update : Bool)
    (ok : checkName ctx raw update = .ok ()) :
    ∃ p, Spec.parse ctx raw = .ok p ∧ p.request.name = some raw := by
  cases h : Spec.parse ctx raw with
  | error e => simp [checkName, h, Except.mapError, bind, Except.bind] at ok
  | ok arg =>
    refine ⟨arg, rfl, ?_⟩
    simp [checkName, h, Except.mapError, bind, Except.bind, throw, throwThe, MonadExceptOf.throw] at ok
    split at ok <;> simp_all

theorem tag_resolved (target : Node) (p : Spec.Result) (doc : Json) (name version : String)
    (kind : p.type = "tag") (ok : resolvedSpec target p doc = .ok (name, version)) :
    version = doc.text "version" ∧ version ≠ "" := by
  unfold resolvedSpec at ok
  dsimp only at ok
  split at ok
  · contradiction
  simp [kind, pure, Except.pure] at ok
  split at ok
  · contradiction
  · simp_all

theorem unchanged_iff (c : Change) :
    c.mutates = false ↔ c.add = [] ∧ c.remove = [] ∧ c.updateAll = false ∧ c.update = [] := by
  simp [Change.mutates, and_assoc]

end Vnpm.Resolver.Requests
