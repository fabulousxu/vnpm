import Vnpm.Data.Idna

namespace Vnpm.Punycode

theorem threshold_bounds (k bias : Nat) :
    1 ≤ threshold k bias ∧ threshold k bias ≤ 26 := by
  unfold threshold
  omega

def digitValue (c : Char) : Nat :=
  if 97 ≤ c.toNat then c.toNat - 97 else c.toNat - 48 + 26

theorem digit_spec (n : Nat) (small : n < 36) :
    digitValue (digit n) = n ∧
    (97 ≤ (digit n).toNat ∧ (digit n).toNat ≤ 122 ∨
     48 ≤ (digit n).toNat ∧ (digit n).toNat ≤ 57) := by
  have all : ∀ i : Fin 36, digitValue (digit i.val) = i.val ∧
      (97 ≤ (digit i.val).toNat ∧ (digit i.val).toNat ≤ 122 ∨
       48 ≤ (digit i.val).toNat ∧ (digit i.val).toNat ≤ 57) := by decide
  exact all ⟨n,small⟩

/-- A reader for the variable-length integer segment. Its domain for
    the round trip below is the real encoder output with arbitrary tail. -/
def readDelta (k bias : Nat) : List Char → Option (Nat × List Char)
  | [] => none
  | c :: cs => do
    let d := digitValue c
    let t := threshold k bias
    if d < t then return (d,cs)
    let (n,rest) ← readDelta (k+36) bias cs
    return (d + (36-t)*n,rest)

/-- In particular two consecutive deltas have an unambiguous boundary. -/
theorem read_encoded (bias q k : Nat) (tail : List Char) :
    readDelta k bias ((encodeDelta q k bias).toList ++ tail) = some (q,tail) := by
  induction q, k using encodeDelta.induct bias with
  | case1 q k t small =>
    have b := threshold_bounds k bias
    have low : q < 36 := by omega
    rw [encodeDelta]
    unfold t at small
    simp [small, readDelta, (digit_spec q low).1]
  | case2 q k t large ih =>
    have b := threshold_bounds k bias
    let d := t + (q-t) % (36-t)
    have lo : ¬ d < t := by unfold d; omega
    have hi : d < 36 := by
      have h := Nat.mod_lt (q-t) (show 0 < 36-t by omega)
      unfold d
      omega
    have recover : d + (36-t)*((q-t)/(36-t)) = q := by
      unfold d
      rw [Nat.add_assoc, Nat.mod_add_div]
      omega
    rw [encodeDelta]
    have decoded := (digit_spec d hi).1
    dsimp [d, t] at decoded lo large ih recover
    simp [large, readDelta, decoded, lo, ih, recover]

theorem delta_injective (bias k a b : Nat) (same : encodeDelta a k bias = encodeDelta b k bias) :
    a = b := by
  have left := read_encoded bias a k []
  rw [same, read_encoded] at left
  simp at left
  exact left.symm

theorem visit_count (basic next n : Nat) (s : State) :
    (visit basic next s n).count = s.count + if n = next then 1 else 0 := by
  unfold visit
  split <;> try split
  all_goals simp_all <;> omega

theorem occurrences (basic next : Nat) (points : List Nat) (s : State) :
    (points.foldl (visit basic next) s).count = s.count + points.count next := by
  induction points generalizing s with
  | nil => simp
  | cons n points ih =>
    simp [ih, visit_count, List.count_cons]
    omega

end Vnpm.Punycode

namespace Vnpm.Idna

namespace Data

theorem upper_bounds (key : Nat → Nat) (target lo hi : Nat) (valid : lo ≤ hi) :
    lo ≤ upper key target lo hi ∧ upper key target lo hi ≤ hi := by
  induction lo, hi using upper.induct key target with
  | case1 lo hi lt mid small ih =>
    have h := ih (by omega)
    unfold mid at h
    rw [upper, ite_eq_left lt, ite_eq_left small]
    omega
  | case2 lo hi lt mid large ih =>
    have h := ih (by omega)
    unfold mid at h
    rw [upper, ite_eq_left lt, ite_eq_right large]
    omega
  | case3 lo hi lt =>
    rw [upper, ite_eq_right lt]
    omega

/-- The search is over a finite sorted interval. No ordering assumption
    is needed past the last packed record. -/
theorem upper_spec (key : Nat → Nat) (target lo hi i : Nat)
    (sorted : ∀ a b, lo ≤ a → a ≤ b → b < hi → key a ≤ key b)
    (low : lo ≤ i) (high : i < hi) :
    i < upper key target lo hi ↔ key i ≤ target := by
  induction lo, hi using upper.induct key target with
  | case1 lo hi lt mid small ih =>
    rw [upper, ite_eq_left lt, ite_eq_left small]
    by_cases left : i < mid
    · exact ih (fun a b a₁ ab b₁ => sorted a b a₁ ab (by omega)) low left
    · have greater := sorted mid i (by omega) (by omega) high
      have bound := upper_bounds key target lo mid (by omega)
      unfold mid at bound
      omega
  | case2 lo hi lt mid large ih =>
    rw [upper, ite_eq_left lt, ite_eq_right large]
    by_cases right : mid < i
    · exact ih (fun a b a₁ ab b₁ => sorted a b (by omega) ab b₁) right high
    · have smaller := sorted i mid low (by omega) (by omega)
      have bound := upper_bounds key target (mid+1) hi (by omega)
      unfold mid at bound
      omega
  | case3 lo hi lt => omega

theorem pair_unique (a b c d : Nat) (small : b < 0x110000) (small' : d < 0x110000)
    (eq : pairKey a b = pairKey c d) : a = c ∧ b = d := by
  unfold pairKey at eq
  omega

end Data

theorem syllable (l v : Nat) (first : 0x1100 ≤ l ∧ l < 0x1113)
    (vowel : 0x1161 ≤ v ∧ v < 0x1176) :
    ∃ code, combine l v = some code ∧ 0xAC00 ≤ code ∧ code < 0xD7A4 ∧
      (code-0xAC00)%28 = 0 := by
  simp [combine, first, vowel]
  omega

theorem consonant (s t : Nat) (syll : 0xAC00 ≤ s ∧ s < 0xD7A4)
    (tail : 0x11A7 < t ∧ t < 0x11C3) (openSyllable : (s-0xAC00)%28 = 0) :
    combine s t = some (s + (t-0x11A7)) ∧ s < s + (t-0x11A7) ∧
    s + (t-0x11A7) < 0xD7A4 ∧ (s + (t-0x11A7) - 0xAC00)%28 = t-0x11A7 := by
  simp [combine, show ¬s < 0x1113 by omega, syll, tail, openSyllable]
  omega

theorem trigger_syllable (s t : Nat) (syll : 0xAC00 ≤ s ∧ s < 0xD7A4)
    (tail : 0x11A7 < t ∧ t < 0x11C3) :
    triggers s t = true ↔ (s-0xAC00)%28 ≠ 0 := by
  simp [triggers, syll, tail]

theorem first_mark {x : Scalar} (xs : List Scalar) (mark : x.mark = true) :
    label (x::xs) = none := by
  simp [label, mark, guard, failure]

theorem joiner {x : Scalar} (xs : List Scalar) (virama left : Bool)
    (code : x.code = 0x200d) :
    context virama left (x :: xs) = some virama := by
  simp [context, code]

theorem non_joiner {x : Scalar} (xs : List Scalar) (virama left : Bool)
    (code : x.code = 0x200c) :
    context virama left (x :: xs) = some (virama || (left && joinsRight xs)) := by
  simp [context, code]

theorem label_ascii {xs : List Scalar} (clean : xs.head?.any (·.mark) = false)
    (basic : xs.all (·.code < 128)) :
    label xs = some (String.ofList (xs.map fun c => Char.ofNat c.code)) := by
  simp only [label, clean, basic]
  rfl

theorem label_punycode {xs : List Scalar} {output : String}
    (international : xs.all (·.code < 128) = false)
    (ok : label xs = some output) :
    output = "xn--" ++ Punycode.encode (String.ofList (xs.map fun c => Char.ofNat c.code)) := by
  simp only [label, international, guard, failure] at ok
  split at ok <;> simp at ok
  split at ok <;> simp at ok
  exact ok.symm

end Vnpm.Idna
