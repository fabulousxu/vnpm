import Vnpm.Runtime.Api

namespace Vnpm.Graph.Funding

theorem already_claimed (acc : List Child × Progress) (n : Child) (h : n.key ∈ acc.2.seen) :
    claim acc n = acc := by
  simp [claim,Progress.visit,Std.HashSet.contains_iff_mem.mpr h]

theorem first_claim (acc : List Child × Progress) (n : Child) (h : n.key ∉ acc.2.seen) :
    claim acc n = (n :: acc.1, ⟨acc.2.seen.insert n.key,acc.2.count + if n.funded then 1 else 0⟩) := by
  simp [claim,Progress.visit,Std.HashSet.contains_iff_mem,h]

def Claimed (p : Progress) (acc : List Child × Progress) : Prop :=
  (acc.1.map Child.key).Nodup ∧
  (∀ k ∈ acc.1.map Child.key, k ∈ acc.2.seen ∧ k ∉ p.seen) ∧
  acc.2.count = p.count + (acc.1.filter Child.funded).length

theorem claim_step (p : Progress) (acc : List Child × Progress) (n : Child)
    (h : Claimed p acc) (keep : ∀ k ∈ p.seen, k ∈ acc.2.seen) :
    Claimed p (claim acc n) := by
  by_cases prior : n.key ∈ acc.2.seen
  · rwa [already_claimed _ _ prior]
  rw [first_claim _ _ prior]
  obtain ⟨unique,tracked,count⟩ := h
  constructor
  · exact List.nodup_cons.mpr ⟨fun mem => prior (tracked _ mem).1,unique⟩
  constructor
  · intro k member
    simp only [List.map_cons,List.mem_cons] at member
    rcases member with rfl | mem
    · exact ⟨by simp,fun mem => prior (keep _ mem)⟩
    · exact ⟨Std.HashSet.mem_insert.mpr (.inr (tracked _ mem).1),(tracked _ mem).2⟩
  · cases hf : n.funded <;> simp [hf,count,Nat.add_assoc]

theorem claim_members (acc : List Child × Progress) (n : Child) (k : String) :
    k ∈ (claim acc n).2.seen ↔ k ∈ acc.2.seen ∨ k = n.key := by
  by_cases prior : n.key ∈ acc.2.seen
  · rw [already_claimed _ _ prior]
    exact ⟨Or.inl,fun h => h.elim id (fun e => e.symm ▸ prior)⟩
  rw [first_claim _ _ prior]
  simp only [Std.HashSet.mem_insert,beq_iff_eq]
  rw [or_comm,eq_comm (a := n.key)]

theorem claim_all (p : Progress) (cs : List Child) (acc : List Child × Progress)
    (h : Claimed p acc) (keep : ∀ k ∈ p.seen, k ∈ acc.2.seen) :
    Claimed p (cs.foldl claim acc) ∧
    ∀ k, k ∈ (cs.foldl claim acc).2.seen ↔ k ∈ acc.2.seen ∨ k ∈ cs.map Child.key := by
  induction cs generalizing acc with
  | nil => exact ⟨h,by simp⟩
  | cons n cs ih =>
    obtain ⟨next,seen⟩ := ih (claim acc n) (claim_step _ _ n h keep)
      (fun k old => (claim_members _ _ _).mpr (.inl (keep k old)))
    refine ⟨next,fun k => ?_⟩
    simp only [List.foldl_cons,seen,claim_members,List.map_cons,List.mem_cons,or_assoc]

/-- Every immediate child has been marked before recursion. Count only
    the funded first occurrences, even when two distinct keys print under
    the same package name or an input edge points back to its caller. -/
theorem siblings_spec (p : Progress) (cs : List Child) :
    Claimed p (siblings cs p) ∧
    ∀ k, k ∈ (siblings cs p).2.seen ↔ k ∈ p.seen ∨ k ∈ cs.map Child.key := by
  obtain ⟨⟨unique,tracked,count⟩,members⟩ := claim_all p cs ([],p)
    (by simp [Claimed]) (by simp)
  refine ⟨⟨?_,?_,?_⟩,members⟩
  · simp only [siblings,List.map_reverse,List.Nodup,List.pairwise_reverse]
    exact List.Pairwise.imp (fun h => Ne.symm h) unique
  · simpa only [siblings,List.map_reverse,List.mem_reverse] using tracked
  · simpa only [siblings,List.filter_reverse,List.length_reverse] using count

end Vnpm.Graph.Funding

namespace Vnpm.Api.Funding.Tree

open Graph.Funding

theorem outside_scope (s : Source) (allowed : Graph.Locations) (id : String)
    (nonempty : allowed.isEmpty = false) (out : id ∉ allowed) :
    child s allowed id = none := by
  simp [child,nonempty,Std.HashSet.contains_iff_mem,out,guard]

theorem funded_row (s : Source) (allowed : Graph.Locations) (id : String) (n : Child)
    (h : child s allowed id = some n) (funded : n.funded = true) :
    ∃ r, s.nodes[id]? = some r ∧ r.present = true ∧ valid r.funding = true ∧
      n.key = r.name ++ r.version := by
  unfold child at h
  simp only [guard] at h
  split at h
  · cases row : s.nodes[id]? with
    | none => simp [row] at h
    | some r =>
      cases ok : r.present <;> simp [row,ok] at h
      · contradiction
      subst n
      exact ⟨r,rfl,ok,funded,rfl⟩
  · contradiction

theorem table_size (g sub : Group) (n : Child) (table : Array Json) :
    (record g n sub table).2.size = table.size + if n.funded then 1 else 0 := by
  cases hf : n.funded <;> simp [record,hf]

theorem promote_unfunded (g sub : Group) (n : Child) (table : Array Json)
    (h : n.funded = false) :
    (record g n sub table).1.trailing = combine g.trailing sub.entries ∧
      (record g n sub table).2 = table := by
  simp [record,h,promote,Level.promote]

theorem count_alone (s : Source) (r : Row) (g : Group) (p : Progress) (table : Array Json)
    (count : s.countOnly = true) :
    result s r g p table = .arr [.num p.count] := by
  simp [result,count]

end Vnpm.Api.Funding.Tree

namespace Vnpm.Api.TreeOptions

theorem cache_after_check (opts : Json) (limit : Nat) (err : String)
    (bad : Arborist.Options.check ⟨none,[],"",false,.null,none,opts.erase "saveType"⟩ = .error err) :
    (validate opts limit).1 = none ∧ (validate opts limit).2.isSome = true := by
  unfold validate
  simp only [bad]
  split <;> simp

theorem existing_cache (opts : Json) (limit : Nat)
    (cache : Package.Update.truthy ((opts.erase "saveType").get "packumentCache") = true) :
    (validate opts limit).1 = none := by
  simp only [validate,Arborist.Options.flag,cache,↓reduceIte]
  split <;> split <;> rfl

end Vnpm.Api.TreeOptions
