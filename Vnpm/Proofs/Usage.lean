import Vnpm.CLI.Usage
import Vnpm.CLI.Definitions

namespace Vnpm.CLI

namespace Definitions

theorem short_declared (defs : List Flag) (name : String) (words : List String) :
    (name, words) ∈ (table defs).shorts ↔
      ∃ d ∈ defs, name ∈ d.shortcuts ∧ words = ["--" ++ d.key] := by
  simp [table,eq_comm]
  constructor
  · rintro ⟨d, mem, short, key, rfl, words⟩
    exact ⟨d, mem, key, words⟩
  · rintro ⟨d, mem, key, words⟩
    exact ⟨d, mem, name, key, rfl, words⟩

theorem select_absent (d : OptionDoc) (opts : Config.Bindings)
    (missing : ∀ key ∈ d.key :: d.aliases, opts.lookup key = none) :
    select opts d = .ok [] := by
  have noneSeen : ((d.key :: d.aliases).filter fun key => (opts.lookup key).isSome) = [] := by
    apply List.filter_eq_nil_iff.mpr
    intro key mem
    simp [missing key mem]
  unfold select
  rw [noneSeen]
  rfl

theorem projected_flags (cfg : Config.Layers) (args : Argv) (d : Flag)
    (values : Config.Bindings) (h : select args.options d.toOptionDoc = .ok values) :
    projectFlags cfg [d] args =
      .ok ⟨{args with options := values}, withDefault d values⟩ := by
  simp [projectFlags,List.mapM_cons,h,bind,Except.bind,pure,Except.pure,Except.mapError]

theorem projected_default (cfg : Config.Layers) (args : Argv) (d : Flag) (v : Config.Value)
    (declared : d.fallback = some v)
    (missing : ∀ key ∈ d.key :: d.aliases, args.options.lookup key = none) :
    projectFlags cfg [d] args = .ok ⟨{args with options := []}, [(d.key,v)]⟩ := by
  rw [projected_flags cfg args d [] (select_absent _ _ missing)]
  simp [withDefault,declared]

theorem explicit_first (d : Flag) (value : Config.Value) (rest : Config.Bindings) :
    withDefault d ((d.key,value) :: rest) = (d.key,value) :: rest := by
  simp [withDefault]

end Definitions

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
