import Vnpm.CLI.Qr

namespace Vnpm.Qr

theorem width (s : String) : (bytes s).length = (Utf16.units s).length := by simp [bytes]

theorem shift_length (carry : UInt8) (input : List UInt8) :
    (shifted carry input).length = input.length + 1 := by
  induction input generalizing carry with
  | nil => rfl
  | cons _ _ ih => simp [shifted,ih]

theorem frame_length (q : Spec) (input : List UInt8) :
    (frame q input).length = input.length + q.overhead := by
  simp [frame,Spec.overhead,shift_length]
  split <;> simp <;> omega

theorem first_fit {q : Spec} {n : Nat} (h : select n = some q) :
    n + q.overhead ≤ q.capacity ∧
    ∃ before after, specs = before ++ q :: after ∧
      ∀ p ∈ before, p.capacity < n + p.overhead := by
  simpa [select,List.find?_eq_some_iff_append] using h

theorem padded_length {q : Spec} {input : List UInt8} (h : select input.length = some q) :
    (padded q input).length = q.capacity := by
  have := (first_fit h).1
  simp [padded,frame_length]
  omega

private theorem table : specs.all (fun q => 1 ≤ q.version && q.version ≤ 40 &&
    0 < q.blocks && 0 < q.parity && q.capacity + q.parity * q.blocks == q.slots / 8 &&
    q.capacity ≤ 2953 + q.overhead) = true := by decide

theorem bounds {q : Spec} {n : Nat} (h : select n = some q) :
    21 ≤ q.side ∧ q.side ≤ 177 ∧ 0 < q.blocks ∧ 0 < q.parity ∧
    q.capacity + q.parity * q.blocks = q.slots / 8 ∧ n ≤ 2953 := by
  have good := List.all_eq_true.mp table q (List.mem_of_find?_eq_some h)
  simp only [Bool.and_eq_true,decide_eq_true_eq,beq_iff_eq] at good
  have := (first_fit h).1
  unfold Spec.side
  omega

theorem overflow (n : Nat) : select n = none ↔ 2953 < n := by
  constructor
  · intro h
    have last : specs.getLast? = some (Spec.mk 40 25 30) := by rfl
    obtain ⟨xs,e⟩ := List.getLast?_eq_some_iff.mp last
    have m : Spec.mk 40 25 30 ∈ specs := by simp [e]
    have t := List.find?_eq_none.mp h _ m
    change ¬decide (n + 3 ≤ 2956) = true at t
    simp only [decide_eq_true_eq] at t
    omega
  · intro large
    cases h : select n with
    | none => rfl
    | some q => exact False.elim ((Nat.not_le_of_lt large) (bounds h).2.2.2.2.2)

theorem remainder (data : Array UInt8) (i : Nat) (h : 8 * data.size ≤ i) :
    payloadBit data i = false := by
  have out : data.size ≤ i / 8 := by omega
  simp [payloadBit,Array.getElem?_eq_none out]

/-- A strict improvement is required for a new mask. Equal scores keep the
    smaller number, including ties between arbitrarily many masks. -/
theorem winner (score : Nat → Nat) (n : Nat) :
    (best score n).1 ≤ n ∧ (best score n).2 = score (best score n).1 ∧
    (∀ i ≤ n, (best score n).2 ≤ score i) ∧
    (∀ i < (best score n).1, (best score n).2 < score i) := by
  induction n with
  | zero => simp [best]
  | succ n ih =>
    obtain ⟨b,s,least,ties⟩ := ih
    simp only [best]
    split
    · rename_i h
      refine ⟨Nat.le_refl _,rfl,?_,?_⟩
      · intro i hi
        rcases Nat.eq_or_lt_of_le hi with rfl|lt
        · exact Nat.le_refl _
        · exact Nat.le_trans (Nat.le_of_lt h) (least _ (Nat.le_of_lt_succ lt))
      · exact fun i hi => Nat.lt_of_lt_of_le h (least _ (Nat.le_of_lt_succ hi))
    · rename_i h
      refine ⟨Nat.le.step b,s,?_,ties⟩
      intro i hi
      rcases Nat.eq_or_lt_of_le hi with rfl|lt
      · exact Nat.le_of_not_gt h
      · exact least _ (Nat.le_of_lt_succ lt)

theorem mask_range (q : Spec) (data : Array UInt8) : (encode q data).mask < 8 := by
  unfold encode
  exact Nat.lt_succ_of_le (winner _ 7).1

end Vnpm.Qr

namespace Vnpm.CLI.Qr

theorem height (s : Vnpm.Qr.Symbol) : (rows s).length = s.side + 2 := by
  simp [rows]

end Vnpm.CLI.Qr
