import Vnpm.Api.PackRegistry
import Vnpm.Proofs.RegistrySignature
import Vnpm.Proofs.ApiMembership

namespace Vnpm.Api.PackRegistry

open Registry Package

theorem checked_identity (name : String) (raw : Json) (keys : List String)
    (ok : validate name raw keys = .ok ()) :
    Audit.Signatures.identity (ident name raw) raw = .ok () ∧
    keys ≠ [] ∧ ∀ k ∈ keys, k = raw.text "version" := by
  simp only [validate] at ok
  split at ok
  · split at ok <;> contradiction
  · rename_i valid
    split at ok
    · contradiction
    · rename_i approved
      simp at approved
      exact ⟨valid,approved⟩

theorem exact_name (name : String) (raw : Json) (keys : List String)
    (ok : validate name raw keys = .ok ()) :
    raw.text "name" = name ∧
    (Update.truthy (raw.get "_id") = true →
     raw.text "_id" = raw.text "name" "undefined" ++ "@" ++ raw.text "version" "undefined") := by
  obtain ⟨valid,_,_⟩ := checked_identity _ _ _ ok
  obtain ⟨actual,_,old⟩ := Audit.Signatures.identity_bound _ _ valid
  exact ⟨actual,old⟩

theorem conflicting_slots (name : String) (raw : Json) (keys : List String)
    (a b : String) (ha : a ∈ keys) (hb : b ∈ keys) (diff : a ≠ b) :
    validate name raw keys ≠ .ok () := by
  intro ok
  have same := (checked_identity _ _ _ ok).2.2
  exact diff ((same a ha).trans (same b hb).symm)

theorem source_url (raw : Json) (url : String) (ok : address raw = .ok url) :
    ((raw.get "dist").get "tarball").string? = some url ∧ ∃ dest, Address.parse url = some dest := by
  unfold address at ok
  split at ok
  · rename_i found
    split at ok
    · rename_i endpoint
      cases ok
      exact ⟨found,_,endpoint⟩
    · contradiction
  · contradiction

theorem missing_dist (raw : Json) (absent : raw.get "dist" = .null) :
    ∀ url, address raw ≠ .ok url := by
  intro url ok
  have first := (source_url _ _ ok).1
  rw [absent] at first
  contradiction

theorem validated (target : Spec.Request) (times raw : Json) (keys : List String) (reply : Json)
    (ok : inspect target times raw keys = .ok reply) :
    ∃ name url, target.name = some name ∧ validate name raw keys = .ok () ∧ address raw = .ok url ∧
      reply = .arr [.str url,.arr (edits target times raw)] := by
  unfold inspect at ok
  split at ok
  · rename_i name named
    simp only [bound_success] at ok
    obtain ⟨_,checked,url,found,output⟩ := ok
    cases output
    exact ⟨name,url,named,checked,found,rfl⟩
  · contradiction

theorem approval (target : Spec.Request) (times raw : Json) (keys : List String) (reply : Json)
    (ok : inspect target times raw keys = .ok reply) :
    target.name = some (raw.text "name") ∧ keys ≠ [] ∧ ∀ key ∈ keys, key = raw.text "version" := by
  obtain ⟨name,_,req,valid,_,_⟩ := validated _ _ _ _ _ ok
  rw [(exact_name name raw keys valid).1]
  exact ⟨req,(checked_identity _ _ _ valid).2⟩

theorem downloaded (target : Spec.Request) (times raw : Json) (keys : List String) (url : String) (actions : Json)
    (ok : inspect target times raw keys = .ok (.arr [.str url,actions])) :
    ((raw.get "dist").get "tarball").string? = some url ∧
      (∃ dest, Address.parse url = some dest) ∧ actions = .arr (edits target times raw) := by
  obtain ⟨_,_,_,_,found,output⟩ := validated _ _ _ _ _ ok
  cases output
  exact ⟨(source_url _ _ found).1,(source_url _ _ found).2,rfl⟩

end Vnpm.Api.PackRegistry
