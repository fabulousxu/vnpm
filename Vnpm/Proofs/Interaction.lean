import Vnpm.Exec.Interaction
import Vnpm.Proofs.CI
import Vnpm.Proofs.ExecCache

namespace Vnpm.Exec

theorem bypass_ci (env : Config.Environment) (off : env.lookup "CI" = some "false") :
    ci env = false := by simp [ci,Config.CI.detect,off]

theorem marker_ci {env : Config.Environment} {key value : String}
    (enabled : env.lookup "CI" ≠ some "false") (member : key ∈ markers)
    (present : env.lookup key = some value) (active : value ≠ "") :
    ci env = true := by
  have h : Config.CI.markers.any (fun k => (env.lookup k).any (!·.isEmpty)) = true := by
    apply List.any_eq_true.mpr
    exact ⟨key,member,by simp [present,active]⟩
  simp only [ci,Config.CI.detect,h,Bool.or_true,Bool.and_true,bne_iff_ne]
  exact enabled

theorem disabled_iff (shell command : String) (tty : Bool) (env : Config.Environment) :
    interaction shell command tty env = .disabled ↔ shell = command ∧ tty ∧ ci env := by
  cases tty <;> cases h : ci env <;> by_cases h' : shell = command <;> simp [interaction,selectMode,h,h']

theorem ci_never_prompts (add : List String) (yes : Option Bool) (tty : Bool)
    {env : Config.Environment} (server : ci env = true) :
    consent add yes tty (ci env) ≠ .ask := by
  intro asked
  simpa [server] using (ask_iff _ _ _ _).mp asked

theorem vendor_disabled (shell : String) {env : Config.Environment} {name : String}
    (named : Config.CI.vendor env = some name) :
    interaction shell shell true env = .disabled :=
  (disabled_iff _ _ _ _).mpr ⟨rfl, rfl, Config.CI.detected_vendor named⟩

end Vnpm.Exec
