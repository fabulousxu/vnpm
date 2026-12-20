import Vnpm.Runtime.RegistryAPI
import Vnpm.Runtime.Terminal

namespace Vnpm.Runtime.RegistryAPI

def flushPending : Run Unit := do
  let out : Output ← get
  Script.diagnostic (CLI.Display.format out.errors)
  Script.standard (CLI.Display.format out.text)
  set ({queued := out.queued} : Output)

/-- A prompt has no trailing newline. EOF is distinct from submitting
    the default answer. Do not put hidden input into the output state. -/
def prompt (cfg : Config.Layers) (message : String) (hidden := false) : Run String := do
  flushPending
  let answer ← take ((← (Terminal.input message hidden).toBaseIO).mapError fun _ =>
    CLI.commandError cfg "ETERMINAL" "Unable to read terminal input")
  match answer with
  | .line text =>
    if hidden && !cfg.flag "json" then Script.standard "\n"
    return text
  | .cancel =>
    if !cfg.flag "json" then Script.standard "\n"
    throw {CLI.commandError cfg "" "canceled" with errorCode := "ECANCELED"}
  | .done | .eof => throw {exitCode := 1}

end Vnpm.Runtime.RegistryAPI
