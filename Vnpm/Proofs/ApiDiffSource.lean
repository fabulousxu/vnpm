import Vnpm.Api.DiffSource
import Vnpm.Proofs.ApiPackInput
import Vnpm.Proofs.ApiGitPrepare

namespace Vnpm.Api.DiffSource

open Package Registry.SourcePolicy Lifecycle

theorem permission (s : Spec.Result) (p : Json) (root exception : Bool) :
    Pack.permission s p root exception = .ok () ↔
      exception = true ∨ allowed (Pack.lookup p (kind s)) root = true := by
  cases exception <;> simp [Pack.permission]

theorem inspected {ctx : Spec.Context} {s : Spec.Result} {p out : Json}
    (ok : request ctx s p = .ok out) :
    allowed (Pack.lookup p (kind s)) true = true ∧ PackInput.replay ctx s = true ∧
    out = PackInput.describe s true false := by
  unfold request at ok
  obtain ⟨⟨⟩,auth,step⟩ := (bound_success ..).mp ok
  split at step
  · contradiction
  · rename_i check
    cases step
    exact ⟨by simpa [permission] using auth,by simpa using check,rfl⟩

theorem denied_request (ctx : Spec.Context) (s : Spec.Result) (p out : Json)
    (blocked : Pack.lookup p (kind s) = "none") : request ctx s p ≠ .ok out := by
  intro ok
  simpa [allowed,blocked] using (inspected ok).1

theorem git_request {ctx : Spec.Context} {s : Spec.Result} {p out : Json} {g : Spec.Git}
    (git : s.source = .git g) (ok : request ctx s p = .ok out) :
    ∃ parsed, Spec.parse ctx s.request.raw = .ok parsed ∧ parsed.source = .git g :=
  PackInput.reparse _ _ _ git (inspected ok).2.1

theorem resolved {ctx : Spec.Context} {s : Spec.Result} {raw source : String}
    {p settings out : Json} {root : Bool}
    (ok : transfer ctx s raw source p settings root = .ok out) :
    target s raw source = true ∧
    (source = "registry" ∨ allowed (Pack.lookup p (kind s)) root = true) ∧
    out = Pack.describe s (!(s.type == "directory" && Prepare.allowed (scripts ctx raw settings) raw)) false := by
  unfold transfer at ok
  split at ok
  · contradiction
  · rename_i valid
    obtain ⟨⟨⟩,auth,step⟩ := (bound_success ..).mp ok
    cases step
    exact ⟨by simpa using valid,by simpa [permission] using auth,rfl⟩

theorem exception_url {ctx : Spec.Context} {s : Spec.Result} {raw source : String}
    {p settings out : Json} {root : Bool}
    (ok : transfer ctx s raw source p settings root = .ok out)
    (blocked : allowed (Pack.lookup p (kind s)) root = false) :
    source = "registry" ∧ s.type = "remote" ∧ s.fetch? = some raw := by
  obtain ⟨valid,perm,_⟩ := resolved ok
  have h := perm.resolve_right (by simp [blocked])
  subst source
  exact ⟨rfl,by simpa [target] using valid⟩

theorem local_target {ctx : Spec.Context} {s : Spec.Result} {raw source : String}
    {p settings out : Json} {root : Bool}
    (ok : transfer ctx s raw source p settings root = .ok out)
    (path : source = "directory" ∨ source = "file") :
    s.type = source ∧ s.fetch? = some raw ∧ Pack.absolute raw = true := by
  have h := (resolved ok).1
  rcases path with rfl|rfl <;> simpa [target,and_assoc] using h

theorem no_output_file {ctx : Spec.Context} {s : Spec.Result} {raw source : String}
    {p settings out : Json} {root : Bool}
    (ok : transfer ctx s raw source p settings root = .ok out) : out.get "write" = .bool false := by
  rw [(resolved ok).2.2,Pack.write_selected]

theorem hooks {ctx : Spec.Context} {s : Spec.Result} {raw source : String}
    {p settings out : Json} {root : Bool}
    (ok : transfer ctx s raw source p settings root = .ok out) :
    out.get "hooks" = .bool true ↔ s.type = "directory" ∧
      Prepare.allowed (scripts ctx raw settings) raw = true := by
  rw [(resolved ok).2.2,Pack.hook_scope]
  simp

theorem explicit_prepare {ctx : Spec.Context} {s : Spec.Result} {raw source : String}
    {p settings out : Json} {root : Bool}
    (ok : transfer ctx s raw source p settings root = .ok out)
    (run : out.get "hooks" = .bool true) : settings.get "ignore" = .bool false := by
  have h := ((hooks ok).mp run).2
  simp only [Prepare.allowed,Bool.and_eq_true] at h
  simpa [scripts,PackGitPrepare.access] using h.1

theorem refusal {ctx : Spec.Context} {s : Spec.Result} {raw source : String}
    {p settings out : Json} {root : Bool}
    (ok : transfer ctx s raw source p settings root = .ok out)
    (blocked : AllowScripts.verdict (Prepare.subject ctx raw) (settings.get "allow").fields = some false)
    (ordinary : settings.get "all" ≠ .bool true) : out.get "hooks" ≠ .bool true := by
  intro run
  have h := ((hooks ok).mp run).2
  simp [Prepare.allowed,scripts,PackGitPrepare.access,ordinary,blocked] at h

end Vnpm.Api.DiffSource
