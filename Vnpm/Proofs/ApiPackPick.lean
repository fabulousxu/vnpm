import Vnpm.Api.PackPick

namespace Vnpm.Api.PackPick

open Package Registry

theorem same_choice (doc : Json) (wanted : String) (opts : Pick.Options) :
    (trace (Pick.catalog doc opts) wanted).result = Pick.pick doc wanted opts := by
  simp only [trace,Pick.pick]
  cases (Pick.catalog doc opts).choose wanted <;> rfl

theorem selection (c : Pick.Catalog) (wanted : String) (pkg : Json)
    (h : (trace c wanted).result = .ok pkg) :
    ∃ raw, c.choose wanted = .ok (some raw) ∧ (trace c wanted).original = some raw ∧
      pkg = Fix.fixBin raw ∧ c.forbidden (pkg.text "version") = false := by
  unfold trace at h ⊢
  split at h
  · contradiction
  rename_i raw selected
  rw [selected]
  change c.finish wanted raw = .ok pkg at h
  simp only [Pick.Catalog.finish] at h
  cases raw with
  | none =>
    simp at h
    cases spec : c.spec wanted <;> rw [spec] at h <;> contradiction
  | some x =>
    simp at h
    split at h
    · rename_i no
      cases h
      exact ⟨x,rfl,rfl,rfl,no⟩
    · split at h <;> cases spec : c.spec wanted <;> rw [spec] at h <;> contradiction

theorem early_failure (c : Pick.Catalog) (wanted : String) (err : Pick.Error)
    (failure : c.choose wanted = .error err) :
    (trace c wanted).original = none ∧ (trace c wanted).result = .error err := by
  simp [trace,failure]

theorem no_denied_output (doc : Json) (opts : Pick.Options) (wanted : String) (err : Pick.Error)
    (failure : Pick.pick doc wanted opts = .error err) :
    ∃ changes, issue doc opts wanted = .arr [.bool false,changes,PackPick.failure doc opts wanted err] := by
  simp [issue,same_choice,failure]

theorem accepted_output (doc : Json) (opts : Pick.Options) (wanted : String) (pkg : Json) :
    (∃ changes, issue doc opts wanted = .arr [.bool true,changes,pkg]) ↔
      Pick.pick doc wanted opts = .ok pkg := by
  simp only [issue,same_choice]
  cases Pick.pick doc wanted opts <;> simp [eq_comm]

theorem slot_source (c : Pick.Catalog) (raw : Json) (s : String × String)
    (h : slot c raw = some s) :
    ∃ value, (s,value) ∈ rows c ∧ (value == raw) = true := by
  unfold slot at h
  split at h
  · contradiction
  obtain ⟨⟨k,value⟩,found,rfl⟩ := Option.map_eq_some_iff.mp h
  have same := List.find?_some found
  exact ⟨value,List.mem_of_find?_eq_some found,same⟩

theorem preserved_copy (c : Pick.Catalog) (raw : Json)
    (h : c.avoided (raw.text "version") = true) :
    slot c raw = none := by
  simp [slot,h]

theorem changes_bin (c : Pick.Catalog) (raw : Json) (field key : String)
    (ref : slot c raw = some (field,key)) :
    edit c raw = .arr [.bool false,.str field,.str key,(Fix.fixBin raw).get "bin"] := by
  simp [edit,ref]

end Vnpm.Api.PackPick
