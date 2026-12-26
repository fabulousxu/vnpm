import Vnpm.Proofs.Manifests

namespace Vnpm.Runtime.DocumentCache

open Api.ArbPackumentCache

def total (slots : List Slot) : Nat := (slots.map Slot.weight).sum

theorem touch_perm (order : List Slot) (key : String) :
    (touch order key).Perm order := by
  unfold touch
  rw [List.partition_eq_filter_filter]
  exact List.filter_append_perm _ _

theorem touch_total (order : List Slot) (key : String) :
    total (touch order key) = total order :=
  ((touch_perm order key).map Slot.weight).sum_nat

theorem touch_head (order : List Slot) (s : Slot) (found : s ∈ order)
    (unique : (order.map Slot.key).Nodup) :
    (touch order s.key).head? = some s := by
  induction order with
  | nil => simp at found
  | cons a rest ih =>
    simp only [List.map_cons, List.nodup_cons] at unique
    rcases List.mem_cons.mp found with eq | later
    · subst a
      simp [touch, List.partition_eq_filter_filter]
    · have ne : a.key ≠ s.key := fun h => unique.1 (List.mem_map.mpr ⟨s, later, h.symm⟩)
      have prev := ih later unique.2
      simp only [touch, List.partition_eq_filter_filter] at prev ⊢
      have yes : s ∈ rest.filter (·.key == s.key) := by simp [later]
      cases e : rest.filter (·.key == s.key) with
      | nil => simp [e] at yes
      | cons b tail =>
        simp [e] at prev
        simp [e, ne, prev]

theorem fit_partition (capacity : Nat) (order : List Slot) :
    (fit capacity order).1 ++ (fit capacity order).2 = order := by
  induction order generalizing capacity with
  | nil => rfl
  | cons s xs ih =>
    by_cases h : s.weight ≤ capacity <;> simp [fit, h, ih]

theorem fit_total (capacity : Nat) (order : List Slot) :
    total (fit capacity order).1 ≤ capacity := by
  induction order generalizing capacity with
  | nil => simp [total, fit]
  | cons s xs ih =>
    specialize ih (capacity - s.weight)
    by_cases h : s.weight ≤ capacity
    · simp [total, fit, h] at ih ⊢
      omega
    · simp [total, fit, h]

/-- The rejected suffix begins precisely where the budget is exhausted. -/
theorem first_overflow (capacity : Nat) (order : List Slot) (s : Slot) (tail : List Slot)
    (rejected : (fit capacity order).2 = s :: tail) :
    capacity < total (fit capacity order).1 + s.weight := by
  induction order generalizing capacity with
  | nil => simp [fit] at rejected
  | cons a xs ih =>
    by_cases h : a.weight ≤ capacity
    · simp [fit, h] at rejected
      have step := ih (capacity - a.weight) rejected
      simp [total, fit, h] at step ⊢
      omega
    · simp [fit, h] at rejected
      rcases rejected with ⟨rfl, rfl⟩
      simpa [fit, h, total] using Nat.lt_of_not_ge h

theorem fits_all (capacity : Nat) (order : List Slot) (fits : total order ≤ capacity) :
    fit capacity order = (order, []) := by
  induction order generalizing capacity with
  | nil => rfl
  | cons s xs ih =>
    have size : total (s :: xs) = s.weight + total xs := by simp [total]
    rw [size] at fits
    have enough : s.weight ≤ capacity := by omega
    have rest : total xs ≤ capacity - s.weight := by omega
    simp [fit, enough, ih _ rest]

theorem plan_limit (heap : Nat) (order : List Slot) (key : String) (bytes : Nat) :
    total (plan heap order key bytes).order ≤ heap / 4 := by
  unfold plan
  dsimp only
  apply fit_total

theorem admissible_iff (heap bytes : Nat) :
    admissible heap bytes = true ↔ 0 < bytes ∧ bytes < 1000000 ∧ estimate bytes ≤ heap / 8 := by
  rw [admissible, Bool.and_eq_true, Bool.and_eq_true, decide_eq_true_eq, decide_eq_true_eq,
    decide_eq_true_eq, (one_entry heap).1, and_assoc]
  rfl

theorem plan_newest (heap bytes : Nat) (order : List Slot) (key : String)
    (yes : admissible heap bytes = true) :
    (plan heap order key bytes).order.head? = some ⟨key, estimate bytes⟩ := by
  have ok : estimate bytes ≤ ceiling heap := by
    rw [(one_entry heap).1]
    exact ((admissible_iff ..).mp yes).2.2
  have enough : estimate bytes ≤ budget heap := Nat.le_trans ok (Nat.div_le_self _ _)
  simp [plan, yes, fit, enough]

theorem retain_unremoved (heap bytes : Nat) (order : List Slot) (k : String) (s : Slot)
    (old : s ∈ order) (kept : s.key ∉ (plan heap order k bytes).removed) :
    s ∈ (plan heap order k bytes).order := by
  let parts := order.partition (·.key == k)
  let pending := if admissible heap bytes then ⟨k, estimate bytes⟩ :: parts.2 else parts.2
  let split := fit (budget heap) pending
  have before : s ∈ parts.1 ++ parts.2 := (touch_perm order k).mem_iff.mpr old
  have survives : s ∉ parts.1 ++ split.2.reverse :=
    fun h => kept (List.mem_map.mpr ⟨s, h, rfl⟩)
  simp only [List.mem_append, List.mem_reverse, not_or] at survives
  have other := (List.mem_append.mp before).resolve_left survives.1
  have candidate : s ∈ pending := by
    unfold pending
    split <;> simp [other]
  have partitioned : s ∈ split.1 ++ split.2 := by
    rw [fit_partition]
    exact candidate
  exact (List.mem_append.mp partitioned).resolve_right survives.2

/-- Each previous key is removed before insertion. Thus a retained slot
    belongs either to the inserted document or to a surviving old key. -/
theorem plan_entries (heap bytes : Nat) (order : List Slot) (k : String)
    (unique : (order.map Slot.key).Nodup) :
    let p := plan heap order k bytes
    (p.order.map Slot.key).Nodup ∧ ∀ s ∈ p.order,
      (s = ⟨k, estimate bytes⟩ ∧ admissible heap bytes = true) ∨
      (s ∈ order ∧ k ≠ s.key ∧ s.key ∉ p.removed) := by
  let parts := order.partition (·.key == k)
  let pending := if admissible heap bytes then ⟨k, estimate bytes⟩ :: parts.2 else parts.2
  let split := fit (budget heap) pending
  have rest : ∀ s ∈ parts.2, s ∈ order ∧ k ≠ s.key := by
    simp [parts, List.partition_eq_filter_filter]
    grind
  have noOld : k ∉ parts.2.map Slot.key := by
    intro h
    obtain ⟨s, old, eq⟩ := List.mem_map.mp h
    exact (rest _ old).2 eq.symm
  have distinct : (parts.2.map Slot.key).Nodup := by
    unfold parts
    rw [List.partition_eq_filter_filter]
    exact (List.filter_sublist.map _).nodup unique
  have all : (pending.map Slot.key).Nodup := by
    unfold pending
    split <;> simp [distinct, noOld]
  have both : (split.1.map Slot.key ++ split.2.map Slot.key).Nodup := by
    rw [← List.map_append, fit_partition]
    exact all
  obtain ⟨kept, _, separate⟩ := List.nodup_append.mp both
  refine ⟨kept, ?_⟩
  intro s present
  have was : s ∈ pending := by
    rw [← fit_partition (budget heap) pending]
    exact List.mem_append_left _ present
  have source : (s = ⟨k, estimate bytes⟩ ∧ admissible heap bytes = true) ∨ s ∈ parts.2 := by
    unfold pending at was
    split at was
    · rename_i yes
      simpa [yes] using was
    · exact Or.inr was
  rcases source with put | old
  · exact Or.inl put
  · obtain ⟨prior, ne⟩ := rest s old
    refine Or.inr ⟨prior, ne, ?_⟩
    change s.key ∉ (parts.1 ++ split.2.reverse).map Slot.key
    intro removed
    obtain ⟨victim, mem, eq⟩ := List.mem_map.mp removed
    rcases List.mem_append.mp mem with replaced | dropped
    · have same : victim.key = k := by
        simp [parts, List.partition_eq_filter_filter] at replaced
        exact replaced.2
      exact ne (same.symm.trans eq)
    · exact separate s.key (List.mem_map.mpr ⟨s, present, rfl⟩) victim.key
        (List.mem_map.mpr ⟨victim, List.mem_reverse.mp dropped, rfl⟩) eq.symm

theorem total_filter_le (order : List Slot) (predicate : Slot → Bool) :
    total (order.filter predicate) ≤ total order := by
  induction order with
  | nil => simp
  | cons a xs ih =>
    have step (tail : List Slot) : total (a :: tail) = a.weight + total tail := by simp [total]
    rw [List.filter_cons, step]
    split
    · rw [step]
      exact Nat.add_le_add_left ih _
    · omega

end Vnpm.Runtime.DocumentCache

namespace Vnpm.Runtime.Manifests

open DocumentCache

theorem record_bound (j : Journal) (heap : Nat) (k : String) (doc : Json) :
    total (j.record heap k doc).2.order ≤ heap / 4 :=
  plan_limit heap j.order k (documentSize doc)

theorem record_key (j : Journal) (heap : Nat) (k : String) (doc : Json) :
    (j.record heap k doc).2.documents[k]? =
      if admissible heap (documentSize doc) then some doc else none := by
  unfold Journal.record
  dsimp only
  have status : (plan heap j.order k (documentSize doc)).insert = admissible heap (documentSize doc) := rfl
  rw [status]
  split
  · rename_i allowed
    have sizes := (admissible_iff ..).mp allowed
    exact remember_known _ k doc sizes.1 sizes.2.1
  · simp

private theorem eraseKeys (docs : Graph.Map Json) (removed : List String) (other : String) :
    (removed.foldl (fun m k => m.erase k) docs)[other]? =
      if other ∈ removed then none else docs[other]? := by
  induction removed generalizing docs with
  | nil => simp
  | cons x xs ih =>
    rw [List.foldl_cons, ih, Std.HashMap.getElem?_erase]
    simp only [List.mem_cons, beq_iff_eq]
    grind

theorem record_other (j : Journal) (heap : Nat) (k other : String) (doc : Json) (ne : k ≠ other) :
    let outcome := j.record heap k doc
    outcome.2.documents[other]? = if other ∈ outcome.1.2 then none else j.documents[other]? := by
  unfold Journal.record
  dsimp only
  split
  · rw [remember_other _ _ _ _ ne, eraseKeys]
  · simp [Std.HashMap.getElem?_erase, ne, eraseKeys]

theorem forget_key (j : Journal) (k : String) :
    (j.forget k).2.documents[k]? = none ∧ (j.forget k).1 = j.documents.contains k := by
  unfold Journal.forget
  split
  · rename_i present
    simp [present]
  · rename_i absent
    have miss : j.documents[k]? = none := by
      simpa [Std.HashMap.contains_eq_isSome_getElem?, -Std.HashMap.isSome_getElem?_eq_contains] using absent
    simp [miss, absent]

/-- Every document in the executable hash map is charged its actual estimate.
    Payload size is an upstream accounting rule, not a process RSS bound. -/
def Accounted (j : Journal) : Prop :=
  ∀ k doc, j.documents[k]? = some doc → (⟨k, estimate (documentSize doc)⟩ : Slot) ∈ j.order

theorem empty_accounted : Accounted {} := by
  intro k doc
  simp

theorem touch_accounted (j : Journal) (k : String) (ok : Accounted j) :
    Accounted (j.touch k) := by
  intro key doc present
  exact (touch_perm j.order k).mem_iff.mpr (ok key doc present)

theorem forget_accounted (j : Journal) (k : String) (ok : Accounted j) :
    Accounted (j.forget k).2 := by
  intro key doc present
  by_cases equal : k = key
  · subst key
    rw [(forget_key j k).1] at present
    contradiction
  unfold Journal.forget at *
  split at present
  · rename_i found
    simp [found, Std.HashMap.getElem?_erase, equal] at present ⊢
    exact ⟨ok key doc present, Ne.symm equal⟩
  · rename_i missing
    simp [missing] at present ⊢
    exact ok key doc present

theorem record_accounted (j : Journal) (heap : Nat) (k : String) (value : Json) (ok : Accounted j) :
    Accounted (j.record heap k value).2 := by
  intro key doc present
  by_cases equal : k = key
  · subst key
    rw [record_key] at present
    split at present
    · rename_i accepted
      have same := Option.some.inj present
      subst doc
      exact List.mem_of_head? (plan_newest heap _ j.order k accepted)
    · contradiction
  · rw [record_other j heap k key value equal] at present
    split at present
    · contradiction
    · rename_i kept
      exact retain_unremoved heap _ j.order k _ (ok key doc present) kept

/-- The hash map and recency list agree in both directions, with one
    charge per key and a bounded sum for the chosen runtime heap. -/
structure Bounded (j : Journal) (heap : Nat) : Prop where
  charged : Accounted j
  distinct : (j.order.map Slot.key).Nodup
  limit : total j.order ≤ heap / 4
  present : ∀ s ∈ j.order, ∃ doc, j.documents[s.key]? = some doc ∧ s.weight = estimate (documentSize doc)

theorem empty_bounded (heap : Nat) : Bounded {} heap := by
  refine ⟨empty_accounted, ?_, ?_, ?_⟩ <;> simp [total]

theorem touch_bounded (j : Journal) (heap : Nat) (k : String) (ok : Bounded j heap) :
    Bounded (j.touch k) heap := by
  have perm := touch_perm j.order k
  refine ⟨touch_accounted _ _ ok.charged, (perm.map Slot.key).nodup_iff.mpr ok.distinct,
    by simp [Journal.touch, touch_total, ok.limit], ?_⟩
  exact fun s found => ok.present s (perm.mem_iff.mp found)

theorem forget_bounded (j : Journal) (heap : Nat) (k : String) (ok : Bounded j heap) :
    Bounded (j.forget k).2 heap := by
  have charge := forget_accounted j k ok.charged
  unfold Journal.forget at *
  split
  · rename_i found
    simp only [found, ↓reduceIte] at charge
    refine ⟨charge, (List.filter_sublist.map _).nodup ok.distinct,
      Nat.le_trans (total_filter_le _ _) ok.limit, ?_⟩
    intro s mem
    simp at mem
    obtain ⟨doc, value, size⟩ := ok.present s mem.1
    exact ⟨doc, by simp [Std.HashMap.getElem?_erase, Ne.symm mem.2, value], size⟩
  · exact ok

theorem record_bounded (j : Journal) (heap : Nat) (k : String) (value : Json)
    (ok : Bounded j heap) : Bounded (j.record heap k value).2 heap := by
  obtain ⟨distinct, source⟩ := plan_entries heap (documentSize value) j.order k ok.distinct
  refine ⟨record_accounted _ _ _ _ ok.charged, distinct, record_bound .., ?_⟩
  intro s mem
  rcases source s mem with ⟨rfl, inserted⟩ | ⟨old, ne, kept⟩
  · exact ⟨value, by simp [record_key, inserted], rfl⟩
  · obtain ⟨doc, prior, size⟩ := ok.present s old
    refine ⟨doc, ?_, size⟩
    change s.key ∉ (j.record heap k value).1.2 at kept
    rw [record_other j heap k s.key value ne]
    simp [kept, prior]

theorem hit_newest (j : Journal) (heap : Nat) (k : String) (doc : Json)
    (ok : Bounded j heap) (hit : j.documents[k]? = some doc) :
    (j.touch k).order.head? = some ⟨k, estimate (documentSize doc)⟩ :=
  touch_head _ _ (ok.charged k doc hit) ok.distinct

end Vnpm.Runtime.Manifests

namespace Vnpm.Runtime

theorem heapFlags_only (options argument : String) (member : argument ∈ heapFlags options) :
    ∃ n : Nat, argument = "--max-old-space-size=" ++ toString n ∨
      argument = "--max-semi-space-size=" ++ toString n := by
  obtain ⟨token, _, value⟩ := List.mem_filterMap.mp member
  unfold heapFlag at value
  split at value
  · split at value <;> simp [Option.bind_eq_some_iff] at value
    all_goals
      obtain ⟨n, _, rfl⟩ := value
      exact ⟨n, by first | left; rfl | right; rfl⟩
  · contradiction

end Vnpm.Runtime
