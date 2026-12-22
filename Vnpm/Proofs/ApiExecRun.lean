import Vnpm.Api.ExecRun
import Vnpm.Proofs.ExecCommand
import Vnpm.Proofs.Interaction

namespace Vnpm.Api.ExecRun

open Exec

theorem empty_shell (explicit : Option String) (fallback : String) :
    prepare explicit fallback "" [] = .ok ⟨explicit,[],.shift,true⟩ := by
  simp [prepare,invocation]
  rfl

theorem keep_call (explicit : Option String) (fallback call : String) (args : List String)
    (h : call ≠ "") :
    prepare explicit fallback call args =
      .ok ⟨some call,args,.keep,some call == explicit⟩ := by
  simp [prepare,invocation,String.isEmpty_iff,h]
  rfl

theorem interactive_iff (explicit : Option String) (fallback call : String)
    (args : List String) (p : Plan) (ok : prepare explicit fallback call args = .ok p) :
    p.interactive = true ↔ p.script = explicit := by
  unfold prepare at ok
  cases h : invocation ((explicit.filter (!·.isEmpty)).getD fallback) call args <;>
    simp only [h,bind,Except.bind,pure,Except.pure] at ok <;> try contradiction
  cases ok
  simp

theorem posix_plan (explicit : Option String) (fallback name : String) (args : List String)
    (posix : shellBase ((explicit.filter (!·.isEmpty)).getD fallback) ∉ ["cmd","powershell","pwsh"]) :
    prepare explicit fallback "" (name :: args) =
      .ok ⟨some (literal name),args,.replace,some (literal name) == explicit⟩ := by
  simp only [prepare,posix_command posix]
  simp at posix
  simp [posix]
  rfl

theorem safe_word (shell name : String) (args : List String) (p : Plan)
    (posix : shellBase shell ∉ ["cmd","powershell","pwsh"])
    (ok : prepare none shell "" (name :: args) = .ok p) :
    p.script.bind readLiteral = some name ∧ p.args = args := by
  rw [posix_plan none shell _ _ posix] at ok
  cases ok
  simp [literal_roundtrip]

theorem cmd_rejected (shell name : String) (h : shellBase shell = "cmd") (args : List String) (e : Package.Spec.Error)
    (bad : cmdName name = .error e) :
    prepare none shell "" (name :: args) = .error e := by
  simp [prepare,invocation,h,bad]
  rfl

theorem ps_plan (shell name : String) (h : shellBase shell = "pwsh") (args : List String) :
    prepare none shell "" (name :: args) =
      .ok ⟨some ("& " ++ String.intercalate " " ((name :: args).map powershell)),[],.encoded,false⟩ := by
  simp [prepare,invocation,h]
  rfl

theorem disabled_iff (interactive tty server : Bool) :
    selectMode interactive tty server = .disabled ↔ interactive ∧ tty ∧ server := by
  cases interactive <;> cases tty <;> cases server <;> decide

theorem offered_iff (interactive tty server : Bool) :
    selectMode interactive tty server = .introduce ↔ interactive ∧ tty ∧ server = false := by
  cases interactive <;> cases tty <;> cases server <;> decide

theorem no_ci (keys : List String) (node : String) :
    ci (context keys true node) = false := by
  apply bypass_ci
  rfl

end Vnpm.Api.ExecRun
