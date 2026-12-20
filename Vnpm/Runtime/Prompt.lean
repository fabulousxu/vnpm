import Vnpm.Runtime.Script
import Vnpm.Package.Init.Prompt

namespace Vnpm.Runtime.Prompt

open Package.Init.Prompt

def ask (q : Question) : IO (Option String) := do
  let stream ← IO.getStdin
  repeat
    Script.standard q.prompt
    let line ← stream.getLine
    if line.isEmpty then return none
    let value := ((line.dropSuffix "\n").dropSuffix "\r").toString
    match q.validate value with
    | .ok answer => return some answer
    | .error err => Script.standard (err ++ "\n")
  return none

def collect (pkg draft : Json) : IO (Option Json) := do
  let mut entries := []
  for q in questions pkg draft do
    let some value ← ask q | return none
    entries := (q.key, value) :: entries
  return some (answer pkg draft entries.reverse)

end Vnpm.Runtime.Prompt
