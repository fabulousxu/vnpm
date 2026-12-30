import Vnpm.Commands.Install
import Vnpm.Commands.Run

namespace Vnpm.InstallTest

open CLI Vnpm.Runtime

private def flush (session : Script.Session) (result : Result) : IO Result := do
  let pending ← session.pending.swap ""
  if pending.isEmpty then return result
  if let .ok first := Json.parse pending then
    if let .ok second := Json.parse result.stdout then
      if let some err := second.get? "error" then
        return {result with stdout := (first.set "error" err).render "  " ++ "\n"}
  return {result with stdout := pending ++ result.stdout}

/-- The two inner commands share npm_command and notices with the outer CLI.
    Only install receives the positional arguments. -/
def run (loaded : Loaded) (doc : CommandDoc) (args : List String)
    (snapshot : Config.Layers) : IO Result := do
  let cfg := loaded.config
  let some install := (Lifecycle.Install.nested doc.path).bind (lookupDoc? "") |
    return usageError cfg doc
  let some test := lookupDoc? "" "test" | return usageError cfg doc
  let session ← Script.session doc.path
  let start ← Runtime.DevEngines.before loaded
  if start.exitCode != 0 then return start
  Script.diagnostic start.stderr
  let installer := Install.invocation install.path snapshot loaded
  let result ← InstallCommand.run installer install args (some session)
  unless Lifecycle.Install.proceed result.exitCode do return result
  Script.diagnostic result.stderr
  if cfg.flag "json" then session.pending.set result.stdout
  else Script.standard result.stdout
  let review ← Runtime.DevEngines.before loaded
  if review.exitCode != 0 then return ← flush session review
  Script.diagnostic review.stderr
  flush session (← RunCommand.run loaded test [] (some session))

end Vnpm.InstallTest
