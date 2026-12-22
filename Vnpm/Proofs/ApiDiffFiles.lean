import Vnpm.Api.DiffFiles

namespace Vnpm.Api.DiffFiles

open Vnpm.Archive

theorem first_position (idx : Diff.Index) (name : String) (file : Diff.File) :
    (idx.put name file).order =
      if idx.refs.contains name then idx.order else idx.order.push name := rfl

theorem overwrite (idx : Diff.Index) (name : String) (a b : Diff.File) :
    ((idx.put name a).put name b).order = (idx.put name b).order ∧
    ∀ (k : String), ((idx.put name a).put name b).refs[k]? = (idx.put name b).refs[k]? := by
  constructor
  · simp [Diff.Index.put]
  · intro k
    by_cases same : name = k <;> simp [Diff.Index.put, Std.HashMap.getElem?_insert, same]

theorem lookup (idx : Diff.Index) (key : String) (file : Diff.File) :
    row (idx.put key file) key = .ok (.arr [.str key,.str file.content,.str file.mode]) := by
  simp [row,Diff.Index.put]

theorem other (idx : Diff.Index) (key name : String) (file : Diff.File) (different : key ≠ name) :
    row (idx.put key file) name = row idx name := by
  simp [row, Diff.Index.put, Std.HashMap.getElem?_insert, different]

theorem label_ok (name out : String) (ok : key name = .ok out) :
    out = label name ∧ out.startsWith "/" = false ∧
      ∃ path, Vnpm.Archive.path name = .ok path := by
  unfold key at ok
  split at ok
  · contradiction
  · split at ok
    · contradiction
    · cases ok
      exact ⟨rfl,by simp_all,_,by assumption⟩

theorem eligible_iff (filters : List Diff.Filter) (h : Tar.Header) :
    eligible filters h = true ↔
      (h.kind = 48 ∨ h.kind = 0) ∧ h.name.isEmpty = false ∧ h.name.endsWith "/" = false ∧
      (filters = [] ∨ ∃ f ∈ filters, f.accept (Diff.normalize h.name) = true) := by
  simp [eligible,Diff.matchesName,and_assoc]

theorem ignore (filters : List Diff.Filter) (idx : Diff.Index) (h : Tar.Header)
    (data : ByteArray) (no : eligible filters h = false) :
    add filters idx h data = .ok idx := by
  simp [add,no,pure,Except.pure]

theorem symlink (filters : List Diff.Filter) (idx : Diff.Index) (h : Tar.Header)
    (data : ByteArray) (link : h.kind = 49 ∨ h.kind = 50) :
    add filters idx h data = .ok idx := by
  apply ignore
  rcases link with eq | eq <;> simp [eligible,eq]

theorem refused (filters : List Diff.Filter) (idx : Diff.Index) (h : Tar.Header)
    (data : ByteArray) (message : String) (yes : eligible filters h = true)
    (unsafePath : Vnpm.Archive.path h.name = .error message) :
    add filters idx h data = .error message := by
  simp [add,yes,key,unsafePath,bind,Except.bind]

theorem included (filters : List Diff.Filter) (idx next : Diff.Index) (h : Tar.Header)
    (data : ByteArray) (yes : eligible filters h = true)
    (ok : add filters idx h data = .ok next) :
    row next (label h.name) = .ok (.arr [.str (label h.name),.str (Utf8.decode data),
      .str ("100" ++ String.ofList (Nat.toDigits 8 (h.mode % 4096)))]) := by
  cases hk : key h.name with
  | error e => simp [add,yes,hk,bind,Except.bind] at ok
  | ok name =>
    have eq := (label_ok _ _ hk).1
    subst name
    simp [add,yes,hk,bind,Except.bind,pure,Except.pure] at ok
    subst next
    apply lookup

theorem rejected_input (filters : List Diff.Filter) (reason : String) :
    reply filters (.error reason) = .error {code := "EDIFFUNTAR",message := reason} := rfl

theorem empty_body (filters : List Diff.Filter) (decoded : Except String ByteArray) (p : Wire.Packet)
    (ok : reply filters decoded = .ok p) : p.body = ByteArray.empty := by
  unfold reply at ok
  split at ok
  · cases ok; rfl
  · contradiction

end Vnpm.Api.DiffFiles
