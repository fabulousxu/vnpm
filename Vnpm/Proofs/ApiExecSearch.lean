import Vnpm.Api.ExecSearch

namespace Vnpm.Exec

theorem interactive_empty (cmd : String) (args inputs : List String) :
    immediate cmd args inputs = true ↔ cmd = "" ∧ args = [] ∧ inputs = [] := by
  simp [immediate,and_assoc]

theorem command_probe (args inputs : List String) :
    swap args inputs = true ↔ args ≠ [] ∧ inputs = [] := by
  simp [swap]

theorem preserve_requested (args : List String) (head : String) (tail : List String)
    (project binary : Option String) :
    search args (head :: tail) project binary = {packages := head :: tail} := by
  simp [search,swap]

theorem own_priority (cmd path : String) (rest : List String) (binary : Option String) :
    search (cmd :: rest) [] (some path) binary = {packages := [path], own := true} := by
  simp [search,swap]

theorem directory_hit (cmd path : String) (rest : List String) :
    search (cmd :: rest) [] none (some path) = {direct := some path} := by
  simp [search,swap]

theorem own_evidence {args inputs : List String} {project binary : Option String}
    (h : (search args inputs project binary).own) :
    args ≠ [] ∧ inputs = [] ∧
      ∃ path, project = some path ∧ (search args inputs project binary).packages = [path] := by
  cases args <;> cases inputs <;> cases project <;> cases binary <;> simp [search,swap] at h ⊢

theorem requires_replacement (args inputs : List String) (project binary : Option String) :
    (search args inputs project binary).replace = true ↔
      args ≠ [] ∧ inputs = [] ∧ project = none ∧ binary = none := by
  cases args <;> cases inputs <;> cases project <;> cases binary <;> simp [search,swap]

theorem direct_provenance {args inputs : List String} {project binary : Option String}
    {path : String} (h : (search args inputs project binary).direct = some path) :
    args ≠ [] ∧ inputs = [] ∧ project = none ∧ binary = some path := by
  cases args <;> cases inputs <;> cases project <;> cases binary <;> simp [search,swap] at h ⊢
  exact h

end Vnpm.Exec
