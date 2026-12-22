import Vnpm.Lifecycle.Review

namespace Vnpm.Lifecycle.Review

open Graph ScriptIdentity

theorem pending_unreviewed {o : Options} {t : Tree} {n : Node} {s : Subject}
    (h : pending o t n s) :
    AllowScripts.verdict s o.entries = none ∧ n.isRoot = false ∧ n.workspace = false ∧
    n.isLink = false ∧ s.bundled = false ∧ ¬ n.location ∈ o.inert := by
  simp [pending,candidate,included] at h
  grind

theorem ignored_excluded (o : Options) (t : Tree) (n : Node) (s : Subject)
    (hi : o.ignore) (hn : o.includeIgnored = false) : pending o t n s = false := by
  simp [pending,enabled,hi,hn]

theorem retained (ctx : Package.Spec.Context) (entries : List Entry) (policy : Json.Fields)
    (k : String) (v : Json) :
    (k,v) ∈ (prune ctx entries policy).1 ↔
      (k,v) ∈ policy ∧ reason ctx entries k v = none := by
  induction policy with
  | nil => simp [prune]
  | cons pair rest ih =>
    rcases pair with ⟨key,value⟩
    cases h : reason ctx entries key value <;>
      simp [prune,h] at ih ⊢ <;> grind

theorem removed (ctx : Package.Spec.Context) (entries : List Entry) (policy : Json.Fields)
    (k : String) (v : Json) (why : Reason) :
    (⟨k,v,why⟩ : Removal) ∈ (prune ctx entries policy).2 ↔
      (k,v) ∈ policy ∧ reason ctx entries k v = some why := by
  induction policy with
  | nil => simp [prune]
  | cons pair rest ih =>
    rcases pair with ⟨key,value⟩
    cases h : reason ctx entries key value <;>
      simp [prune,h] at ih ⊢ <;> grind

theorem live_preserved {ctx : Package.Spec.Context} {entries : List Entry}
    {policy : Json.Fields} {k : String} {v : Json} {e : Entry}
    (mem : (k,v) ∈ policy) (found : e ∈ entries)
    (matched : matchesKey e.identity k (v == .bool false)) (nonempty : e.scripts ≠ []) :
    (k,v) ∈ (prune ctx entries policy).1 := by
  refine (retained ctx entries policy k v).mpr ⟨mem,?_⟩
  have hit : e ∈ entries.filter (fun a => matchesKey a.identity k (v == .bool false)) :=
    List.mem_filter.mpr ⟨found,matched⟩
  have live := List.ne_nil_of_mem hit
  simp [reason,live]
  grind

end Vnpm.Lifecycle.Review
