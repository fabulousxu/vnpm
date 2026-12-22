import Vnpm.Runtime.ApiGit
import Vnpm.Proofs.GitPrepare
import Vnpm.Proofs.ApiPackGit

namespace Vnpm.Api.PackGitPrepare

open Lifecycle

theorem provenance {spec : Package.Spec.Result} {root : Bool} {policy : Json} {home : String}
    {s : PackGit.Source} (ok : PackGit.accept spec root policy home = .ok s) :
    s.preparation = policy.get "preparation" := by
  simp only [PackGit.accept] at ok
  split at ok
  · obtain ⟨_,_,rest⟩ := (bound_success ..).mp ok
    split at rest
    · split at rest
      · cases rest
        rfl
      · contradiction
    · contradiction
  · contradiction

@[simp] theorem flag_ok (b : Bool) (v : Json) :
    flag b v = true ↔ v = .bool b := by
  cases v <;> simp [flag]

@[simp] theorem flag_off (b : Bool) (v : Json) :
    flag b v = false ↔ v ≠ .bool b := by
  rw [← Bool.not_eq_true,flag_ok]

theorem ignored (home resolved : String) (opts pkg : Json)
    (stop : opts.get "ignore" ≠ .bool false) :
    schedule home resolved opts pkg = .ok .passive := by
  have off : (access home opts).ignore = true := by simp [access,stop]
  rw [schedule,GitPrepare.ignored off]
  rfl

theorem denied (home resolved : String) (opts pkg : Json)
    (normal : opts.get "all" ≠ .bool true)
    (deny : AllowScripts.verdict (GitPrepare.subject ⟨"/",home⟩ resolved)
        (opts.get "allow").fields ≠ some true) :
    schedule home resolved opts pkg = .ok .passive := by
  have off : (access home opts).bypass = false := by simp [access,normal]
  rw [schedule,GitPrepare.blocked (source := resolved) off deny]
  rfl

theorem authorized {home resolved : String} {opts pkg : Json} {out : Stage}
    (ok : schedule home resolved opts pkg = .ok out) (active : out ≠ .passive) :
    opts.get "ignore" = .bool false ∧ GitPrepare.required pkg = true ∧
      (opts.get "all" = .bool true ∨
        AllowScripts.verdict (GitPrepare.subject ⟨"/",home⟩ resolved)
          (opts.get "allow").fields = some true) := by
  have ran : GitPrepare.plan (access home opts) resolved pkg (seen opts) ≠ .skip := by
    intro h
    rw [schedule,h] at ok
    exact active (Except.ok.inj ok.symm)
  simpa [access] using GitPrepare.needed ran

theorem install_iff (home resolved : String) (opts pkg : Json) (trail : List String) :
    schedule home resolved opts pkg = .ok (.install trail) ↔
      GitPrepare.plan (access home opts) resolved pkg (seen opts) = .install trail ∧
        opts.get "custom" = .bool false := by
  unfold schedule
  cases GitPrepare.plan (access home opts) resolved pkg (seen opts) <;> simp [resolve]
  split <;> simp_all

theorem bounded {home resolved : String} {opts pkg : Json} {trail : List String}
    (ok : schedule home resolved opts pkg = .ok (.install trail)) :
    resolved ∉ seen opts ∧ trail = seen opts ++ [resolved] ∧ trail.length ≤ 32 :=
  GitPrepare.fresh ((install_iff ..).mp ok).1

theorem no_reinstall {home resolved : String} {opts pkg : Json} (again : resolved ∈ seen opts) :
    schedule home resolved opts pkg = .ok .passive ∨ schedule home resolved opts pkg = .ok .directory := by
  unfold schedule
  rcases GitPrepare.repeated (access := access home opts) (pkg := pkg) again with h | h <;>
    simp [h,resolve]

theorem overflow (home resolved : String) (opts pkg : Json)
    (fresh : resolved ∉ seen opts) (full : 32 ≤ (seen opts).length)
    (on : (access home opts).ignore = false) (need : GitPrepare.required pkg = true)
    (grant : GitPrepare.granted (access home opts) resolved = true) :
    schedule home resolved opts pkg = .error cycle := by
  simp [schedule,GitPrepare.plan,on,need,grant,fresh,full,resolve]

theorem local_child (cache : String) (opts : Json) :
    let args := GitPrepare.options (config cache opts)
    args.getLast? = some "--global=false" ∧ "--no-audit" ∈ args ∧ "--no-save" ∈ args ∧
      "--no-dry-run" ∈ args := GitPrepare.local_scope _

theorem stays_offline (cache : String) (opts : Json) (stop : opts.get "offline" = .bool true) :
    "--offline=true" ∈ GitPrepare.options (config cache opts) := by
  apply GitPrepare.offline
  rw [config,stop]
  rfl

theorem exact_args (cache resolved : String) (opts : Json) (trail : List String) :
    (operation cache resolved opts (some trail)).metadata.get "args" =
      .arr ((GitPrepare.options (config cache opts)).map Json.str) ∧
    (operation cache resolved opts (some trail)).metadata.text "history" = String.intercalate "\n" trail ∧
    (operation cache resolved opts (some trail)).body.isEmpty = true := by
  exact ⟨rfl,rfl,rfl⟩

theorem temporary_child {cache path : String} (ok : workspace cache path = true) :
    let base := cache ++ "/tmp/git-clone"
    let tail := (path.drop base.length).toString
    path.startsWith base = true ∧ tail.length = 6 ∧
      ∀ c ∈ tail.toList, c.isAlphanum = true ∧ c.toNat < 128 := by
  simp only [workspace,Bool.and_eq_true,beq_iff_eq,List.all_eq_true,decide_eq_true_eq] at ok
  exact ⟨ok.1.1,ok.1.2,ok.2⟩

end Vnpm.Api.PackGitPrepare
