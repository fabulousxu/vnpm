import Vnpm.Lifecycle.Prepare
import Vnpm.Runtime.BuildScripts
import Vnpm.Runtime.Tarball

namespace Vnpm.Runtime.Prepare

open CLI Lifecycle.Prepare

/-- The refreshed document controls both file selection and the packed
    manifest. The caller has already enforced the allowed source types.
    No post-prepare hook is scheduled by pacote's directory fetcher. -/
def run (loaded : Loaded) (session : Script.Session) (access : Policy)
    (path : String) (doc : Package.Document) (pkg : Json) (label : String) (claim : Option String := none) :
    IO (Except Result (Package.Document × Json)) := do
  let some cmd := command access path pkg | return .ok (doc,pkg)
  let node := Graph.Node.create path "" pkg
  for attempt in [:2] do
    let some failure ← BuildScripts.invoke loaded session node "prepare" cmd (env path claim) | break
    if failure.errorCode != "ENOENT" then return .error failure
    Script.diagnostic (HttpClient.retryWarning loaded.config label claim)
    if attempt == 1 then return .error failure
  match ← readDocument loaded.config path with
  | .error err => return .error err
  | .ok fresh => return .ok (fresh,← normalizedPackage path fresh.content)

end Vnpm.Runtime.Prepare
