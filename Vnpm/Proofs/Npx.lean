import Vnpm.CLI.Npx

namespace Vnpm.CLI.Npx

theorem passed (s : State) (args : List String) (ready : s.mode = .arguments) :
    args.foldl step s = {s with words := args.reverse ++ s.words} := by
  induction args generalizing s with
  | nil => simp
  | cons arg args ih =>
    have h : step s arg = push s arg .arguments := by simp [step,forward,ready]
    rw [List.foldl_cons, h, ih _ rfl]
    simp [push,ready]

theorem delimiter (s : State) (args : List String)
    (enabled : s.mode = .flags ∨ s.mode = .possible) :
    (("--" :: args).foldl step s).args = s.args ++ "--" :: args ∧
    (("--" :: args).foldl step s).removed = s.removed := by
  have h : step s "--" = push s "--" .arguments := by
    rcases enabled with h|h <;> simp [step,forward,h,positional]
  rw [List.foldl_cons,h,passed _ _ rfl]
  simp [State.args,push]

theorem first_positional {s : State} {arg : String} (args : List String)
    (flags : s.mode = .flags) (plain : arg.startsWith "-" = false) (notSep : arg ≠ "--") :
    ((arg :: args).foldl step s).args = s.args ++ "--" :: arg :: args ∧
    ((arg :: args).foldl step s).removed = s.removed := by
  have h : step s arg = push (push s "--") arg .arguments := by
    simp [step,forward,flags,positional,notSep,plain]
  rw [List.foldl_cons,h,passed _ _ rfl]
  simp [State.args,push]

theorem preserve_value (s : State) (arg : String) (expects : s.mode = .value) :
    step s arg = push s arg := by simp [step,forward,expects]

theorem removed_value (s : State) (arg : String) (cut : s.mode = .discard) :
    step s arg = {s with mode := .flags} := by simp [step,forward,cut]

theorem exec_first (args : List String) : (rewrite args).args.head? = some "exec" := rfl

end Vnpm.CLI.Npx
