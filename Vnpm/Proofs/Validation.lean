import Vnpm.Config.Dependencies
import Vnpm.Config.Validation

namespace Vnpm.Config.Validation

theorem visible_no_shadow {cli env : Layer} {entry : String × Value}
    (h : entry ∈ (visibleEnv cli env).bindings) :
    entry ∈ env.bindings ∧ shadowed cli entry.1 = false := by
  simpa [visibleEnv] using h

theorem exclusions_sound {previous keys : List String} (h : exclusions previous keys = .ok ()) :
    (∀ k ∈ keys, ∀ earlier ∈ previous, earlier ∉ (exclusive.lookup k).getD []) ∧
    keys.Pairwise (fun a b => a ∉ (exclusive.lookup b).getD []) := by
  induction keys generalizing previous with
  | nil => simp
  | cons key keys ih =>
    rw [exclusions] at h
    split at h
    · contradiction
    · rename_i clear
      have first := List.find?_eq_none.mp clear
      obtain ⟨prior, pairs⟩ := ih h
      constructor
      · intro k hk earlier he
        rcases List.mem_cons.mp hk with rfl | hk
        · exact fun e => first earlier e (List.contains_iff_mem.mpr he)
        · exact prior k hk earlier (List.mem_cons_of_mem _ he)
      · exact List.pairwise_cons.mpr ⟨fun b hb => prior b hb key (List.mem_cons_self ..), pairs⟩

theorem accepted_checked {ctx : Context} {src : Source} {k : String} {v : Value}
    {entries : Bindings} (h : (k, v) ∈ accepted ctx src entries) :
    ∃ raw, (k, raw) ∈ entries ∧ check ctx src k raw = .ok v := by
  obtain ⟨⟨name, raw⟩, mem, ok⟩ := List.mem_filterMap.mp h
  change Option.map (name, ·) (check ctx src name raw).toOption = some (k, v) at ok
  cases eq : check ctx src name raw with
  | error => simp [eq, Except.toOption] at ok
  | ok x =>
    simp [eq, Except.toOption] at ok
    obtain ⟨rfl, rfl⟩ := ok
    exact ⟨raw, mem, eq⟩

theorem browser_non_cli (src : Source) (h : src ≠ .cli) (v : Value) :
    browserValue src "browser" v = v := by
  cases src <;> first | contradiction | rfl

theorem browser_explicit (b : Bool) : browserValue .cli "browser" (.flag b) = .flag b := by
  cases b <;> rfl

end Vnpm.Config.Validation

namespace Vnpm.Config.Dependencies

theorem omit_iff (included excluded : List Value) (v : Value) :
    v ∈ (select included excluded).omitTypes ↔ v ∈ excluded ∧ v ∉ included := by
  simp [select]

theorem disjoint (included excluded : List Value) {v : Value}
    (h : v ∈ (select included excluded).includeTypes) :
    v ∉ (select included excluded).omitTypes := by
  simp [select] at h
  exact fun om => ((omit_iff _ _ _).mp om).2 h

end Vnpm.Config.Dependencies
