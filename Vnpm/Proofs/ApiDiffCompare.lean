import Vnpm.Api.DiffCompare
import Vnpm.Proofs.ApiDiffFiles

namespace Vnpm.Api.DiffCompare

theorem reassemble (left right : ByteArray) :
    split left.size right.size (left ++ right) = .ok (left,right) := by
  unfold split
  rw [ByteArray.size_append,ite_eq_left rfl,ByteArray.extract_append_eq_left rfl,
    ByteArray.extract_append_eq_right rfl rfl]

theorem exact_size {m n : Nat} {original a b : ByteArray}
    (ok : split m n original = .ok (a,b)) :
    a.size = m ∧ b.size = n ∧ a ++ b = original := by
  unfold split at ok
  split at ok
  · rename_i eq
    cases ok
    have le : m ≤ original.size := by omega
    rw [ByteArray.size_extract,ByteArray.size_extract,
      ← ByteArray.extract_eq_extract_append_extract m (Nat.zero_le m) le,
      ByteArray.extract_zero_size]
    simp [← eq]
  · contradiction

theorem wrong_size {m n : Nat} {original : ByteArray} (bad : m+n ≠ original.size) :
    split m n original = .error invalid := by simp [split,bad]

theorem labels (a b : Diff.Index) :
    (Diff.pairs a b).map (·.name) =
      a.order.toList ++ b.order.toList.filter (fun key => !a.refs.contains key) := by
  simp [Diff.pairs,Function.comp_def]

theorem both_lookups (a b : Diff.Index) (pair : Diff.Pair) (mem : pair ∈ Diff.pairs a b) :
    pair.a = a.refs[pair.name]? ∧ pair.b = b.refs[pair.name]? := by
  obtain ⟨name,_,rfl⟩ := List.mem_map.mp mem
  exact ⟨rfl,rfl⟩

theorem no_duplicate (a b : Diff.Index) (left : a.order.toList.Nodup)
    (right : b.order.toList.Nodup)
    (found : ∀ name ∈ a.order.toList, a.refs.contains name = true) :
    ((Diff.pairs a b).map (·.name)).Nodup := by
  rw [labels,List.nodup_append]
  refine ⟨left,right.filter _,?_⟩
  intro key known
  intro other inRight eq
  subst other
  have absent := (List.mem_filter.mp inRight).2
  rw [found key known] at absent
  contradiction

theorem unpack (filters : List Diff.Filter) (raw : Except String ByteArray) (idx : Diff.Index) :
    untar filters raw = .ok idx ↔
      ∃ bytes, raw = .ok bytes ∧ DiffFiles.index filters bytes = .ok idx := by
  cases raw with
  | error e => simp [untar,Except.bind,Except.mapError]
  | ok bytes =>
    cases h : DiffFiles.index filters bytes <;> simp [untar,Except.bind,Except.mapError,h]

theorem unique_files {filters : List Diff.Filter} {x y : Except String ByteArray}
    {a b : Diff.Index} (first : untar filters x = .ok a) (second : untar filters y = .ok b) :
    ((Diff.pairs a b).map (·.name)).Nodup := by
  obtain ⟨_,_,one⟩ := (unpack ..).mp first
  obtain ⟨_,_,two⟩ := (unpack ..).mp second
  obtain ⟨distinct,keys⟩ := DiffFiles.index_valid one
  exact no_duplicate a b distinct (DiffFiles.index_valid two).1 fun name mem =>
    by simpa using (keys name).mp mem

theorem all_names {filters : List Diff.Filter} {x y : Except String ByteArray}
    {a b : Diff.Index} (first : untar filters x = .ok a) (second : untar filters y = .ok b)
    (name : String) :
    name ∈ (Diff.pairs a b).map (·.name) ↔ name ∈ a.refs ∨ name ∈ b.refs := by
  obtain ⟨_,_,one⟩ := (unpack ..).mp first
  obtain ⟨_,_,two⟩ := (unpack ..).mp second
  have ak := (DiffFiles.index_valid one).2 name
  have bk := (DiffFiles.index_valid two).2 name
  rw [labels, List.mem_append,List.mem_filter,ak,bk]
  by_cases h : name ∈ a.refs <;> simp [h]

theorem rendered (j : Job) (a b : Diff.Index) (p : Wire.Packet) :
    finish j a b = .ok p ↔ ∃ text, Diff.format j.opts j.before j.after (Diff.pairs a b) = .ok text ∧
      p.metadata = .str text ∧ p.body = ByteArray.empty := by
  cases p
  unfold finish
  cases eq : Diff.format j.opts j.before j.after (Diff.pairs a b) <;> simp [eq_comm]

variable {m : Type → Type} [Monad m] [LawfulMonad m]
    (decode : ByteArray → m (Except String ByteArray)) (j : Job)

theorem first_error {msg : String} (bad : decode j.left = pure (.error msg)) :
    run decode j = pure (.error {code := "EDIFFUNTAR",message := msg}) := by
  simp [run,bad,untar,Except.bind,Except.mapError]

theorem second_error {raw : Except String ByteArray} {a : Diff.Index} {msg : String}
    (before : decode j.left = pure raw) (ok : untar j.filters raw = .ok a)
    (bad : decode j.right = pure (.error msg)) :
    run decode j = pure (.error {code := "EDIFFUNTAR",message := msg}) := by
  simp [run,before,ok,bad]
  rfl

theorem compare_archives {x y : ByteArray} {a b : Diff.Index}
    (before : decode j.left = pure (.ok x)) (after : decode j.right = pure (.ok y))
    (one : DiffFiles.index j.filters x = .ok a) (two : DiffFiles.index j.filters y = .ok b) :
    run decode j = pure (finish j a b) := by
  simp [run,before,after,untar,Except.bind,Except.mapError,one,two]

end Vnpm.Api.DiffCompare
