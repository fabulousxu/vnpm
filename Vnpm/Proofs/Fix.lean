import Vnpm.Package.Fix

namespace Vnpm.Package.Fix

theorem fixName_valid {raw : Json} {name : String} (h : fixName raw = .ok name) :
    name = "" ∨ validName name := by
  unfold fixName at h
  split at h
  · cases h; exact .inl rfl
  · split at h
    · simp only at h
      split at h
      · contradiction
      · rename_i ok
        cases h
        exact .inr (by simpa using ok)
    · contradiction

theorem scripts_text {fields : Json.Fields} {output : Json}
    (h : scripts? (.obj fields) = some output) :
    ∀ entry ∈ output.fields, ∃ text, entry.2 = .str text := by
  simp only [scripts?, Option.some.injEq] at h
  subst output
  intro entry mem
  obtain ⟨⟨key, raw⟩, _, mapped⟩ := List.mem_filterMap.mp mem
  cases raw <;> simp [Json.string?] at mapped
  subst entry
  exact ⟨_, rfl⟩

theorem bundle_array {data result : Json} (h : bundle data = some result) :
    ∃ names, result = .arr names := by
  unfold bundle at h
  split at h <;> first | contradiction | (cases h; exact ⟨_, rfl⟩)

theorem dependency_strings {raw output : Json} (h : dependencies? false raw = some output) :
    ∀ entry ∈ output.fields, entry.2.string?.isSome := by
  simp [dependencies?] at h
  split at h
  · have he := Option.some.inj h
    subst output
    intro entry mem
    obtain ⟨⟨key, raw⟩, _, mapped⟩ := List.mem_filterMap.mp mem
    cases raw <;> simp [Json.string?] at mapped
    subst entry
    rfl
  · contradiction

end Vnpm.Package.Fix
