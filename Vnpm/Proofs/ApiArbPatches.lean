import Vnpm.Api.ArbPatches
import Vnpm.Proofs.Patches

namespace Vnpm.Api.ArbPatches
open Resolver.Patches

theorem pick_member (name version : String) (best : Selector × SemVer.Range)
    (tail : List (Selector × SemVer.Range)) (result : Selector)
    (ok : pick name version best tail = .ok result) :
    ∃ r, (result, r) ∈ best :: tail := by
  induction tail generalizing best with
  | nil =>
    simp [pick] at ok
    exact ⟨best.2, by simp [← ok]⟩
  | cons next rest ih =>
    rw [pick] at ok
    split at ok
    · obtain ⟨r, h⟩ := ih next ok
      exact ⟨r, List.mem_cons_of_mem _ h⟩
    · split at ok
      · obtain ⟨r, h⟩ := ih best ok
        refine ⟨r, ?_⟩
        simp only [List.mem_cons] at h ⊢
        exact h.imp_right Or.inr
      · contradiction

theorem incomparable (name version : String) (best next : Selector × SemVer.Range)
    (tail : List (Selector × SemVer.Range))
    (left : next.2.subset best.2 = false) (right : best.2.subset next.2 = false) :
    pick name version best (next :: tail) =
      .error (ambiguous name version best.1.key next.1.key) := by
  simp [pick,left,right]

theorem narrower (name version : String) (best next : Selector × SemVer.Range)
    (subset : next.2.subset best.2 = true) :
    pick name version best [next] = .ok next.1 := by
  simp [pick,subset]

theorem range_origin (name version : String) (s chosen : Selector) (r : SemVer.Range)
    (hit : s.range? name version = some (chosen,r)) :
    chosen = s ∧ s.name = name ∧ r.satisfies version = true := by
  simp only [Selector.range?,bind,pure,Option.bind_eq_some_iff,Option.some.injEq,Prod.mk.injEq] at hit
  obtain ⟨_, hname, _, _, _, _, _, _, _, hv, rfl, rfl⟩ := hit
  simp [guard] at hname hv
  grind

theorem selected_origin (rules : List Selector) (name version : String) (selected : Selector)
    (hit : choose rules name version = .ok (some selected)) :
    selected ∈ rules ∧ selected.name = name := by
  cases he : rules.find? (·.exact name version) with
  | some exact =>
    rw [exact_first _ _ _ _ he] at hit
    cases hit
    have h := List.find?_some he
    simp only [Selector.exact,Bool.and_eq_true,beq_iff_eq] at h
    exact ⟨List.mem_of_find?_eq_some he,h.1⟩
  | none =>
    cases hr : rules.filterMap (·.range? name version) with
    | nil =>
      rw [fallback _ _ _ he hr] at hit
      have h := Except.ok.inj hit
      have hn := List.find?_some h
      simp only [Bool.and_eq_true,beq_iff_eq] at hn
      exact ⟨List.mem_of_find?_eq_some h,hn.1⟩
    | cons first rest =>
      cases hp : pick name version first rest with
      | error e => simp [choose,he,hr,hp,bind,Except.bind] at hit
      | ok best =>
        simp [choose,he,hr,hp,bind,Except.bind,pure,Except.pure] at hit
        subst selected
        obtain ⟨r,h⟩ := pick_member _ _ _ _ _ hp
        rw [← hr] at h
        obtain ⟨s,member,found⟩ := List.mem_filterMap.mp h
        obtain ⟨rfl,hn,_⟩ := range_origin _ _ _ _ _ found
        exact ⟨member,hn⟩

theorem winner_origin (rules : List Selector) (name version : String) (payload : Json)
    (nonempty : payload ≠ .null) (ok : winner rules name version = .ok payload) :
    ∃ s ∈ rules, s.name = name ∧ s.path = payload := by
  cases h : choose rules name version with
  | error e => simp [winner,h,Except.mapError,bind,Except.bind] at ok
  | ok chosen =>
    cases chosen with
    | none => simp [winner,h,Except.mapError,bind,Except.bind,pure,Except.pure] at ok; exact (nonempty ok.symm).elim
    | some s =>
      have hs := selected_origin _ _ _ _ h
      exact ⟨s,hs.1,hs.2,by simpa [winner,h,Except.mapError,bind,Except.bind,pure,Except.pure] using ok⟩

theorem applicable_origin (rules : List Selector) (name version : String)
    (list : List Json) (out : applicable rules name version = .arr list)
    (entry : Json) (mem : entry ∈ list) :
    ∃ s ∈ rules, s.path = entry ∧ s.name = name ∧
      ∃ r, s.range? name version = some (s, r) ∧ r.satisfies version = true := by
  simp only [applicable,Json.arr.injEq] at out
  subst list
  obtain ⟨⟨s,r⟩,selected,payload⟩ := List.mem_map.mp mem
  obtain ⟨original,member,h⟩ := List.mem_filterMap.mp selected
  obtain ⟨rfl,hn,hv⟩ := range_origin _ _ _ _ _ h
  exact ⟨_,member,payload,hn,r,h,hv⟩

theorem subset_compare (left right : String) (a b : SemVer.Range)
    (ha : SemVer.Range.parse left true = some a) (hb : SemVer.Range.parse right true = some b) :
    plan (.arr [.str "subset",.str left,.str right]) = .ok (.bool (a.subset b)) := by
  simp [plan,subset,ha,hb,bind,pure,Except.bind,Except.pure]

theorem reject_unused (rules : List Selector) (rm : List String)
    (s : Selector) (unclaimed : s ∈ rules) (keep : s.name ∉ rm) :
    (unused rules rm false).isOk = false := by
  simp [unused,rejects_unused {} _ _ s unclaimed keep,Except.isOk,Except.toBool]

theorem notices_only_removed (rules : List Selector) (rm : List String)
    (result : List Json) (ok : notices rules rm = .ok (.arr result))
    (entry : Json) (member : entry ∈ result) :
    ∃ s ∈ rules, s.name ∈ rm ∧ entry = .arr [.str s.key,.str (removalNotice s)] := by
  simp [notices,finish,Except.mapError,bind,Except.bind,pure,Except.pure,
    List.partition_eq_filter_filter] at ok
  subst result
  simp at member
  grind

end Vnpm.Api.ArbPatches
