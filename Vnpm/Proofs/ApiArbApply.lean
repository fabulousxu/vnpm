import Vnpm.Api.ArbApply
import Vnpm.Proofs.Extensions

namespace Vnpm.Api.ArbApply
open Package.Extensions

theorem controlled_field (data : Json) (ok : valid data = true) (k : String) (v : Json)
    (mem : (k,v) ∈ data.fields) : k ∈ fields := by
  have h := List.all_eq_true.mp (Bool.and_eq_true_iff.mp ok).2 (k,v) mem
  by_cases m : k = "peerDependenciesMeta"
  · subst k
    simp [fields]
  · simp [validField,m] at h
    exact h.1

theorem valid_request {key : String} {pkg ext out : Json} (ok : apply key pkg ext = .ok out) :
    valid pkg = true ∧ valid ext = true := by
  cases hp : valid pkg <;> cases he : valid ext <;>
    simp [apply,hp,he,throw,throwThe,MonadExceptOf.throw,Functor.map,Except.map] at ok ⊢

theorem duplicate (pkg value : Json) (key field name old : String)
    (existsName : existing pkg name = some old) :
    ∃ issue, insertNormal pkg key field name value = .error issue ∧
      issue.cause.code = "EEXTENSIONDUPDEP" ∧ issue.details =
        [("selector",.str key),("field",.str field),("name",.str name),("existingField",.str old)] := by
  simp [insertNormal,existsName,throw,throwThe,MonadExceptOf.throw,Functor.map,Except.map,Package.Extensions.failure,atField]

theorem normal_addition (pkg value result : Json) (key field name : String)
    (ok : insertNormal pkg key field name value = .ok result) :
    ∀ f ∈ normal, owns pkg f name = false := by
  have missing := (no_overwrite _ _ _ _ _ _ ok).1
  simpa [existing,List.find?_eq_none] using missing

theorem peer_override (pkg value : Json) (key name : String) :
    insertPeer pkg key "peerDependencies" name value =
      .ok (pkg.set "peerDependencies" ((pkg.get "peerDependencies").set name value)) := by
  simp [insertPeer,pure,Except.pure]

theorem meta_keeps_peers (pkg data : Json) (name : String) :
    owns (pkg.set "peerDependenciesMeta" data) "peerDependencies" name =
      owns pkg "peerDependencies" name := by
  simp [owns,Json.get,Json.get_set_other (show "peerDependencies" ≠ "peerDependenciesMeta" by decide)]

theorem orphan (pkg value : Json) (key name : String)
    (missing : owns pkg "peerDependencies" name = false) :
    ∃ e, insertPeer pkg key "peerDependenciesMeta" name value = .error e ∧
      e.cause.code = "EEXTENSIONORPHANMETA" ∧
      e.details = [("selector",.str key),("name",.str name)] := by
  simp [insertPeer,meta_keeps_peers,missing,throw,throwThe,MonadExceptOf.throw,Functor.map,Except.map,Package.Extensions.failure]

theorem meta_requires_peer (pkg value next : Json) (key name : String)
    (ok : insertPeer pkg key "peerDependenciesMeta" name value = .ok next) :
    owns next "peerDependencies" name = true := by
  cases hp : owns pkg "peerDependencies" name with
  | false =>
    obtain ⟨e,fail,_⟩ := orphan pkg value key name hp
    rw [fail] at ok
    contradiction
  | true =>
    simp [insertPeer,meta_keeps_peers,hp,pure,Except.pure] at ok
    subst next
    exact (meta_keeps_peers _ _ _).trans hp

theorem same_manifest (pkg : Json) (r : Rule) (result : Applied) :
    extend pkg r = .ok result ↔ applyRule pkg r = .ok result := by
  unfold extend
  cases applyRule pkg r <;> simp [Except.mapError]

theorem merge_error (pkg : Json) (r : Rule) (e : Issue)
    (failed : applyRule pkg r = .error e) : extend pkg r = .error e.cause := by
  simp [extend, failed, Except.mapError]

end Vnpm.Api.ArbApply
