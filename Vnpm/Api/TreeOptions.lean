import Vnpm.Api.Protocol
import Vnpm.Arborist.Command

namespace Vnpm.Api.TreeOptions

open Vnpm.Arborist

def registry (raw : Json) : Except Error String := do
  if !Package.Update.truthy raw then return "https://registry.npmjs.org/"
  let .str url := raw | throw {name := "TypeError", message := "registry.replace is not a function"}
  return (url.dropEndWhile (· == '/')).toString ++ "/"

def memory (limit : Nat) : String :=
  s!"heap:{limit} maxSize:{limit/4} maxEntrySize:{limit/4/2}"

/-- The lock and global checks precede allocating a fresh cache. An
    invalid save type is reported after that cache has been announced. -/
def validate (opts : Json) (limit : Nat) : Option String × Option Error :=
  let early : Options := ⟨none,[],"",false,.null,none,opts.erase "saveType"⟩
  match early.check with
  | .error msg =>
    if msg.startsWith "TypeError: " then
      (none,some {name := "TypeError",message := (msg.drop 11).toString})
    else (none,some {message := (msg.dropPrefix "Error: ").toString})
  | .ok _ =>
    let note := if early.flag "packumentCache" then none else some (memory limit)
    let save := opts.get "saveType"
    if Package.Update.truthy save && (Package.Dependencies.SaveType.parse? (opts.text "saveType")).isNone then
      (note,some {message := "Invalid saveType " ++ Inspect.asString save})
    else (note,none)

def prepare (data : Json) : Result := do
  let some limit := (data.text "heap").toNat? | throw invalid
  let address ← registry (data.get "registry")
  let (notice,failure) := validate (data.erase "registry") limit
  return .arr [.str address, (notice.map Json.str).getD .null, (failure.map Error.json).getD .null]

end Vnpm.Api.TreeOptions
