import Vnpm.Registry.Deprecate
import Vnpm.Runtime.RegistryAPI
import Vnpm.Runtime.Mfa

namespace Vnpm.DeprecateCommand

open CLI Config Registry.Deprecate Vnpm.Runtime Vnpm.Runtime.RegistryAPI

def execute (loaded : Loaded) (doc : CommandDoc) (args : List String) : Run Result := do
  let cfg := loaded.config
  let raw := args.headD ""
  let msg := if doc.path == "undeprecate" then some "" else args[1]?
  if raw.isEmpty then throw (usageError cfg doc)
  let some msg := msg | throw (usageError cfg doc)
  let p ← spec loaded raw
  let s ← value cfg (select p msg)
  let cl ← start loaded doc.path
  let endpoint := RegistryAPI.package cl p (p.request.escapedName?.getD "undefined")
  let pkg ← read cl.preferOnline {endpoint with path := endpoint.path ++ "?write=true"}
  let fields ← value cfg (entries pkg)
  let versions := processed s fields
  let name := Inspect.asString (pkg.get "name" (.str "undefined"))
  for ver in versions do log (ScriptLog.line cfg "notice" (notice s name ver) "")
  let updated ← value cfg (update s pkg fields)
  if versions.isEmpty then log (HttpClient.warnTar cfg "deprecate" ("No version found for " ++ p.request.rawSpec))
  if let some op := request (cfg.flag "dry-run") versions updated then
    let _ ← write cl endpoint op
  return {}

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  RegistryAPI.run (execute loaded doc args)

end Vnpm.DeprecateCommand
