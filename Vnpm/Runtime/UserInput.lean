import Vnpm.Runtime.RegistryPrompt
import Vnpm.Registry.Login

namespace Vnpm.Runtime.UserInput

open Config CLI RegistryAPI

def askUser (cfg : Layers) (username : String) : Run String := do
  let mut prior := username
  repeat
    let hint := if prior.isEmpty then "" else "(" ++ redact prior ++ ") "
    let answer ← prompt cfg ("Username: " ++ hint)
    if !answer.isEmpty then prior := answer
    if prior.isEmpty then continue
    match Registry.Login.username prior with
    | some msg => log (warnText cfg msg)
    | none => return prior
  throw (commandError cfg "" "Username required")

def password (cfg : Layers) (message := "npm password: ") (prior := "") : Run String := do
  let message := message.trimAscii.toString ++ " "
  let hint := if prior.isEmpty then "" else "(<default hidden>) "
  repeat
    let answer ← prompt cfg (message ++ hint) true
    let text := if answer.isEmpty then prior else answer
    if !text.isEmpty then return text
  throw (commandError cfg "" "Password required")

end Vnpm.Runtime.UserInput
