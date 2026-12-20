import Vnpm.Registry.ReleaseCheck

namespace Vnpm.Registry.ReleaseCheck

open Config

theorem prerelease_blocked (raw : String) (v : SemVer.Version)
    (parsed : SemVer.parse raw = some v) (unstable : v.pre ≠ []) :
    prerelease raw true false = .error prereleaseError := by
  simp [prerelease,parsed,unstable]

theorem skipped (entry : String × Json) (v : SemVer.Version)
    (parsed : SemVer.parse entry.1 = some v) (unstable : v.pre ≠ []) :
    candidate entry = some none := by
  simp [candidate,parsed,unstable]

theorem deprecated (entry : String × Json) (v : SemVer.Version)
    (parsed : SemVer.parse entry.1 = some v) (object : (entry.2 != .null) = true)
    (marked : Package.Update.truthy (entry.2.get "deprecated") = true) :
    candidate entry = some none := by
  simp [candidate,parsed,marked,guard,object]

theorem cannot_overwrite (published : List SemVer.Version) (v : SemVer.Version)
    (implicitTag : Bool) (prior : v ∈ published) :
    check v.format implicitTag published = .error (duplicate v.format) := by
  have found : v.format ∈ published.map SemVer.Version.format := List.mem_map_of_mem prior
  simp [check,found]

theorem explicit (published : List SemVer.Version) (raw : String)
    (fresh : raw ∉ published.map SemVer.Version.format) :
    check raw false published = .ok () := by
  simp [check,fresh]

theorem incremental {published : List SemVer.Version} {raw : String} {v : SemVer.Version}
    (parsed : SemVer.parse raw = some v) (ok : check raw true published = .ok ()) :
    ∀ earlier ∈ published, SemVer.cmp earlier v = .lt := by
  intro earlier member
  apply Classical.byContradiction
  intro conflict
  have found : earlier ∈ conflicts v published := by simp [conflicts,member,conflict]
  cases h : conflicts v published with
  | nil => simp [h] at found
  | cons top rest =>
    simp only [check,parsed,h,highest] at ok
    split at ok <;> contradiction

theorem selected (cfg : Layers) (pkg : Json) (kv : String × Json)
    (member : kv ∈ fields cfg pkg) : cfg.read .cli kv.1 = none := by
  simpa using (List.mem_filter.mp member).2

def writable (key : String) : Bool :=
  destination key || key == "tag" || key == "access" || key == "provenance-file" || key == "provenance"

theorem unrelated (current : Layers) (kv : String × Json) (src : Source) (key : String)
    (keep : key ≠ kv.1 ∨ writable key = false) :
    (setting current kv).read src key = current.read src key := by
  rcases kv with ⟨k,v⟩
  have other (value : Value) (hne : key ≠ k) :
      (Archive.PackPlan.setFlag current k value).read src key = current.read src key := by
    by_cases h : src = .cli
    · subst src
      simp [Archive.PackPlan.setFlag,Layers.set,Layers.read,List.lookup_cons,beq_eq_false_iff_ne.mpr hne]
    · simp [Archive.PackPlan.setFlag,Layers.set,Layers.read,h]
  by_cases equal : key = k
  · subst key
    simp [writable] at keep
    simp [setting,keep.1.1.1.1,keep.1.1.1.2,keep.1.1.2,keep.1.2,keep.2]
  · cases v <;> simp only [setting] <;> split <;> simp [other _ equal] <;> split <;> simp [other _ equal]

theorem protected_key (original current : Layers) (pkg : Json) (src : Source) (key : String)
    (keep : (original.read .cli key).isSome ∨ writable key = false) :
    (overlay original current pkg).read src key = current.read src key := by
  have aux (items : Json.Fields) (inside : ∀ x ∈ items, x ∈ fields original pkg) :
      (items.foldl setting current).read src key = current.read src key := by
    induction items generalizing current with
    | nil => rfl
    | cons x xs ih =>
      rw [List.foldl_cons,ih _ (fun y hy => inside y (by simp [hy]))]
      apply unrelated
      rcases keep with cli | safe
      · left
        intro same
        rw [same,selected original pkg x (inside x (by simp))] at cli
        contradiction
      · exact Or.inr safe
  exact aux _ (fun _ h => h)

theorem no_override (original current : Layers) (pkg : Json) (src : Source) :
    ∀ key ∈ ["dry-run","offline","ignore-scripts","strict-ssl","force","otp","script-shell"],
      (overlay original current pkg).read src key = current.read src key := by
  intro key mem
  apply protected_key
  right
  simp at mem
  rcases mem with h|h|h|h|h|h|h <;> subst key <;> decide

end Vnpm.Registry.ReleaseCheck
