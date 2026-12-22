import Vnpm.Api.PackInput
import Vnpm.Proofs.ApiStore

namespace Vnpm.Api.PackInput

open Package Registry.SourcePolicy

theorem same_git_iff (g : Spec.Git) (s : Spec.Result) :
    sameGit g s = true ↔ s.source = .git g := by
  unfold sameGit
  cases h : s.source <;> simp

theorem reparse (ctx : Spec.Context) (s : Spec.Result) (g : Spec.Git) (git : s.source = .git g)
    (ok : replay ctx s = true) :
    ∃ parsed, Spec.parse ctx s.request.raw = .ok parsed ∧ parsed.source = .git g := by
  simp only [replay,git] at ok
  cases h : Spec.parse ctx s.request.raw with
  | ok parsed => exact ⟨parsed,rfl,(same_git_iff g parsed).mp (by simpa [h,Except.toOption] using ok)⟩
  | error e => simp [h,Except.toOption] at ok

theorem route (s : Spec.Result) :
    kind s ∈ ["directory","file","registry","remote","git"] := by
  unfold kind Spec.Result.registry Spec.Result.type
  cases h : s.source with
  | path f => cases h : f.archive <;> simp [h]
  | _ => simp

theorem registry_iff (s : Spec.Result) : kind s = "registry" ↔ s.registry = true := by
  unfold kind Spec.Result.registry Spec.Result.type
  cases h : s.source with
  | path f => cases h : f.archive <;> simp [h]
  | _ => simp

theorem directory_iff (s : Spec.Result) :
    kind s = "directory" ↔ ∃ f, s.source = .path f ∧ f.archive = false := by
  unfold kind Spec.Result.registry Spec.Result.type
  cases h : s.source with
  | path f => cases h : f.archive <;> simp [h]
  | _ => simp

theorem hooks_only_for_directory (s : Spec.Result) (ignore write : Bool) :
    (Pack.describe s ignore write).get "hooks" = .bool true ↔
      kind s = "directory" ∧ ignore = false := by
  rw [Pack.hook_scope]
  unfold kind Spec.Result.registry Spec.Result.type
  cases s.source with
  | registry c => cases c <;> simp [Spec.Constraint.type]
  | _ => simp

theorem invalid_input (i : Input) (bad : valid i = false) (policy : Json) (ignore write : Bool) :
    prepare i policy ignore write = .error invalid := by
  unfold prepare parse
  simp only [bad,Bool.not_false,ite_true]
  rfl

theorem decision (ctx : Spec.Context) (s : Spec.Result) (policy : Json)
    (ignore write : Bool) (out : Json) (ok : decideSource ctx s policy ignore write = .ok out) :
    Pack.authorize s policy true false = .ok () ∧ replay ctx s = true ∧
      out = .arr [.str (kind s),.str s.request.raw,Pack.describe s ignore write] := by
  unfold decideSource at ok
  obtain ⟨_,auth,step⟩ := (bound_success ..).mp ok
  split at step
  · contradiction
  · rename_i allowed
    cases step
    exact ⟨auth,by simpa using allowed,rfl⟩

theorem resolved (i : Input) (policy : Json) (ignore write : Bool) (out : Json)
    (ok : prepare i policy ignore write = .ok out) :
    valid i = true ∧ ∃ s, parse i = .ok s ∧ Pack.authorize s policy true false = .ok () ∧
      replay (context i) s = true ∧ out = describe s ignore write := by
  cases h : valid i with
  | false => rw [invalid_input i h] at ok; contradiction
  | true =>
    obtain ⟨s,source,step⟩ := (bound_success ..).mp ok
    exact ⟨rfl,s,source,decision _ _ _ _ _ _ step⟩

theorem disallowed (ctx : Spec.Context) (s : Spec.Result) (policy : Json) (ignore write : Bool)
    (kindBlocked : kind s ≠ "directory") (stop : Pack.lookup policy (kind s) = "none") (out : Json) :
    decideSource ctx s policy ignore write ≠ .ok out := by
  intro ok
  exact Pack.obey_policy s policy true kindBlocked stop (decision _ _ _ _ _ _ ok).1

end Vnpm.Api.PackInput
