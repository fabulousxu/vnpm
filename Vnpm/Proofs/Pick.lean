import Vnpm.Registry.Pick
import Vnpm.Proofs.SemVer
import Vnpm.Proofs.RunSort

namespace Vnpm.Package.Platform

theorem excluded (value : String) (rules : List String) (h : "!" ++ value ∈ rules) :
    checkList value rules = false := by
  have hne : rules ≠ ["any"] := by
    intro eq
    subst rules
    simp at h
    have := congrArg (fun s : String => s.toList.head?) h
    simp [String.toList_append] at this
  simp [checkList, h, hne]

theorem force_keeps_npm (pkg : Json) (npm node : String) :
    engineOk pkg npm node true = engine npm ((pkg.get "engines").get "npm") := by
  simp [engineOk]

end Vnpm.Package.Platform

namespace Vnpm.Registry.Pick

theorem better_mem (a b : Candidate) : better a b = a ∨ better a b = b := by
  unfold better
  split <;> simp

theorem better_score (a b : Candidate) : (better a b).score = max a.score b.score := by
  unfold better ahead
  split <;> simp_all <;> omega

theorem scan_mem (x : Candidate) (xs : List Candidate) : xs.foldl better x ∈ x :: xs := by
  induction xs generalizing x with
  | nil => simp
  | cons y ys ih =>
    have h := ih (better x y)
    rw [List.foldl_cons]
    rcases List.mem_cons.mp h with eq | mem
    · rw [eq]
      rcases better_mem x y with hx | hy
      · simp [hx]
      · simp [hy]
    · exact List.mem_cons_of_mem _ (List.mem_cons_of_mem _ mem)

theorem scan_max (x : Candidate) (xs : List Candidate) (m : Candidate) (h : m ∈ x :: xs) :
    m.score ≤ (xs.foldl better x).score := by
  induction xs generalizing x m with
  | nil => simp_all
  | cons y ys ih =>
    rw [List.foldl_cons]
    have hb := ih (better x y) (better x y) (List.mem_cons_self ..)
    rw [better_score] at hb
    simp only [List.mem_cons] at h
    rcases h with rfl | rfl | h'
    · omega
    · omega
    · exact ih _ _ (List.mem_cons_of_mem _ h')

theorem best_max (xs : List Candidate) (winner : Candidate) (h : best xs = some winner) :
    winner ∈ xs ∧ ∀ m ∈ xs, m.score ≤ winner.score := by
  cases xs with
  | nil => contradiction
  | cons x xs =>
    simp only [best] at h
    split at h
    · cases h
      exact ⟨scan_mem _ _, scan_max _ _⟩
    · have chosen := (RunSort.order_perm ahead (x :: xs)).mem_iff.mp (List.mem_of_find?_eq_some h)
      have eq : winner.score = (xs.foldl better x).score := by
        simpa using List.find?_some h
      exact ⟨chosen, fun m h => by rw [eq]; exact scan_max x xs m h⟩

theorem best_none (xs : List Candidate) : best xs = none ↔ xs = [] := by
  cases xs with
  | nil => simp [best]
  | cons x xs =>
    have mem := (RunSort.order_perm ahead (x :: xs)).mem_iff.mpr (scan_mem x xs)
    simp only [best]
    split
    · simp
    · simp only [List.find?_eq_none, List.cons_ne_nil, iff_false]
      intro h
      exact (h _ mem) (by simp)

theorem candidate_valid (c : Catalog) (r : SemVer.Range) (entry : String × Json) (v : Candidate)
    (h : c.candidate r entry = some v) :
    v.key = entry.1 ∧ v.manifest = entry.2 ∧ r.test v.version := by
  simp [Catalog.candidate, Option.bind_eq_some_iff, guard] at h
  grind

theorem ranked_choice (c : Catalog) (r : SemVer.Range) (v : Candidate)
    (h : best (c.available.filterMap (c.candidate r)) = some v) :
    (v.key, v.manifest) ∈ c.available ∧ c.eligible v.key ∧ r.test v.version := by
  obtain ⟨entry, mem, ok⟩ := List.mem_filterMap.mp (best_max _ _ h).1
  obtain ⟨key, manifest, satisfies⟩ := candidate_valid _ _ _ _ ok
  rw [key, manifest]
  exact ⟨mem, (List.mem_filter.mp mem).2, satisfies⟩

theorem forbidden_denied (c : Catalog) (wanted : String) (m : Json)
    (denied : c.forbidden ((Package.Fix.fixBin m).text "version") = true) (result : Json) :
    c.finish wanted (some m) ≠ .ok result := by
  simp [Catalog.finish, denied]
  cases h : c.spec wanted <;> simp [Except.bind, Bind.bind] <;> intro hbad <;> cases hbad

theorem pick_authorized (doc result : Json) (wanted : String) (o : Options)
    (h : pick doc wanted o = .ok result) :
    (catalog doc o).forbidden (result.text "version") = false := by
  simp only [pick] at h
  cases choices : (catalog doc o).choose wanted with
  | error e => rw [choices] at h; cases h
  | ok m =>
    rw [choices] at h
    change (catalog doc o).finish wanted m = .ok result at h
    cases m with
    | none =>
      simp [Catalog.finish] at h
      cases bad : (catalog doc o).spec wanted <;> rw [bad] at h <;> cases h
    | some pkg =>
      cases deny : (catalog doc o).forbidden ((Package.Fix.fixBin pkg).text "version") with
      | true => exact False.elim (forbidden_denied _ _ _ deny _ h)
      | false =>
        simp [Catalog.finish, deny] at h
        cases h
        exact deny

theorem better_tie (a b : Candidate) (scores : a.score = b.score)
    (same : SemVer.cmp a.version b.version = .eq) : better a b = a := by
  simp [better, ahead, scores, same]

theorem better_order (a b : Candidate) (m : Candidate) (h : m = a ∨ m = b)
    (equal : m.score = (better a b).score) :
    (SemVer.cmp m.version (better a b).version).isLE := by
  have rev := SemVer.cmp_swap b.version a.version
  rcases h with eq | eq <;> subst m <;> unfold better ahead at * <;> split at * <;>
    cases cmp : SemVer.cmp a.version b.version <;>
    simp [cmp] at rev <;> simp_all [SemVer.cmp_self]
  all_goals split <;> first | omega | simp [SemVer.cmp_self]

theorem scan_version (x : Candidate) (xs : List Candidate)
    (regular : ∀ a ∈ x :: xs, a.version.regular) (m : Candidate) (mem : m ∈ x :: xs)
    (equal : m.score = (xs.foldl better x).score) :
    (SemVer.cmp m.version (xs.foldl better x).version).isLE := by
  induction xs generalizing x m with
  | nil =>
    simp at mem
    subst m
    simp [SemVer.cmp_self]
  | cons y ys ih =>
    let lead := better x y
    have sub : ∀ a ∈ lead :: ys, a ∈ x :: y :: ys := by
      intro a h
      rcases List.mem_cons.mp h with rfl | h
      · rcases better_mem x y with e | e <;> simp [lead, e]
      · exact List.mem_cons_of_mem _ (List.mem_cons_of_mem _ h)
    have reg := fun a h => regular a (sub a h)
    rw [List.foldl_cons] at equal ⊢
    have top := scan_max lead ys lead (by simp)
    by_cases early : m = x ∨ m = y
    · have le : m.score ≤ lead.score := by
        unfold lead
        rw [better_score]
        rcases early with rfl | rfl <;> omega
      have same : m.score = lead.score := Nat.le_antisymm le (equal.symm ▸ top)
      exact SemVer.cmp_regular_trans (regular m mem) (reg lead (by simp))
        (reg _ (scan_mem lead ys)) (better_order x y m early same)
        (ih lead reg lead (by simp) (same.symm.trans equal))
    · exact ih lead reg m (by simp_all) equal

theorem best_version {xs : List Candidate} {winner : Candidate}
    (selected : best xs = some winner) (regular : ∀ a ∈ xs, a.version.regular)
    (m : Candidate) (mem : m ∈ xs) (tie : m.score = winner.score) :
    (SemVer.cmp m.version winner.version).isLE := by
  cases xs with
  | nil => contradiction
  | cons x xs =>
    have normal : (x :: xs).all (·.version.regular) := List.all_eq_true.mpr regular
    rw [best, ite_eq_left normal] at selected
    cases selected
    exact scan_version x xs regular m mem tie

theorem avoidance_priority (denied staged deprecated engine : Bool) :
    score true denied staged deprecated engine < 32 ∧
    32 ≤ score false denied staged deprecated engine := by
  cases denied <;> cases staged <;> cases deprecated <;> cases engine <;> decide

theorem candidate_priority {c : Catalog} {r : SemVer.Range} {pair : String × Json} {v : Candidate}
    (ok : c.candidate r pair = some v) :
    c.avoided v.key = true ↔ v.score < 32 := by
  obtain ⟨key, m⟩ := pair
  simp [Catalog.candidate, Option.bind_eq_some_iff, guard] at ok
  obtain ⟨ver, _, _, eq⟩ := ok
  subst v
  have bounds := avoidance_priority (c.forbidden key) (c.unpublished key)
    (Package.Update.truthy (m.get "deprecated")) (c.compatible m)
  cases c.avoided key <;> simp <;> omega

theorem ranked_not_avoided {c : Catalog} {r : SemVer.Range} {v : Candidate}
    (winner : best (c.available.filterMap (c.candidate r)) = some v)
    (available : ∃ alt ∈ c.available.filterMap (c.candidate r), c.avoided alt.key = false) :
    c.avoided v.key = false := by
  obtain ⟨alt, mem, safe⟩ := available
  obtain ⟨chosen, top⟩ := best_max _ _ winner
  obtain ⟨_, _, a⟩ := List.mem_filterMap.mp chosen
  obtain ⟨_, _, b⟩ := List.mem_filterMap.mp mem
  have highest := top alt mem
  have lower : ¬alt.score < 32 := by
    rw [← candidate_priority b, safe]
    decide
  apply Bool.eq_false_iff.mpr
  intro denied
  have := (candidate_priority a).mp denied
  omega

theorem preferred_first {c : Catalog} {text : String} {r : SemVer.Range} {chosen : Json}
    (kind : String) (parsed : SemVer.Range.parse text true = some r)
    (first : c.preferred text r = some chosen) :
    c.inRange text kind = .ok (some chosen) := by
  simp [Catalog.inRange, parsed, first]
  rfl

theorem fallback_source {c : Catalog} {text kind : String} {r : SemVer.Range} {pkg : Json}
    (parsed : SemVer.Range.parse text true = some r)
    (fallback : c.preferred text r = none)
    (ok : c.inRange text kind = .ok (some pkg)) :
    ∃ winner, best (c.available.filterMap (c.candidate r)) = some winner ∧
      c.decorate winner.manifest = pkg ∧ (winner.key, winner.manifest) ∈ c.available ∧
      c.eligible winner.key ∧ r.test winner.version := by
  simp [Catalog.inRange, parsed, fallback] at ok
  split at ok
  · contradiction
  · cases chosen : best (c.available.filterMap (c.candidate r)) with
    | none => rw [chosen] at ok; cases ok
    | some winner =>
      rw [chosen] at ok
      change Except.ok (some (c.decorate winner.manifest)) = (Except.ok (some pkg) : Except Error _) at ok
      exact ⟨winner, rfl, Option.some.inj (Except.ok.inj ok), ranked_choice _ _ _ chosen⟩

end Vnpm.Registry.Pick
