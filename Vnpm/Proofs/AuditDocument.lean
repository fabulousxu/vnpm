import Vnpm.Proofs.AuditGraph

namespace Vnpm.Runtime.AuditGraph

open Config Vnpm.Audit Registry

variable {cfg : Layers} {groups : Bulk.Groups} {c : Cache} {name : String}
  {req : Package.Spec.Request} {full : Bool} {k : String} {hit : Option Json}

theorem lookup_selection (h : select cfg groups c name = some (.lookup req full k hit)) :
    c.docs[name]? = none ∧ requested groups name = some req ∧
    full = (ReleasePolicy.cutoff cfg 0).isSome ∧ k = documentKey cfg req full ∧
    c.documents[k]? = hit := by
  cases hm : c.docs[name]? <;> cases hr : requested groups name <;> simp [select,hm,hr] at h ⊢
  rcases h with ⟨r,f,key,doc⟩
  subst req full k
  exact ⟨rfl,rfl,rfl,doc⟩

theorem scoped_lookup (h : select cfg groups c name = some (.lookup req full k hit)) :
    name ∈ groups ∧ req.name = some name :=
  request_scope _ _ _ (lookup_selection h).2.1

theorem reuse {doc : Json} (h : c.docs[name]? = some doc) (cfg : Layers) (groups : Bulk.Groups) :
    select cfg groups c name = some (.memo doc) := by
  simp [select,h]

theorem no_request (off : name ∉ groups) (empty : c.docs[name]? = none) (cfg : Layers) :
    select cfg groups c name = none := by
  cases hr : requested groups name with
  | none => simp [select,empty,hr]
  | some req => exact False.elim (off (request_scope _ _ _ hr).1)

theorem wait_exact (h : select cfg groups c name = some (.lookup req full k hit)) :
    (Document.lookup req full k hit).waits = true ↔ c.documents[k]? = none := by
  rw [(lookup_selection h).2.2.2.2]
  cases hit <;> simp [Document.waits]

theorem event_exact (h : select cfg groups c name = some (.lookup req full k hit)) :
    (Document.lookup req full k hit).lookupEvent =
      some (FetchLog.lookup (documentKey cfg req full) c.documents[k]?.isSome) := by
  rw [(lookup_selection h).2.2.2.2, ← (lookup_selection h).2.2.2.1]
  rfl

theorem cache_formats_distinct (cfg : Layers) (r s : Package.Spec.Request) :
    documentKey cfg r true ≠ documentKey cfg s false := by
  intro h
  have head := congrArg (fun k : String => k.toList.head?) h
  simp [documentKey, Metadata.key, String.toList_append] at head

end Vnpm.Runtime.AuditGraph
