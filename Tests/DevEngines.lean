import Vnpm.Data.Object
import Vnpm.Install.Diagnostics
import Vnpm.Proofs.DevEngines

namespace Tests.DevEngines

open Vnpm Package.DevEngines

def runtime := Json.obj [("name",.str "node"),("version",.str "v20.1.2")]

-- install.js "devEngines" and the EBADENGINE fallback without a version.
private def checkWarningIds : IO Unit := do
  let host : Resolver.Settings := {
    node := "v20.1.2", npm := "12.2.3",
    host := ⟨"linux", "x64", "glibc"⟩, target := ⟨"linux", "x64", "glibc"⟩}
  let pkg := Json.obj [("name", .str "alpha"), ("engines", .obj [("node", .str "0.0.1")])]
  for (doc, plain, ansi) in [
      (pkg, "undefined", "\x1b[90mundefined\x1b[39m"),
      (pkg.set "_id" .null, "null", "\x1b[1mnull\x1b[22m"),
      (pkg.set "_id" (.str "alpha@1.2.3"), "'alpha@1.2.3'", "\x1b[32m'alpha@1.2.3'\x1b[39m")] do
    for (color, label) in [(false, plain), (true, ansi)] do
      let rendered := (Install.Diagnostics.engineFields color host doc).text
      unless rendered.startsWith ("{\n  package: " ++ label ++ ",\n  required: ") do
        throw (IO.userError ("wrong EBADENGINE package identifier " ++ rendered))

def run : IO Unit := do
  checkWarningIds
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
