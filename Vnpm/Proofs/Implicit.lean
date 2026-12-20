import Vnpm.Lifecycle.Implicit
import Vnpm.Runtime.Reify
import Vnpm.Runtime.Transaction

namespace Vnpm.Lifecycle.Implicit

theorem review_snapshot (strict : Bool) (policy : AllowScripts.Resolution) :
    (snapshot strict policy).access.review = some policy.entries ↔ strict := by
  cases strict <;> simp [snapshot,Snapshot.access]

theorem no_project_grant (s : Snapshot) (cfg : Config.Layers) :
    (s.access.build cfg).entries = [] := rfl

theorem restore_iff (strict : Bool) (policy : AllowScripts.Resolution) (code : String) :
    (snapshot strict policy).restore code ↔ strict ∧ code = "ESTRICTALLOWSCRIPTS" := by
  cases strict <;> simp [snapshot,Snapshot.restore]

theorem retained_on_failure {s : Snapshot} {code : String} (denied : s.restore code)
    (removed : List String) : s.early removed = [] ∧ s.after removed false = [] := by
  simp [Snapshot.restore] at denied
  simp [Snapshot.early,Snapshot.after,denied.1]

theorem remove_once (s : Snapshot) (removed : List String) :
    s.early removed ++ s.after removed true = removed := by
  cases s with
  | mk review => cases review <;> simp [Snapshot.early,Snapshot.after]

/-- A strict denial is still identifiable after adding install notices,
    even when diagnostic text is disabled. -/
theorem late_reject {cfg : Config.Layers} {settings : Build.Settings} {xs : List Build.Item}
    {links : Bool} {r : CLI.Result} (policy : AllowScripts.Resolution) (notes : String)
    (blocked : CLI.BuildLog.late cfg settings xs links = some r) :
    (snapshot true policy).reject (Runtime.Reify.attach r notes) = true := by
  unfold CLI.BuildLog.late at blocked
  simp only [Id.run, pure, Pure.pure] at blocked
  split at blocked
  · contradiction
  · cases blocked
    rfl

end Vnpm.Lifecycle.Implicit

namespace Vnpm.Runtime.Transaction

theorem restore_content (w : Write) :
    (w.inverse?.map (·.content)) = w.expected ∧
    ∀ r, w.inverse? = some r → r.rel = w.rel ∧ r.expected = some w.content := by
  cases w with
  | mk rel expected content =>
    cases expected <;> simp [Write.inverse?] <;> grind

end Vnpm.Runtime.Transaction
