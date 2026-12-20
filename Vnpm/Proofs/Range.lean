import Vnpm.SemVer.RangeParse
import Vnpm.SemVer.Range
import Vnpm.Proofs.SemVer

namespace Vnpm.SemVer.Range

theorem test_iff (r : Range) (v : Version) :
    r.test v ↔ ∃ cs ∈ r.alternatives, (∀ c ∈ cs, c.test v) ∧
       (v.pre = [] ∨ r.includePre ∨ ∃ c ∈ cs, c.admitsPre v) := by
  simp [test, matchesAll, List.any_eq_true, or_assoc]

theorem prerelease_allowed {r : Range} {v : Version} (ok : r.test v)
    (pre : v.pre ≠ []) (off : r.includePre = false) :
    ∃ cs ∈ r.alternatives, (∀ c ∈ cs, c.test v) ∧ ∃ c ∈ cs,
      c.target.pre ≠ [] ∧ c.target.major = v.major ∧ c.target.minor = v.minor ∧
      c.target.patch = v.patch := by
  rw [test_iff] at ok
  simpa [pre, off, Comparator.admitsPre, and_assoc] using ok

theorem candidate_iff (r : Range) (versions : List String) (candidate : Candidate) :
    candidate ∈ r.candidates versions ↔ candidate.text ∈ versions ∧
      SemVer.parse candidate.text r.loose = some candidate.version ∧ r.test candidate.version := by
  cases candidate
  simp [candidates, List.mem_filterMap, Option.bind_eq_some_iff, guard]
  grind

theorem pick_mem (high : Bool) (a b : Candidate) : pick high a b = a ∨ pick high a b = b := by
  unfold pick
  grind

theorem scan_mem (high : Bool) (x : Candidate) (xs : List Candidate) : scan high x xs ∈ x :: xs := by
  induction xs generalizing x with
  | nil => simp [scan]
  | cons y ys ih =>
    specialize ih (pick high x y)
    have := pick_mem high x y
    rw [scan]
    simp only [List.mem_cons] at ih ⊢
    grind

theorem select_sound {r : Range} {versions : List String} {high : Bool} {raw : String}
    (h : r.select versions high = some raw) : raw ∈ versions ∧ r.satisfies raw := by
  unfold select at h
  split at h
  · contradiction
  · rename_i x xs eq
    cases h
    have mem := scan_mem high x xs
    rw [← eq, candidate_iff] at mem
    exact ⟨mem.1, by simp [satisfies, mem.2.1, mem.2.2]⟩

theorem select_none (r : Range) (versions : List String) (high : Bool) :
    r.select versions high = none ↔ ∀ text ∈ versions, r.satisfies text = false := by
  unfold select
  split
  · rename_i empty
    refine ⟨fun _ text mem => ?_, fun _ => rfl⟩
    unfold satisfies
    cases h : SemVer.parse text r.loose with
    | none => rfl
    | some v =>
      have absent : Candidate.mk text v ∉ r.candidates versions := by simp [empty]
      simpa [candidate_iff, mem, h] using absent
  · rename_i x xs eq
    have mem : x ∈ r.candidates versions := by simp [eq]
    rw [candidate_iff] at mem
    refine ⟨by intro eq; contradiction, fun fail => ?_⟩
    have bad := fail x.text mem.1
    simp [satisfies, mem.2.1, mem.2.2] at bad

def dominates (high : Bool) (a b : Candidate) : Prop :=
  if high then (cmp b.version a.version).isLE else (cmp a.version b.version).isLE

theorem pick_dominates (high : Bool) (a b : Candidate) :
    dominates high (pick high a b) a ∧ dominates high (pick high a b) b := by
  have rev : cmp b.version a.version = (cmp a.version b.version).swap := cmp_swap _ _
  cases high <;> cases h : cmp a.version b.version <;>
    simp [dominates, pick, rev, h, cmp_self] <;> decide

theorem dominates_trans {high : Bool} {a b c : Candidate}
    (ha : a.version.regular) (hb : b.version.regular) (hc : c.version.regular)
    (ab : dominates high a b) (bc : dominates high b c) : dominates high a c := by
  cases high
  · exact cmp_regular_trans ha hb hc ab bc
  · exact cmp_regular_trans hc hb ha bc ab

theorem scan_best (high : Bool) (x : Candidate) (xs : List Candidate)
    (regular : ∀ a ∈ x :: xs, a.version.regular) :
    ∀ a ∈ x :: xs, dominates high (scan high x xs) a := by
  induction xs generalizing x with
  | nil =>
    intro a ha
    simp at ha
    subst a
    simp [dominates, scan, cmp_self]
  | cons y ys ih =>
    let p := pick high x y
    have pmem : p ∈ x :: y :: ys := by
      rcases pick_mem high x y with h | h <;> simp [p, h]
    have sub : ∀ a ∈ p :: ys, a ∈ x :: y :: ys := by
      intro a ha
      rcases List.mem_cons.mp ha with rfl | mem
      · exact pmem
      · exact List.mem_cons_of_mem _ (List.mem_cons_of_mem _ mem)
    specialize ih p (fun a h => regular a (sub a h))
    have hlead := ih p (by simp)
    intro a ha
    rw [scan]
    have best := regular _ (sub _ (scan_mem high p ys))
    rcases List.mem_cons.mp ha with h | h
    · subst a
      exact dominates_trans best (regular p pmem) (regular _ ha) hlead (pick_dominates high x y).1
    rcases List.mem_cons.mp h with h | h
    · subst a
      exact dominates_trans best (regular p pmem) (regular _ ha) hlead (pick_dominates high x y).2
    · exact ih a (List.mem_cons_of_mem _ h)

theorem select_best {r : Range} {versions : List String} {high : Bool} {raw : String}
    (h : r.select versions high = some raw)
    (regular : ∀ a ∈ r.candidates versions, a.version.regular) :
    ∃ best ∈ r.candidates versions, best.text = raw ∧
      ∀ other ∈ r.candidates versions, dominates high best other := by
  unfold select at h
  split at h
  · contradiction
  · rename_i x xs eq
    cases h
    rw [eq] at regular ⊢
    exact ⟨_, scan_mem high x xs, rfl, scan_best high x xs regular⟩

theorem parse_nonempty {text : String} {loose includePre : Bool} {r : Range}
    (h : parse text loose includePre = some r) :
    r.alternatives ≠ [] ∧ r.loose = loose ∧ r.includePre = includePre := by
  simp [parse, Option.bind_eq_some_iff, guard] at h
  grind

end Vnpm.SemVer.Range
