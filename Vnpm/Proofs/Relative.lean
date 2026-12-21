import Vnpm.Config.Paths

namespace Vnpm.Config.Path

/-- A single component on the normalized, root-clamped stack. -/
def component (s : String) : Prop :=
  s ≠ "" ∧ s ≠ "." ∧ s ≠ ".." ∧ '/' ∉ s.toList

def clean (xs : List String) := ∀ x ∈ xs, component x

theorem section_chars (xs : List Char) : ∀ part ∈ xs.splitOn '/', '/' ∉ part := by
  induction xs with
  | nil => simp
  | cons x xs ih =>
    rw [List.splitOn_cons_eq_ite_modifyHead]
    by_cases same : x = '/'
    · simp [same]
      exact ih
    · cases h : xs.splitOn '/' with
      | nil => simp [same]
      | cons p ps =>
        rw [h] at ih
        simp only [List.forall_mem_cons] at ih
        simp [same, Ne.symm same, List.modifyHead, ih.1]
        exact ih.2

theorem fold_clean (parts stack : List String) (h : ∀ p ∈ parts, '/' ∉ p.toList)
    (prior : clean stack) : clean (parts.foldl push stack) := by
  induction parts generalizing stack with
  | nil => exact prior
  | cons p ps ih =>
    rw [List.foldl_cons]
    apply ih
    · exact fun x hx => h x (List.mem_cons_of_mem _ hx)
    unfold push
    split
    · exact prior
    split
    · exact fun x hx => prior x (List.mem_of_mem_tail hx)
    · rename_i h₁ h₂
      simp only [Bool.or_eq_true, beq_iff_eq, not_or] at h₁ h₂
      exact List.forall_mem_cons.mpr ⟨⟨h₁.1,h₁.2,h₂,h p (by simp)⟩,prior⟩

theorem components_clean (path : String) : clean (components path) := by
  have h : ∀ p ∈ sections path, '/' ∉ p.toList := by
    intro p hp
    rw [sections, String.toList_split_char, List.mem_map] at hp
    obtain ⟨s, hs, rfl⟩ := hp
    simpa using section_chars path.toList s hs
  intro p hp
  exact fold_clean (sections path) [] h (by simp [clean]) p (List.mem_reverse.mp hp)

theorem push_clean (xs stack : List String) (h : clean xs) :
    xs.foldl push stack = xs.reverse ++ stack := by
  induction xs generalizing stack with
  | nil => simp
  | cons x xs ih =>
    obtain ⟨⟨empty,dot,up,_⟩,tail⟩ := List.forall_mem_cons.mp h
    rw [List.foldl_cons, ih _ tail]
    simp [push, empty, dot, up]

theorem pop_all (xs stack : List String) :
    (List.replicate xs.length "..").foldl push (xs.reverse ++ stack) = stack := by
  induction xs generalizing stack with
  | nil => simp
  | cons x xs ih =>
    rw [List.length_cons, List.replicate_succ', List.foldl_append]
    simp only [List.reverse_cons, List.append_assoc, List.singleton_append, ih]
    simp [push]

theorem resolve_parts (xs ys stack : List String) (h : clean ys) :
    (relativeParts xs ys).foldl push (xs.reverse ++ stack) = ys.reverse ++ stack := by
  induction xs generalizing ys stack with
  | nil => simp [relativeParts, push_clean _ _ h]
  | cons x xs ih =>
    cases ys with
    | nil => simp only [relativeParts, pop_all, List.reverse_nil, List.nil_append]
    | cons y ys =>
      rw [relativeParts]
      split
      · rename_i eq
        have eq' := eq_of_beq eq
        subst y
        simp only [List.reverse_cons, List.append_assoc, List.singleton_append]
        exact ih ys (x :: stack) (List.forall_mem_cons.mp h).2
      · rw [List.foldl_append, ← List.length_cons (a := x), pop_all, push_clean _ _ h]

theorem relative_sections (xs ys : List String) (h : clean ys) :
    ∀ s ∈ relativeParts xs ys, s ≠ "" ∧ '/' ∉ s.toList := by
  induction xs generalizing ys with
  | nil =>
    intro s hs
    have c := h s (by simpa [relativeParts] using hs)
    exact ⟨c.1, c.2.2.2⟩
  | cons x xs ih =>
    cases ys with
    | nil =>
      intro s hs
      simp only [relativeParts, List.mem_replicate] at hs
      rw [hs.2]
      decide
    | cons y ys =>
      rw [relativeParts]
      split
      · exact ih ys (List.forall_mem_cons.mp h).2
      · intro s hs
        rcases List.mem_append.mp hs with a | b
        · rw [(List.mem_replicate.mp a).2]
          decide
        · exact ⟨(h s b).1, (h s b).2.2.2⟩

theorem sections_join (left right : String) :
    sections (left ++ "/" ++ right) = sections left ++ sections right := by
  simp only [sections, String.toList_split_char, String.toList_append, List.append_assoc]
  change ((left.toList ++ '/' :: right.toList).splitOn '/').map String.ofList = _
  rw [List.splitOn_append_cons_self, List.map_append]

theorem fold_join (xs stack : List String) (h : ∀ s ∈ xs, '/' ∉ s.toList) :
    (sections (String.intercalate "/" xs)).foldl push stack = xs.foldl push stack := by
  have split := String.toList_split_intercalate h
  rw [show String.singleton '/' = "/" from rfl] at split
  rw [sections, split]
  by_cases empty : xs = []
  · simp [empty, push]
  · simp [empty]

theorem relative_not_absolute (base target : String) :
    (relative base target).startsWith '/' = false := by
  have valid := relative_sections (components base) (components target) (components_clean target)
  rw [String.startsWith_char_eq_head?, relative]
  cases h : relativeParts (components base) (components target) with
  | nil => simp
  | cons p ps =>
    rw [h] at valid
    obtain ⟨ne,slash⟩ := valid p (by simp)
    cases chars : p.toList with
    | nil => exact (ne (String.toList_eq_nil_iff.mp chars)).elim
    | cons c cs =>
      rw [chars] at slash
      have diff : c ≠ '/' := by intro same; subst c; exact slash (by simp)
      cases ps <;> simp [String.intercalate_cons_cons, chars, diff]

/-- Re-resolving a relative path with its original base recovers the normalized
    destination for all text inputs, including the root and equal paths. -/
theorem absolute_relative (base target : String) :
    absolute base (relative base target) = "/" ++ String.intercalate "/" (components target) := by
  have h := components_clean target
  have valid := relative_sections (components base) (components target) h
  have recover := resolve_parts (components base) (components target) [] h
  simp only [List.append_nil] at recover
  have initial : (sections base).foldl push [] = (components base).reverse := by
    simp only [components, List.reverse_reverse]
  have path : components (base ++ "/" ++ relative base target) = components target := by
    conv => lhs; unfold components
    rw [sections_join, List.foldl_append, initial, relative,
      fold_join _ _ (fun s hs => (valid s hs).2), recover, List.reverse_reverse]
  simp [absolute, relative_not_absolute, path]

theorem absolute_normalized (cwd path : String) :
    absolute "/" (absolute cwd path) = absolute cwd path := by
  let s := if path.startsWith '/' then path else cwd ++ "/" ++ path
  let dest := String.intercalate "/" (components s)
  have h : components ("/" ++ dest) = components s := by
    have joined := sections_join "" dest
    rw [String.empty_append] at joined
    conv => lhs; unfold components
    rw [joined, List.foldl_append, show (sections "").foldl push [] = [] by
      rw [sections, String.toList_split_char]
      rfl]
    unfold dest
    rw [fold_join _ _ (fun p hp => (components_clean s p hp).2.2.2),
      push_clean _ _ (components_clean s), List.append_nil, List.reverse_reverse]
  have slash : ("/" ++ dest).startsWith '/' = true := by
    rw [String.startsWith_char_eq_head?, String.toList_append]
    rfl
  change absolute "/" ("/" ++ dest) = "/" ++ dest
  simp only [absolute, slash, ↓reduceIte, h]
  rfl

theorem retarget (base cwd src : String) :
    absolute base (relative base (absolute cwd src)) = absolute cwd src := by
  rw [absolute_relative]
  have normal := absolute_normalized cwd src
  have slash : (absolute cwd src).startsWith '/' = true := by
    simp only [absolute, String.startsWith_char_eq_head?, String.toList_append]
    rfl
  rw [absolute, ite_eq_left slash] at normal
  exact normal

end Vnpm.Config.Path
