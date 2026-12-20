import Vnpm.Registry.Pick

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
  unfold better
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
    simp only [best, Option.some.injEq] at h
    subst winner
    exact ⟨scan_mem _ _, scan_max _ _⟩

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

end Vnpm.Registry.Pick
