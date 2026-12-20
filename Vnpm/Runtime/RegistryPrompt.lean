import Vnpm.Runtime.RegistryAPI
import Vnpm.Runtime.Script
import Vnpm.CLI.Display

namespace Vnpm.Runtime.RegistryAPI

/-- Flush a preview before reading input. A prompt has no trailing newline.
    EOF is distinct from submitting the default answer. -/
def prompt (message : String) : Run String := do
  let out : Output ← get
  Script.diagnostic (CLI.Display.format out.errors)
  Script.standard (CLI.Display.format (out.text ++ message))
  set ({} : Output)
  let line ← (← IO.getStdin).getLine
  if line.isEmpty then throw {exitCode := 1}
  return ((line.dropSuffix "\n").dropSuffix "\r").toString

end Vnpm.Runtime.RegistryAPI
