import Vnpm.Data.RunMerge

namespace Vnpm.RunSort

variable {α : Type}

theorem chunk_perm (c : Chunk) (a b : List α) :
    (c.items a b ++ (a.drop c.left ++ b.drop c.right)).Perm (a ++ b) := by
  have swap : (b.take c.right ++ a.take c.left).Perm (a.take c.left ++ b.take c.right) :=
    List.perm_append_comm
  have front : (c.items a b).Perm (a.take c.left ++ b.take c.right) := by
    unfold Chunk.items
    split
    · exact swap
    · exact List.Perm.refl _
  apply (front.append_right _).trans
  have middle : (b.take c.right ++ a.drop c.left).Perm (a.drop c.left ++ b.take c.right) :=
    List.perm_append_comm
  have combined := (middle.append_right (b.drop c.right)).append_left (a.take c.left)
  rw [List.append_assoc (a.drop _) (b.take _), List.take_append_drop,
      ← List.append_assoc (a.take _) (a.drop _), List.take_append_drop] at combined
  simpa only [List.append_assoc] using combined

variable (lt : α → α → Bool)

theorem loop_perm (back : Bool) (threshold : Nat) (phase : Phase)
    (out : Array α) (a b : List α) :
    (loop lt back threshold phase out a b).1.Perm (out.toList ++ (a ++ b)) := by
  induction threshold, phase, out, a, b using loop.induct lt back with
  | case1 => rw [loop]; simp
  | case2 n phase out a ne =>
    cases a with
    | nil => contradiction
    | cons => rw [loop] <;> simp
  | case3 n phase out b x ne =>
    cases b with
    | nil => contradiction
    | cons y ys =>
      rw [loop]
      · simpa using (List.perm_append_singleton x (y :: ys)).append_left out.toList
      · exact ne
  | case4 n phase out x w xs y ys c out' left right next ih =>
    rw [loop]
    apply ih.trans
    simpa [out', List.append_assoc] using
      (chunk_perm c (x :: w :: xs) (y :: ys)).append_left out.toList

theorem forward_perm (back : Bool) (threshold : Nat) (a b : List α) :
    (forward lt back threshold a b).1.Perm (a ++ b) := by
  cases b with
  | nil => simp [forward]
  | cons y ys =>
    unfold forward
    apply (loop_perm lt back threshold _ #[y] a ys).trans
    simpa using (List.perm_middle (a := y) (l₁ := a) (l₂ := ys)).symm

theorem segment_perm (threshold : Nat) (a b : List α) :
    (segment lt threshold a b).1.Perm (a ++ b) := by
  unfold segment
  split
  · exact forward_perm ..
  · apply (List.reverse_perm _).trans
    apply (forward_perm _ true threshold b.reverse a.reverse).trans
    rw [← List.reverse_append]
    exact List.reverse_perm _

theorem trimmed_perm (threshold : Nat) (a b : List α) (k n : Nat) :
    (a.take k ++ (segment lt threshold (a.drop k) (b.take n)).1 ++ b.drop n).Perm (a ++ b) := by
  apply (((segment_perm lt threshold (a.drop k) (b.take n)).append_left
    (a.take k)).append_right (b.drop n)).trans
  rw [← List.append_assoc, List.take_append_drop, List.append_assoc, List.take_append_drop]

theorem combine_perm (threshold : Nat) (a b : List α) :
    (combine lt threshold a b).1.Perm (a ++ b) := by
  cases b with
  | nil => simp [combine, Id.run, pure]
  | cons y ys =>
    simp only [combine, Id.run, pure, List.head?_cons]
    split
    · split
      · exact List.Perm.refl _
      · exact trimmed_perm lt threshold a (y :: ys) _ _
    · exact List.Perm.refl _

end Vnpm.RunSort
