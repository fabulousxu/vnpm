import Vnpm.CLI.Command

namespace Vnpm.CLI

/-- An exact spelling always wins, even when it prefixes other spellings. -/
theorem select_exact {entries : List Spelling} {key : String}
    (existsKey : ∃ e ∈ entries, e.key = key) :
    ∃ e, select? key entries = some e ∧ e.key = key := by
  unfold select?
  split
  · rename_i e found
    exact ⟨e, rfl, by simpa using List.find?_some found⟩
  · rename_i missing
    obtain ⟨e, mem, eq⟩ := existsKey
    exact False.elim (List.find?_eq_none.mp missing e mem (by simp [eq]))

/-- A non-exact selection must be the only spelling that starts with this key. -/
theorem select_sound {entries : List Spelling} {key : String} {e : Spelling}
    (h : select? key entries = some e) :
    e ∈ entries ∧ (e.key = key ∨
      (e.key.startsWith key ∧ ∀ f ∈ entries, f.key.startsWith key → f = e)) := by
  unfold select? at h
  split at h
  · rename_i found
    cases h
    exact ⟨List.mem_of_find?_eq_some found, .inl (by simpa using List.find?_some found)⟩
  · split at h
    · rename_i single
      cases h
      have mem := List.mem_filter.mp (single.symm ▸ List.mem_singleton_self _ :
        e ∈ entries.filter (fun f => f.key.startsWith key))
      refine ⟨mem.1, .inr ⟨mem.2, ?_⟩⟩
      intro f hf hp
      have member : f ∈ entries.filter (fun x => x.key.startsWith key) :=
        List.mem_filter.mpr ⟨hf, hp⟩
      simpa [single] using member
    · contradiction

/-- Every successful result of the executable resolver names a command in the catalog. -/
theorem resolve_mem {raw target : String} (h : resolve? raw = some target) :
    target ∈ catalog.map Command.name := by
  obtain ⟨e, selected, rfl⟩ := Option.map_eq_some_iff.mp h
  obtain ⟨c, hc, he⟩ := List.mem_flatMap.mp (select_sound selected).1
  obtain ⟨_, _, rfl⟩ := List.mem_map.mp he
  exact List.mem_map.mpr ⟨c, hc, rfl⟩

end Vnpm.CLI
