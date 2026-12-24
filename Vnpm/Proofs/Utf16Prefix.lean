import Vnpm.Data.Utf16Prefix

namespace Vnpm.Utf16

/-- Code units of displaying a possibly truncated, originally well-formed prefix. -/
def displayed (xs : List Nat) : List Nat :=
  if (trailingHigh? xs).isSome then xs.dropLast ++ [0xfffd] else xs

theorem displayed_append (xs ys : List Nat) (safe : trailingHigh? xs = none) :
    displayed (xs ++ ys) = xs ++ displayed ys := by
  cases ys with
  | nil =>
    have empty : trailingHigh? [] = none := rfl
    simp [displayed,safe,empty]
  | cons y ys =>
    have last : (xs ++ y :: ys).getLast? = (y :: ys).getLast? := by
      rw [List.getLast?_append]
      cases h : (y :: ys).getLast? with
      | none => simp at h
      | some _ => rfl
    simp only [displayed, trailingHigh?, last, List.dropLast_append_cons]
    split <;> rename_i h <;> simp only [h,ite_true,Bool.false_eq_true,ite_false,List.append_assoc]

def charUnits (c : Char) : List Nat :=
  if c.toNat < 0x10000 then [c.toNat] else
    let n := c.toNat - 0x10000
    [0xd800 + n / 1024, 0xdc00 + n % 1024]

theorem char_closed (c : Char) : trailingHigh? (charUnits c) = none := by
  have valid : c.toNat < 55296 ∨ 57343 < c.toNat ∧ c.toNat < 1114112 := c.valid
  rw [charUnits]
  split
  · have outside : ¬ (0xd800 ≤ c.toNat ∧ c.toNat < 0xdc00) := by omega
    simp [trailingHigh?, Option.filter, outside]
  · simp [trailingHigh?, Option.filter]

theorem units_push (s : String) (c : Char) :
    units (s.push c) = units s ++ charUnits c := by
  simp [units, String.toList_push, charUnits]

theorem units_length (s : String) : (units s).length = length s := by
  have aux (xs : List Char) (n : Nat) :
      xs.foldl (fun a c => a + if c.toNat < 0x10000 then 1 else 2) n =
        n + (xs.flatMap charUnits).length := by
    induction xs generalizing n with
    | nil => simp
    | cons c cs ih =>
      rw [List.foldl_cons, ih,List.flatMap_cons,List.length_append,Nat.add_assoc]
      simp [charUnits]
      split <;> simp
  change (s.toList.flatMap charUnits).length = _
  simp [length, aux]

theorem takeAux_units (xs : List Char) (n : Nat) (acc : String) :
    units (takeAux xs n acc) = units acc ++ displayed ((xs.flatMap charUnits).take n) := by
  induction xs generalizing n acc with
  | nil => simp [takeAux,displayed,trailingHigh?]
  | cons c cs ih =>
    cases n with
    | zero => simp [takeAux,displayed,trailingHigh?]
    | succ n =>
      rw [takeAux, List.flatMap_cons]
      split
      · rename_i narrow
        have shape : charUnits c = [c.toNat] := by simp [charUnits,narrow]
        rw [ih, units_push,List.append_assoc,← displayed_append _ _ (char_closed c),shape]
        simp
      · rename_i wide
        let hi := 0xd800 + (c.toNat - 0x10000) / 1024
        let lo := 0xdc00 + (c.toNat - 0x10000) % 1024
        have shape : charUnits c = [hi, lo] := by simp [charUnits,wide,hi,lo]
        cases n with
        | zero =>
          have valid : c.toNat < 55296 ∨ 57343 < c.toNat ∧ c.toNat < 1114112 := c.valid
          have range : 0xd800 ≤ hi ∧ hi < 0xdc00 := by unfold hi; omega
          have high : trailingHigh? [hi] = some hi := by simp [trailingHigh?,range.1,range.2]
          rw [ite_eq_left rfl, units_push, shape]
          simp [displayed,high]
          rfl
        | succ k =>
          rw [ite_eq_right (Nat.succ_ne_zero _),Nat.add_sub_cancel,ih,units_push,
              List.append_assoc,← displayed_append _ _ (char_closed c),shape]
          simp

theorem take_units (s : String) (n : Nat) :
    units (takeUnits s n) = displayed ((units s).take n) := by
  rw [takeUnits,takeAux_units]
  change [] ++ _ = _
  rfl

theorem displayed_length (xs : List Nat) : (displayed xs).length = xs.length := by
  cases xs with
  | nil => rfl
  | cons x rest =>
    rw [displayed]
    split <;> simp

theorem take_length (s : String) (n : Nat) :
    length (takeUnits s n) = min n (length s) := by
  simp only [← units_length, take_units, displayed_length, List.length_take]

theorem take_whole (s : String) (part : List Nat) (hp : part <+: units s)
    (whole : trailingHigh? part = none) :
    units (takeUnits s part.length) = part := by
  rw [take_units,← List.prefix_iff_eq_take.mp hp]
  simp [displayed,whole]

theorem take_split (s : String) (part : List Nat) (hp : part <+: units s)
    (high : Nat) (cut : trailingHigh? part = some high) :
    (units (takeUnits s part.length)).dropLast ++ [high] = part := by
  have last := (Option.filter_eq_some_iff.mp cut).1
  rw [take_units,← List.prefix_iff_eq_take.mp hp]
  simp only [displayed,cut,Option.isSome_some,ite_true,List.dropLast_append_cons]
  obtain ⟨ys, rfl⟩ := List.getLast?_eq_some_iff.mp last
  simp

end Vnpm.Utf16
