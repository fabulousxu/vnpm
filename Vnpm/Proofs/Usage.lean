import Vnpm.CLI.Usage

namespace Vnpm.CLI

/-- The exact short-help budget includes both endpoints of the gutter
    interval. A zero-width PTY takes the same path as a pipe. -/
theorem Usage.nameWidth_spec (n : Nat) :
    nameWidth (some n) = if n = 0 ∨ 76 ≤ n then 60 else if n ≤ 40 then 24 else n - 16 := by
  cases n with
  | zero => decide
  | succ n =>
    change min 60 (max 24 (n.succ - 16)) = _
    split
    · omega
    · split <;> omega

theorem Usage.nameWidth_bounds (columns : Option Nat) :
    24 ≤ nameWidth columns ∧ nameWidth columns ≤ 60 := by
  cases columns with
  | none => decide
  | some n =>
    rw [nameWidth_spec]
    split
    · omega
    · split <;> omega

theorem lookupDoc_sound {parent name : String} {doc : CommandDoc}
    (h : lookupDoc? parent name = some doc) :
    doc ∈ commandDocs ∧ doc.parent = parent ∧ doc.name = name := by
  unfold lookupDoc? at h
  exact ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

/-- A help request never routes to execution, even with unknown subcommands. -/
theorem route_help_no_run (doc target : CommandDoc) (raw parent : String)
    (args rest : List String) :
    route true doc raw args parent ≠ .run target rest := by
  unfold route
  split
  · simp
  · dsimp only
    split
    · simp
    · split <;> simp

end Vnpm.CLI
