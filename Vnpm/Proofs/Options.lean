import Vnpm.Config.Before
import Vnpm.Config.Numeric
import Vnpm.CLI.Argv
import Vnpm.Proofs.Argv

namespace Vnpm.Config.Before

theorem absolute_utc (rules : Std.Time.TimeZone.ZoneRules) (ms : Int) :
    Moment.resolve rules (.utc ms) = ms := rfl

theorem fixed_offset (ms offset : Int) :
    localInstant (fun _ => offset) ms = ms - offset := by
  simp [localInstant]

/-- Exactly one change, at `cut` UTC. A forward jump skips the local
    interval [cut+a,cut+b), and JS advances readings in that interval. -/
theorem clock_gap (ms cut a b : Int) (ha : -86400000 ≤ a)
    (hb : b ≤ 86400000) (start : cut + a ≤ ms) (stop : ms < cut + b) :
    localInstant (fun t => if t < cut then a else b) ms + b = ms + (b - a) := by
  simp [localInstant, show ms - 172800000 < cut by omega,
    show ¬ ms + 172800000 < cut by omega, show ms - b < cut by omega,
    show ¬ ms - a < cut by omega, show b ≠ a by omega, show a ≠ b by omega]
  <;> omega

/-- During a backward jump, choose the earlier instant of the two whose
    clocks both read `ms`. -/
theorem clock_repeat (ms cut a b : Int) (ha : a ≤ 86400000)
    (start : cut + b ≤ ms) (stop : ms < cut + a) :
    let instant := localInstant (fun t => if t < cut then a else b) ms
    instant + a = ms ∧ instant < cut ∧ cut ≤ ms - b ∧ instant < ms - b := by
  simp [localInstant, show ms - 172800000 < cut by omega, show ms - a < cut by omega]
  <;> omega

theorem clock_ordinary (ms cut a b : Int) (ha : -86400000 ≤ a ∧ a ≤ 86400000)
    (hb : -86400000 ≤ b ∧ b ≤ 86400000)
    (ordinary : ms < cut + min a b ∨ cut + max a b ≤ ms) :
    let instant := localInstant (fun t => if t < cut then a else b) ms
    instant + (if instant < cut then a else b) = ms := by
  rcases ordinary with early | late
  · simp [localInstant, show ms - 172800000 < cut by omega, show ms - a < cut by omega]
  · by_cases same : b = a
    · subst b
      simp [localInstant]
    · by_cases prior : ms - 172800000 < cut
      · simp [localInstant, prior, show ¬ ms + 172800000 < cut by omega,
          show ¬ ms - a < cut by omega, show ¬ ms - b < cut by omega, same]
      · simp [localInstant, prior, show ¬ ms - b < cut by omega]

theorem day_bounds {fields : List Nat} {iso : Bool} {day : Day}
    (ok : components fields iso = some day) :
    day.year ≤ 9999 ∧ (1 ≤ day.month ∧ day.month ≤ 12) ∧ 1 ≤ day.day ∧ day.day ≤ 31 := by
  cases fields with
  | nil => contradiction
  | cons n rest =>
    by_cases h : n = 0 ∨ 31 < n <;> cases iso <;>
      simp [components, guard, failure, h] at ok <;>
      split at ok <;> simp at ok <;> split at ok <;> simp at ok <;>
      subst day <;> simp <;> omega

end Vnpm.Config.Before

namespace Vnpm.Config.Numeric

theorem append_digit {r a v : Nat} {c : Char} (ok : append r a c = some v) :
    ∃ digit < r, digit? c = some digit ∧ v = a*r + digit := by
  unfold append at ok
  cases e : digit? c with
  | none => simp [e] at ok
  | some d =>
    by_cases h : d < r
    · exact ⟨d,h,rfl,by simpa [e,h,guard,eq_comm] using ok⟩
    · simp [e,h,guard,failure] at ok

theorem append_bound {r a v cap : Nat} {c : Char} (small : a < cap)
    (ok : append r a c = some v) : v < cap * r := by
  obtain ⟨d, lt, _, rfl⟩ := append_digit ok
  calc
    a*r + d < a*r + r := Nat.add_lt_add_left lt _
    _ = (a+1)*r := (Nat.succ_mul _ _).symm
    _ ≤ cap*r := Nat.mul_le_mul_right _ small

theorem digits_bound {r a v cap : Nat} {chars : List Char} (small : a < cap)
    (ok : chars.foldlM (append r) a = some v) :
    v < cap * r ^ chars.length := by
  induction chars generalizing a cap with
  | nil => simp at ok; simp [← ok,small]
  | cons c rest ih =>
    cases first : append r a c with
    | none => simp [List.foldlM_cons,first] at ok
    | some next =>
      simp [List.foldlM_cons,first] at ok
      simpa [List.length_cons,Nat.pow_succ,Nat.mul_assoc,Nat.mul_comm r (r ^ rest.length)] using ih (append_bound small first) ok

end Vnpm.Config.Numeric

namespace Vnpm.CLI.Argv

/-- A string option directly followed by the delimiter receives the
    implicit true value. No token beyond it is consumed as a flag. -/
theorem text_delimiter (st : Scan) (key : String) (eq : Bool)
    (active : st.stopped = false) (tail : List String) :
    let p : Pending := ⟨key, some .text, none, eq⟩
    let input := { st with pending := some p }
    let result := { st.put p (.flag true) with stopped := true }
    ("--" :: tail).foldlM step input =
      Except.ok { result with reversed := tail.reverse ++ result.reversed } := by
  dsimp only
  rw [List.foldlM_cons]
  have skip : isTerminator "--" = true := by decide
  simp [step, stepWith, transition, Except.map, active, offer, Pending.consume?, Pending.isBool, skip]
  exact stopped_suffix _ _ rfl

end Vnpm.CLI.Argv
