import Vnpm.Arborist.Options
import Vnpm.Proofs.Object

namespace Vnpm.Arborist.Options

theorem positional_command (cfg : Settings) (data : Json) (cmd path : String)
    (tail : List String) (absent : data.get? "command" = none) (noPath : data.get? "path" = none) :
    (derived cfg data (cmd :: path :: tail)).command = some cmd ∧
    (derived cfg data (cmd :: path :: tail)).args = tail := by
  simp [derived, shift, absent, noPath, Json.get, Json.string?]

theorem explicit_operands (cfg : Settings) (data : Json) (cmd path : String) (args : List String)
    (named : data.get? "command" = some (.str cmd)) (dir : data.get? "path" = some (.str path)) :
    (derived cfg data args).command = some cmd ∧ (derived cfg data args).args = args := by
  simp [derived, shift, named, dir, Json.get, Json.string?]

theorem bin_separate (cfg : Settings) (data : Json) (args : List String) (key : String)
    (flag : key ∈ binKeys) : (derived cfg data args).arb.get? key = none := by
  apply List.lookup_eq_none_iff.mpr
  intro p hp
  have h := (List.mem_filter.mp hp).2
  apply bne_iff_ne.mpr
  rintro rfl
  cases p
  simp [flag] at h

theorem update_all (names : Option Json) :
    update (some (.bool true)) names = some (.obj [("all",.bool true)]) := by
  simp [update, Package.Update.truthy]

theorem update_names (names : List Json) :
    update none (some (.arr names)) = some (.obj [("names",.arr names)]) := by
  simp [update, Package.Update.truthy]

theorem update_negative (names : List Json) :
    update (some (.bool false)) (some (.arr names)) = some (.obj [("all",.bool false)]) := by
  simp [update, Package.Update.truthy]

theorem repeated {raw : Json} {key : String} {vs : List Json} (v : Json)
    (kind : table.types.lookup key = some .strings) (found : raw.get? key = some (.arr vs)) :
    (insert raw key v).get? key = some (.arr (vs ++ [v])) := by
  have eq : (Config.Kind.strings == Config.Kind.strings) = true := by decide
  simp [insert, found, kind, eq, Json.get_set]

end Vnpm.Arborist.Options
