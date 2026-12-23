import Vnpm.Api.ArbLockDocument

namespace Vnpm.Api.ArbLockDocument
open Lockfile.Conflict

theorem ordinary (s : String) (h : hasConflict s = false) :
    plan (.str s) = .ok .null := by simp [plan,sections,h]

theorem pieces (s : String) (h : hasConflict s = true) :
    plan (.str s) = .ok (.arr [.str (split s).base,.str (split s).ours,.str (split s).theirs]) := by
  simp [plan,sections,h]

theorem style (s : String) :
    plan (.arr [.str s,.bool true]) =
    .ok (.arr [.str (Package.rawLayout s).newline,.str (Package.rawLayout s).indent]) := by
  simp [plan,Document.read]

theorem syntax_error (s : String) :
    plan (.arr [.str s,.bool false]) =
    .ok (.arr [.num ⟨(JsonError.original s).1,0⟩,.str (JsonError.describe s)]) := by
  simp [plan,Document.read]

theorem edits_preserved (ops : List Edit) : (order ops).Perm (ops.filter Edit.allowed) := by
  let live := ops.filter Edit.allowed
  let rem := fun e : Edit => e.op == .remove
  let rep := fun e : Edit => e.op == .replace
  let add := fun e : Edit => e.op == .add
  have split := List.filter_append_perm rep (live.filter fun e => !rem e)
  have first : (fun e => rep e && !rem e) = rep := by
    funext e
    unfold rep rem
    cases e.op <;> rfl
  have second : (fun e => !rep e && !rem e) = add := by
    funext e
    unfold rep rem add
    cases e.op <;> rfl
  rw [List.filter_filter (p := rep) (q := fun e => !rem e),first,
    List.filter_filter (p := fun e => !rep e) (q := fun e => !rem e),second] at split
  unfold order
  rw [List.append_assoc]
  exact ((List.reverse_perm _).append split).trans (List.filter_append_perm rem live)

theorem removals_reversed (ops : List Edit) :
    (order ops).filter (·.op == .remove) =
    ((ops.filter Edit.allowed).filter (·.op == .remove)).reverse := by
  let p := fun e : Edit => e.op == .remove
  have other (op : Op) (h : op ≠ .remove) (l : List Edit) :
      (l.filter (·.op == op)).filter p = [] := by
    rw [List.filter_filter, List.filter_eq_nil_iff]
    intro e _
    unfold p
    cases e.op <;> cases op <;> first | contradiction | decide
  simp only [order,List.filter_append,List.filter_reverse]
  rw [other .replace (by decide), other .add (by decide)]
  simp

theorem excludes (ops : List Edit) (e : Edit) (h : e ∈ order ops)
    (key : String) (mem : key ∈ e.path) : key ∉ protectedKeys := by
  have ok := (List.mem_filter.mp ((edits_preserved ops).mem_iff.mp h)).2
  have hkey := (List.all_eq_true.mp ok) key mem
  simpa using hkey

theorem same_content (base ours : Json) (s : base == ours)
    (put del : List String) (depth : Nat) :
    changes base ours put del (depth+1) = .ok #[] := by
  rw [changes]
  simp [s,pure,Except.pure]

theorem depth_exceeded (base ours : Json) (put del : List String) :
    changes base ours put del 0 = .error "conflict exceeds JSON nesting limit" := by rfl

theorem preserves_program (base ours : Json) (ops : List Edit)
    (success : program base ours 1025 = .ok ops) :
    plan (.arr [.str "merge",base,ours]) = .ok (.arr (ops.map encode)) := by
  simp [plan,edits,success]

theorem no_scalar_base (ours : Json) :
    plan (.arr [.str "merge",.null,ours]) = .ok (.str "both arguments must be objects or arrays") := by
  rfl

theorem malformed_parts (base : Json) :
    plan (.arr [.str "merge",.arr [base]]) = .error invalid := by rfl

end Vnpm.Api.ArbLockDocument
