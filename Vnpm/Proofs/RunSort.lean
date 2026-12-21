import Vnpm.Data.RunSort
import Vnpm.Proofs.RunMerge

namespace Vnpm.RunSort

variable {α : Type} (lt : α → α → Bool)

theorem insert_perm (xs : List α) (pivot : α) :
    (insert lt xs pivot).Perm (pivot :: xs) :=
  List.perm_insertIdx _ _ (Nat.min_le_right ..)

theorem extend_perm (front rest : List α) :
    (rest.foldl (insert lt) front).Perm (front ++ rest) := by
  induction rest generalizing front with
  | nil => simp
  | cons x xs ih =>
    rw [List.foldl_cons]
    exact (ih _).trans (((insert_perm lt front x).append_right xs).trans List.perm_middle.symm)

theorem short_perm (xs : List α) : (short lt xs).Perm xs := by
  let run := initial lt xs
  unfold short
  apply (extend_perm lt _ _).trans
  have h : (if run.1 then (xs.take run.2).reverse else xs.take run.2).Perm (xs.take run.2) := by
    split
    · exact List.reverse_perm _
    · exact List.Perm.refl _
  exact (h.append_right (xs.drop run.2)).trans (by rw [List.take_append_drop])

theorem collapse_perm (force : Bool) (threshold : Nat) (runs : List (List α)) :
    (collapse lt force threshold runs).1.flatten.Perm runs.flatten := by
  induction threshold, runs using collapse.induct lt force with
  | case1 | case2 => rw [collapse]
  | case3 n a b cond =>
    rw [collapse, ite_eq_left cond]
    simpa only [List.flatten_cons,List.flatten_nil,List.append_nil] using
      (combine_perm lt n b a).trans List.perm_append_comm
  | case4 n a b c rest deeper joined cond ih =>
    rw [collapse, ite_eq_left cond]
    simp only [deeper, ↓reduceIte]
    apply ih.trans
    simpa only [joined,List.flatten_cons,List.append_assoc] using
      (((combine_perm lt n c b).trans List.perm_append_comm).append_right rest.flatten).append_left a
  | case5 n a b c rest top joined cond ih =>
    rw [collapse, ite_eq_left cond]
    simp only [top]
    apply ih.trans
    simpa only [joined,List.flatten_cons,List.append_assoc] using
      ((combine_perm lt n b a).trans List.perm_append_comm).append_right (c ++ rest.flatten)
  | case6 n a b tail done =>
    rw [collapse.eq_def]
    simp [done]

theorem gather_perm (size threshold : Nat) (runs : List (List α)) (items : List α) :
    (gather lt size threshold runs items).Perm (items ++ runs.flatten) := by
  induction threshold, runs, items using gather.induct lt size with
  | case1 n runs =>
    rw [gather]
    exact collapse_perm lt true n runs
  | case2 t runs x xs n run stack ih =>
    rw [gather]
    apply ih.trans
    apply List.perm_append_comm.trans
    apply ((collapse_perm lt false t (run :: runs)).append_right _).trans
    rw [List.flatten_cons]
    apply (((short_perm lt ((x :: xs).take n)).append_right runs.flatten).append_right _).trans
    rw [List.append_assoc]
    apply (List.perm_append_comm.append_left _).trans
    rw [← List.append_assoc,List.take_append_drop]

theorem order_perm (xs : List α) : (order lt xs).Perm xs := by
  unfold order
  split
  · exact short_perm ..
  · simpa using gather_perm lt (minRun xs.length) 7 [] xs

end Vnpm.RunSort
