import Vnpm.Commands.Version
import Vnpm.Proofs.Json

namespace Vnpm.VersionCommand

theorem missing_ignored (acc : Json.Fields) (pkg : Json)
    (h : pkg.get "name" = .null ∨ pkg.get "version" = .null) :
    addPackage acc pkg = acc := by
  rcases h with h | h <;> simp [addPackage, h, Package.Update.truthy]

theorem named_version (acc : Json.Fields) (pkg : Json) {name version : String}
    (hn : pkg.get "name" = .str name) (hv : pkg.get "version" = .str version)
    (nonempty : name ≠ "") (existsVersion : version ≠ "") (safe : name ≠ "__proto__") :
    (addPackage acc pkg).lookup name = some (.str version) := by
  simp [addPackage, hn, hv, Package.Update.truthy, Inspect.asString, nonempty, existsVersion,
    safe, Json.lookup_put]

theorem runtime_preserves {key : String} (entries runtime : Json.Fields)
    (h : key ∉ runtime.map Prod.fst) :
    (runtime.foldl (fun acc (k, v) => Json.put k v acc) entries).lookup key =
      entries.lookup key := by
  induction runtime generalizing entries with
  | nil => rfl
  | cons x xs ih =>
    rcases x with ⟨k, v⟩
    simp only [List.map_cons, List.mem_cons, not_or] at h
    rw [List.foldl_cons, ih _ h.2, Json.lookup_put_other h.1]

theorem installed_precedence (packages : List Json) (runtime : Json.Fields) (installed : String)
    (h : "npm" ∉ runtime.map Prod.fst) :
    (report packages runtime installed).lookup "npm" = some (.str installed) := by
  unfold report
  rw [runtime_preserves _ _ h, Json.lookup_put]

theorem npm_precedence (packages : List Json) (runtime : Json.Fields)
    (h : "npm" ∉ runtime.map Prod.fst) :
    (report packages runtime).lookup "npm" = some (.str CLI.npmVersion) := by
  unfold report
  rw [runtime_preserves _ _ h, Json.lookup_put]

end Vnpm.VersionCommand
