import Vnpm.Config.Before

namespace Vnpm.Config.Before

theorem clip_iff (ms v : Int) :
    clip ms = some v ↔ -8640000000000000 ≤ ms ∧ ms ≤ 8640000000000000 ∧ v = ms := by
  unfold clip
  split <;> simp <;> omega

theorem short_year_split (n : Nat) :
    (n < 50 → shortYear n = n + 2000) ∧
    (50 ≤ n → n < 100 → shortYear n = n + 1900) ∧
    (100 ≤ n → shortYear n = n) := by
  unfold shortYear
  split <;> try split
  all_goals omega

theorem named_month_bounds {s : String} {m : Nat} (ok : Legacy.namedMonth s = some m) :
    1 ≤ m ∧ m ≤ 12 := by
  simp only [Legacy.namedMonth] at ok
  split at ok
  · simp only [Option.some.injEq] at ok
    subst m
    omega
  · contradiction

theorem named_day_bounds {m : Nat} {fields : List Nat} {day : Day}
    (ok : namedDay m fields = some day) :
    day.month = m ∧ 1 ≤ m ∧ m ≤ 12 ∧ 1 ≤ day.day ∧ day.day ≤ 31 ∧
    100 ≤ day.year ∧ day.year ≤ 275760 ∧ day.iso = false ∧
    1 ≤ fields.length ∧ fields.length ≤ 3 := by
  cases fields with
  | nil => contradiction
  | cons n rest =>
    simp [namedDay, guard, failure] at ok
    split at ok <;> simp at ok
    have bound : ∀ k, 100 ≤ shortYear k := by
      intro k
      unfold shortYear
      split <;> try split
      all_goals omega
    by_cases hi : n = 0 ∨ 31 < n <;> simp [hi] at ok <;>
      split at ok <;> simp at ok <;> subst day <;> simp [bound] <;> omega

theorem named_day_first {m d y : Nat} (mon : 1 ≤ m ∧ m ≤ 12)
    (day : 1 ≤ d ∧ d ≤ 31) (year : y ≤ 275760) :
    namedDay m [d, y] = some ⟨shortYear y, m, d, false⟩ := by
  have upper : shortYear y ≤ 275760 := by
    unfold shortYear
    split <;> try split
    all_goals omega
  simp [namedDay, guard, mon, day, show d ≠ 0 by omega, show ¬ 31 < d by omega, upper]

theorem named_year_first {m d y : Nat} (mon : 1 ≤ m ∧ m ≤ 12)
    (day : 1 ≤ d ∧ d ≤ 31) (first : y = 0 ∨ 31 < y) (year : y ≤ 275760) :
    namedDay m [y, d] = some ⟨shortYear y, m, d, false⟩ := by
  have upper : shortYear y ≤ 275760 := by
    unfold shortYear
    split <;> try split
    all_goals omega
  simp [namedDay, guard, mon, day, first, upper]

theorem clock_bounds {t : Legacy.Time} {pm : Option Bool} {v : Nat}
    (ok : t.elapsed pm = some v) :
    v ≤ 86400000 ∧ t.minute < 60 ∧ t.second < 60 ∧ t.millis < 1000 ∧
    (v = 86400000 ↔ pm = none ∧ t.hour = 24) := by
  cases pm with
  | none =>
    simp [Legacy.Time.elapsed, guard, failure] at ok
    split at ok <;> simp at ok
    split at ok <;> simp at ok
    simp
    omega
  | some afternoon =>
    cases afternoon <;> simp [Legacy.Time.elapsed, guard, failure] at ok <;>
      split at ok <;> simp at ok <;> split at ok <;> simp at ok <;>
      split at ok <;> simp at ok <;> simp <;> omega

theorem am_pm {t : Legacy.Time} {v : Nat} (ok : t.elapsed (some false) = some v) :
    t.elapsed (some true) = some (v + 43200000) := by
  obtain ⟨_,m,s,f,_⟩ := clock_bounds ok
  have h : t.hour ≤ 12 := by
    by_cases bad : t.hour ≤ 12
    · exact bad
    simp [Legacy.Time.elapsed, guard, failure, bad] at ok
  have a : t.hour % 12 < 24 := by omega
  have b : t.hour % 12 + 12 < 24 := by omega
  simp [Legacy.Time.elapsed, guard, h, m, s, f, a, b] at ok ⊢
  rw [Nat.add_mul, ← ok, Nat.add_right_comm]

theorem resolve_offset (rules : Std.Time.TimeZone.ZoneRules) (wall minutes : Int) :
    (atOffset wall (some minutes)).resolve rules + minutes * 60000 = wall := by
  simp [atOffset, Moment.resolve]

theorem without_offset (rules : Std.Time.TimeZone.ZoneRules) (wall : Int) :
    (atOffset wall none).resolve rules = localInstant (offset rules) wall := rfl

/-- Named dates fall back to the local wall clock unless the input
    supplied an offset. No timezone is inferred from the month name. -/
theorem from_named {p : Legacy.Parts} {m v : Nat} {d : Day} {start : Int}
    (month : p.month = some m) (date : namedDay m p.fields = some d)
    (mid : midnight d = some start) (time : (p.clock.getD {}).elapsed p.pm = some v) :
    fromParts p = some (atOffset (start + v) p.zone) := by
  simp [fromParts, month, date, mid, time]

theorem invalid_clock {p : Legacy.Parts} (bad : (p.clock.getD {}).elapsed p.pm = none) :
    fromParts p = none := by
  cases h : p.month <;> simp [fromParts, h, bad]

theorem numeric_priority {s : String} {v : Moment}
    (found : numeric (JS.trim s).toUpper = some v) : parse s = some v := by
  simp [parse, found]

theorem legacy_result {s : String} {p : Legacy.Parts}
    (fallback : numeric (JS.trim s).toUpper = none)
    (nonzero : (JS.trim s).toUpper ≠ "-000000")
    (scanned : Legacy.parse (JS.trim s).toUpper = some p) : parse s = fromParts p := by
  simp [parse, fallback, guard, nonzero, scanned]

end Vnpm.Config.Before
