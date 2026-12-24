import Vnpm.Config.Umask
import Vnpm.Proofs.Binary64

namespace Vnpm.Config.Umask

theorem octal_iff (xs ys : List Char) :
    octal xs = some (.octal ys) ↔
      xs = ys ∧ xs ≠ [] ∧ ∀ c ∈ xs, '0' ≤ c ∧ c ≤ '7' := by
  unfold octal
  split <;> simp_all [List.all_eq_true,octalDigit] <;> grind

theorem explicit_base (xs ys : List Char) :
    classify ('0' :: 'o' :: xs) = some (.octal ys) ↔
      xs = ys ∧ xs ≠ [] ∧ ∀ c ∈ xs, '0' ≤ c ∧ c ≤ '7' := by
  exact octal_iff xs ys

theorem implicit_base (c : Char) (xs ys : List Char) (ordinary : c ≠ 'o') :
    classify ('0' :: c :: xs) = some (.octal ys) ↔
      c :: xs = ys ∧ ∀ d ∈ c :: xs, '0' ≤ d ∧ d ≤ '7' := by
  simp [classify,ordinary,octal_iff]

theorem no_decimal_fallback (xs ys : List Char) :
    classify ('0' :: xs) ≠ some (.decimal ys) := by
  cases xs with
  | nil => simp [classify,octal]
  | cons c cs =>
    by_cases h : c = 'o'
    · subst c; simp [classify,octal]
    · simp [classify,h,octal]

theorem decimal_iff (c : Char) (xs ys : List Char) (nonzero : c ≠ '0') :
    classify (c :: xs) = some (.decimal ys) ↔
      c :: xs = ys ∧ ∀ d ∈ c :: xs, d.isDigit := by
  simp [classify,nonzero,List.all_eq_true]
  grind

theorem octal_append (xs : List Char) (c : Char) :
    number (.octal (xs ++ [c])) = number (.octal xs) * 8 + (c.toNat - 48) := by
  simp [number,List.foldl_append]

theorem decimal_append (xs : List Char) (c : Char) :
    number (.decimal (xs ++ [c])) = number (.decimal xs) * 10 + (c.toNat - 48) := by
  simp [number,List.foldl_append]

theorem permission_bits (n : Nat) : inRange n = true ↔ n / 512 = 0 := by
  simp [inRange]
  omega

theorem read_invalid (s : String) :
    read s = .text s ↔ parse s = none := by
  cases h : parse s with
  | none => simp [read, h]
  | some n =>
    unfold read
    rw [h]
    simp only [Numeric.convert]
    split <;> simp

theorem read_integer (s : String) (n : Nat) (parsed : parse s = some n) (small : n < 2 ^ 53) :
    read s = .number (.fromInt n) := by
  simp [read, parsed, Numeric.convert, Binary64.decimal_small_integer n small]

theorem read_permissions (s : String) (n : Nat) (parsed : parse s = some n)
    (allowed : inRange n = true) : read s = .number (.fromInt n) := by
  simp only [inRange, decide_eq_true_eq] at allowed
  exact read_integer s n parsed (by omega)

theorem read_finite (s : String) (n : Nat) (parsed : parse s = some n) (d : Decimal) :
    read s = .number d ↔ Binary64.decimal n 0 = some d := by
  simp only [read, parsed, Numeric.convert]
  split <;> simp_all

theorem read_overflow (s : String) :
    read s = .infinity ↔ ∃ n, parse s = some n ∧ Binary64.decimal n 0 = none := by
  cases h : parse s with
  | none => simp [read, h]
  | some n =>
    simp only [read, h, Numeric.convert]
    split <;> simp_all

end Vnpm.Config.Umask
