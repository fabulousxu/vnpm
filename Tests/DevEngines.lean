import Vnpm.Data.Object
import Vnpm.Proofs.DevEngines

namespace Tests.DevEngines

open Vnpm Package.DevEngines

def runtime := Json.obj [("name",.str "node"),("version",.str "v20.1.2")]

def run : IO Unit := do
  let host := Json.obj [("runtime",runtime)]
  let valid := runtime.set "version" (.str "^20")
  let invalid := runtime.set "version" (.str "<19")
  let request := fun (xs : List Json) => Json.obj [("runtime",.arr xs)]
  for cases in [[],[valid],[invalid,valid],[valid,invalid]] do
    unless (check (request cases) host).toOption == some [] do
      throw (IO.userError "a valid dev engine alternative was rejected")
  for (policy, level) in [("error",Severity.error),("warn",.warn),("ignore",.ignore),("download",.error)] do
    let .ok [f] := check (request [invalid,invalid.set "onFail" (.str policy)]) host |
      throw (IO.userError "missing engine failure")
    unless f.level == level && f.messages.length == 2 &&
        (review [f] false).blocked.isSome == (level == .error) &&
        (review [f] true).blocked.isNone &&
        (review [f] true).warnings.isEmpty == (level == .ignore) do
      throw (IO.userError "devEngines policy order")
  let .error reason := check (request [valid,.null]) host |
    throw (IO.userError "invalid alternative skipped")
  unless reason == "Invalid non-object value for \"runtime\"" do throw (IO.userError reason)
  IO.println "Developer engine alternatives, failure policies and malformed entries passed."

end Tests.DevEngines
