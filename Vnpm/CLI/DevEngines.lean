import Vnpm.Package.DevEngines
import Vnpm.Install.Command
import Vnpm.CLI.ScriptLog

namespace Vnpm.CLI.DevEngines

open Config Package.DevEngines

def code := "EBADDEVENGINES"

def detail (cfg : Layers) (f : Finding) : String :=
  let values := Json.obj [("current", f.current), ("required", f.required)]
  Inspect.value (some values) (cfg.string "color" == "always") 2

def result (cfg : Layers) (r : Review) : Result := Id.run do
  let mut stderr := ""
  for (failure, i) in r.warnings.zipIdx do
    stderr := stderr ++ Install.Command.warning cfg code (summary failure (i == 0)) ++
      Install.Command.warning cfg code (detail cfg failure)
  let some f := r.blocked | return { stderr }
  let message := summary f
  let log := ScriptLog.line cfg "error"
  let stdout := if cfg.flag "json" then jsonError code message "[object Object]" else ""
  stderr := stderr ++ log "code" code ++ log code message ++
    log code (detail cfg f) ++ exitLog cfg
  return {exitCode := 1, stdout, stderr}

end Vnpm.CLI.DevEngines
