import Vnpm.Api.ArbManifest
import Vnpm.Proofs.Normalize

namespace Vnpm.Api.ArbManifest
open Package Normalize

theorem no_hidden (folder item : String) (h : item.startsWith ".") :
    binEntry folder item = none := by simp [binEntry,h,guard]

theorem bin_witness (folder item key : String) (value : Json)
    (h : binEntry folder item = some (key,value)) :
    item ≠ "" ∧ item.startsWith "." = false ∧ key ≠ "__proto__" ∧
      value = .str (folder ++ "/" ++ unixPath item) := by
  simp [binEntry,guard] at h ⊢
  split at h <;> try contradiction
  split at h <;> simp_all [failure] <;> grind

theorem decode_bin (folder : String) (entries : List String) (pkg : Json.Fields) :
    plan (.arr [.str "normalize",.obj pkg,.str folder,.arr (entries.map Json.str)]) =
      .ok (Normalize.withBins (.obj pkg) (some (discovered (unixPath folder) entries))) := by
  have h : (entries.map Json.str).mapM Json.string? = some entries := by
    induction entries with
    | nil => rfl
    | cons x xs ih => simp [List.mapM_cons,Json.string?,ih]
  simp only [plan,h]
  rfl

theorem decode_plain (pkg : Json.Fields) :
    plan (.arr [.str "normalize",.obj pkg,.null]) =
      .ok (common (Fix.fixBin (.obj pkg))) := by rfl

theorem keep_assignment (d : Json) (k field : String) (v : Option Json) (ne : k ≠ field) :
    (d.assign field v).get? k = d.get? k := by
  cases v <;> simp [Json.assign,Json.get_erase_other ne,Json.get_set_other ne]

theorem keep_bundle (d : Json) (k : String) (n : k ≠ "bundleDependencies")
    (m : k ≠ "bundledDependencies") : (bundled d).get? k = d.get? k := by
  unfold bundled
  rw [keep_assignment _ _ _ _ n,Json.get_erase_other m]
  split
  · unfold Json.setIfMissing
    split <;> simp [Json.get_set_other n]
  · rfl

theorem keep_deps (d : Json) (k : String) (ne : k ≠ "dependencies") :
    (dedupe d).get? k = d.get? k := by
  simp only [dedupe,Id.run]
  split <;> first | rfl | (split <;> first | rfl | apply keep_assignment _ _ _ _ ne)

theorem keep_scripts (d : Json) (k : String) (ne : k ≠ "scripts") :
    (Normalize.scripts d).get? k = d.get? k := by
  unfold Normalize.scripts
  split <;> simp [Json.get_erase_other ne,Json.get_set_other ne]

theorem keep_attribute (d : Json) (k : String)
    (b : k ≠ "bundleDependencies") (a : k ≠ "bundledDependencies") (o : k ≠ "overrides")
    (n : k ≠ "dependencies") (s : k ≠ "scripts") (f : k ≠ "funding") :
    (common d).get? k = (attributes d).get? k := by
  simp only [common,Id.run]
  split <;> split <;> try split
  all_goals
    simp only [pure,Json.get_set_other f,keep_scripts _ _ s,keep_deps _ _ n,
      Json.get_erase_other o,keep_bundle _ _ b a]

theorem private_fields (d : Json) (bins : Option Json) (key : String)
    (hidden : key.startsWith "_") (other : key ≠ "_id") :
    (Normalize.withBins d bins).get? key = none := by
  unfold Normalize.withBins
  rw [keep_attribute,Normalize.private_removed _ key hidden other]
  all_goals intro e; rw [e] at hidden; simp at hidden

theorem invalid_directory (data : Json.Fields) (path : String) (more : List Json) :
    plan (.arr [.str "normalize",.obj data,.str path,.arr (.null :: more)]) = .error invalid := by
  rfl

end Vnpm.Api.ArbManifest
