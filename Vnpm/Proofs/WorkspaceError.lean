import Vnpm.Runtime.WorkspaceError
import Vnpm.Package.Normalize

namespace Vnpm.Package.Normalize

theorem requireContent_iff (data out : Json) :
    requireContent data = .ok out ↔ out = data ∧
      ((∃ xs, data = .arr xs) ∨ (∃ fields, data = .obj fields)) := by
  cases data <;> simp [requireContent, Update.truthy] <;> grind

theorem noContent {data : Json} (absent : Update.truthy data = false) :
    requireContent data = .error "Can not normalize without content" := by
  simp [requireContent,absent]

end Vnpm.Package.Normalize

namespace Vnpm.Runtime.WorkspaceError

theorem directory_status (path : String) :
    (directory path).startup.result.exitCode = 235 ∧
      (directory path).code = "EISDIR" ∧ (directory path).startup.result.stdout = "" := by
  exact ⟨rfl,rfl,rfl⟩

theorem startup_status (e : WorkspaceError) :
    e.startup.result.exitCode = 235 ↔ ∃ p, e = directory p := by
  cases e <;> simp [startup, LoadFailure.result]

theorem startup_failure (e : WorkspaceError) :
    e.startup.result.exitCode ≠ 0 ∧ e.startup.result.stdout = "" := by
  cases e <;> simp [startup, LoadFailure.result, CLI.Result.configError, CLI.Result.failure]

theorem invalid_content (path why : String) :
    (invalidContent path why).code = "" ∧
      (invalidContent path why).startup.result.stderr =
        "Exit prior to config file resolving\ncause\n" ++ why ++ "\n" := by
  simp [code, startup, LoadFailure.result, message, CLI.Result.configError,
    CLI.Result.failure, String.append_assoc]
  rfl

theorem declaration_code (why : String) :
    (config why).code = "EWORKSPACESCONFIG" ↔ why = "workspaces config expects an Array" := by
  simp [code,Workspaces.configCode]

theorem failure_class (e : WorkspaceError) :
    e.code = "EJSONPARSE" ↔ ∃ path why, e = invalidManifest path why := by
  cases e <;> simp [code,Workspaces.configCode]
  split <;> decide

end Vnpm.Runtime.WorkspaceError
