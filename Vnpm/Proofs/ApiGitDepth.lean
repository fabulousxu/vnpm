import Vnpm.Proofs.ApiPackGitNetwork

namespace Vnpm.Api.PackGitNetwork

open Package

theorem shallow_choice (u : GitRemote.Endpoint) (value : Json) (depth : Bool) :
    shallow u value = .ok depth ↔
    value = .bool depth ∨ (value = .null ∧ depth = defaults.contains u.authority) := by
  cases value <;> simp [shallow,eq_comm]

theorem transfer_ok (job : Job) (value : Json) (seen : Bool) (t : Transfer)
    (ok : transfer job value seen = .ok t) :
    t.job = job ∧ shallow job.endpoint value = .ok t.shallow ∧
      (t.reuse = true ↔ job.source.root = false ∧ seen = true) := by
  unfold transfer at ok
  obtain ⟨_,pick,rest⟩ := (bound_success ..).mp ok
  cases rest
  exact ⟨rfl,pick,by simp⟩

theorem explicit (job : Job) (depth seen : Bool) (t : Transfer)
    (ok : transfer job (.bool depth) seen = .ok t) :
    t.shallow = depth := by
  have valid := (transfer_ok _ _ _ _ ok).2.1
  simpa [shallow,eq_comm] using valid

theorem policy (job : Job) (seen : Bool) (t : Transfer)
    (ok : transfer job .null seen = .ok t) :
    t.shallow = true ↔ job.endpoint.authority ∈ defaults := by
  have valid := (transfer_ok _ _ _ _ ok).2.1
  simp [shallow] at valid
  rw [← valid]
  simp

theorem unadvertised (u : GitRemote.Endpoint) (shallow : Bool) :
    GitRemote.args u .mirror shallow = GitRemote.args u .mirror false := by
  cases shallow <;> rfl

theorem branch_depth (u : GitRemote.Endpoint) (ref : String)
    (valid : GitSource.safeRef ref = true) :
    (GitRemote.args u (.branch ref) true).toList.drop 17 =
      ["clone","--bare","--branch=" ++ ref,"--depth=1","--no-local",
       "--no-recurse-submodules","--template=","--",u.url,"store"] := by
  simp only [GitRemote.args,GitRemote.depth,valid,ite_true,Bool.and_self]
  rfl

theorem invalid_branch (u : GitRemote.Endpoint) (ref : String) (shallow : Bool)
    (bad : GitSource.safeRef ref = false) :
    GitRemote.args u (.branch ref) shallow = GitRemote.args u .mirror false := by
  simp [GitRemote.args,GitRemote.depth,bad]

theorem head_depth (u : GitRemote.Endpoint) :
    (GitRemote.args u .bare true).toList.drop 17 =
      ["clone","--bare","--depth=1","--no-local","--no-recurse-submodules",
       "--template=","--",u.url,"store"] := by
  rfl

end Vnpm.Api.PackGitNetwork
