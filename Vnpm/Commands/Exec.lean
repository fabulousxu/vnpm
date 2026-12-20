import Vnpm.Runtime.ExecInstall

namespace Vnpm.ExecCommand

open CLI Config Vnpm.Runtime

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  let members ← match ← targets loaded with
    | .error e => return e
    | .ok rows => pure rows
  let call := cfg.string "call"
  if Exec.conflicts call args then return usageError cfg doc
  let policy ← match ← Review.configure loaded true with
    | .error e => return e
    | .ok policy => pure policy
  let packages := (cfg.values "package").map Value.render
  let manifests ← IO.mkRef {}
  let session ← Script.session doc.path
  for member in members do
    Script.diagnostic (Review.warnings cfg policy)
    let target := if Workspaces.requested cfg then some member else none
    let location := Runtime.ExecCommand.location loaded target
    let c := {loaded, location, session, policy, manifests, call : Runtime.ExecCommand.Context}
    let r ← Runtime.ExecCommand.execute c doc args packages
    if r.exitCode != 0 || !r.stdout.isEmpty || !r.stderr.isEmpty then return r
  return {}

end Vnpm.ExecCommand
