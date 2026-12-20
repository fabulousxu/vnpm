import Vnpm.Install.WorkspaceUpdate
import Vnpm.Runtime.ExecuteInstall

namespace Vnpm.Runtime.WorkspaceUpdate

open CLI Config

/-- init normalizes the completed manifests again. Aborted templates,
    unreadable manifests and packages without names supply no update. -/
def names (dirs : List String) : IO (List String) := do
  let mut names := #[]
  for dir in dirs do
    let (pkg, err) ← Actual.readManifest dir
    if err.isNone && Package.Update.truthy (pkg.get "name") then
      names := names.push (Inspect.asString (pkg.get "name"))
  return names.toList

/-- No second workspace selection here. The CLI filters may be paths to
    newly created packages and the update list contains package names. -/
def run (loaded : Loaded) (doc : CommandDoc) (members : List String)
    (policy : Lifecycle.Implicit.Snapshot) : IO Result := do
  let cfg := loaded.config
  let some plan := Install.WorkspaceUpdate.plan cfg members | return {}
  let context ← Reify.context loaded doc plan.change (Install.input loaded doc.path)
    (← IO.monoMsNow) none plan.save
  match context with
  | .error e => return e
  | .ok ctx => Reify.execute {ctx with access := policy.access}

end Vnpm.Runtime.WorkspaceUpdate
