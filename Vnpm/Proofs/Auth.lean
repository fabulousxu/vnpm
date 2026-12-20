import Vnpm.Config.Auth
import Vnpm.Proofs.Edit

namespace Vnpm.Config

theorem Edit.remove_other {key other : String} (h : other ≠ key) (entries : Json.Fields) :
    (remove entries [key]).lookup other = entries.lookup other := by
  induction entries with
  | nil => rfl
  | cons pair rest ih =>
    rcases pair with ⟨k, v⟩
    unfold remove at *
    simp at ih
    by_cases eq : k = key
    · subst k
      simp [List.lookup_cons, beq_eq_false_iff_ne.mpr h, ih]
    · simp [eq, List.lookup_cons, ih]

namespace Auth

theorem migrate_removes (entries : Json.Fields) (p : Problem) (taken : List String)
    (fallback : Json) : (migrate entries p taken fallback).lookup p.key = none :=
  Edit.remove_absent (List.mem_singleton_self _) _

theorem existing_wins {p : Problem} {key : String} {value : Json} {entries : Json.Fields}
    (target : p.destination = some key) (distinct : key ≠ p.key)
    (found : entries.lookup key = some value) (taken : List String) (fallback : Json) :
    (migrate entries p taken fallback).lookup key = some value := by
  unfold migrate
  rw [Edit.remove_other distinct]
  simp [target, found]

theorem reserved_wins {p : Problem} {key : String} {taken : List String}
    (target : p.destination = some key) (distinct : key ≠ p.key)
    (reserved : key ∈ taken) (entries : Json.Fields) (fallback : Json) :
    (migrate entries p taken fallback).lookup key = entries.lookup key := by
  unfold migrate
  rw [Edit.remove_other distinct]
  simp [target, reserved]

theorem migrate_raw {p : Problem} {key : String} {taken : List String} {entries : Json.Fields}
    {value : Json} (target : p.destination = some key) (distinct : key ≠ p.key)
    (fresh : key ∉ taken) (missing : entries.lookup key = none)
    (found : entries.lookup p.key = some value) (fallback : Json) :
    (migrate entries p taken fallback).lookup key = some value := by
  unfold migrate
  rw [Edit.remove_other distinct]
  simp [target, fresh, missing, found, Json.lookup_put]

end Auth

end Vnpm.Config
