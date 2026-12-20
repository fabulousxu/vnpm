import Vnpm.Runtime.SaveInstall

namespace Vnpm.Install.Save

theorem ci_preserves_project (p : Policy) (ci : p.command = "ci") :
    p.manifests = false ∧ p.lock = false := by
  simp [Policy.manifests, Policy.lock, Policy.project, ci]

theorem dry_writes_nothing (p : Policy) (dry : p.dry = true) :
    p.manifests = false ∧ p.lock = false ∧ p.hidden = false := by
  simp [Policy.manifests, Policy.lock, Policy.project, Policy.hidden, dry]

theorem global_writes_no_project_metadata (p : Policy) (g : p.globalMode = true) :
    p.manifests = false ∧ p.lock = false ∧ p.hidden = false := by
  simp [Policy.manifests, Policy.lock, Policy.project, Policy.hidden, g]

theorem update_lock_without_manifest (p : Policy) (project : p.project = true)
    (enabled : p.useLock = true) (update : p.updated = true) (save : p.save = false) :
    p.lock = true ∧ p.manifests = false := by
  simp [Policy.manifests, Policy.lock, project, enabled, update, save]

theorem hidden_is_v3 (s : Lockfile.State) : Lockfile.outputVersion (hidden s) = .num 3 := by
  simp [hidden, Lockfile.outputVersion]

end Vnpm.Install.Save

namespace Vnpm.Runtime.Reify

open Vnpm.Install

theorem ci_write_targets (s : Scheduled) (job : Publication (policy s)) (ci : s.ctx.cmd = "ci")
    (w : Transaction.Write) (included : w ∈ job.writes) :
    w.rel = Save.hiddenFile ∨ w.rel = "yarn.lock" := by
  have allow := job.allowed w included
  have noProject := Save.ci_preserves_project (policy s) ci
  simp [Save.Policy.permits, noProject.1, noProject.2] at allow
  exact allow.2

end Vnpm.Runtime.Reify
