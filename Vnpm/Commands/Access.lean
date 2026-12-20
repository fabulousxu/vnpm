import Vnpm.Registry.Access
import Vnpm.Runtime.Identity
import Vnpm.Runtime.PackageFacts
import Vnpm.CLI.Run
import Vnpm.Runtime.Mfa

namespace Vnpm.AccessCommand

open Config CLI Vnpm.Runtime Registry.Access
open RegistryAPI (emit log take read write spec username start response accountEndpoint)
private abbrev Work := RegistryAPI.Run

private def noSpec (cfg : Layers) :=
  commandError cfg "" "Cannot read properties of undefined (reading 'indexOf')"

private def missing (cfg : Layers) :=
  let msg := "no package name given and no package.json found"
  let detail := "This is related to npm not being able to find a file."
  RegistryError.describe cfg "ENOENT" msg detail "enoent" (some (msg ++ "\n" ++ detail ++ "\n"))

def pkgName (loaded : Loaded) (raw : String) : Work String := do
  if !raw.isEmpty then return raw
  let cfg := loaded.config
  let dir := loaded.paths.base cfg.isGlobal
  let file ← readDocument cfg dir
  if let .error e := file then
    if e.exitCode == 254 then throw (missing cfg)
  let data ← normalizedPackage dir (← take file).content
  match data.get? "name" with
  | none => throw (noSpec cfg)
  | some .null => throw (commandError cfg "" "Cannot read properties of null (reading 'name')")
  | some (.str name) => return name
  | _ => throw (commandError cfg "" "arg.indexOf is not a function")

def output (cfg : Layers) (items : Json) (limiter := "") : Work Unit := do
  let data := outputs items
  if cfg.flag "json" then
    let buffered ← RegistryAPI.value cfg (CLI.Run.buffer [.obj data])
    emit (redact (buffered.render "  "))
  else
    for row in lines data limiter do emit (redact row)

def packages (cl : HttpClient.Client) (owner : String) : Work Json := do
  let owner ← if owner.isEmpty then username cl else pure owner
  let e := Registry.Access.split owner
  if !Registry.Membership.resource e.org || (!e.team.isEmpty && !e.safe) then
    throw (commandError cl.cfg "EINVALIDTEAM" "Invalid team or organization name")
  let ep := accountEndpoint (cl.cfg.string "registry")
  let (path,result) ← lookup e (fun path => cl.fetch (ep path).request)
  let res ← response cl (ep path).request result
  take (HttpClient.jsonBody cl.cfg res)

private def visibility (cl : HttpClient.Client) (name : String) (p : Package.Spec.Result) : Work Unit := do
  let cfg := cl.cfg
  let data ← read cl (accountEndpoint (cfg.string "registry") (packagePath p.request "visibility"))
  if data == .null then throw (commandError cfg "" "Cannot read properties of null (reading 'public')")
  let level := if Package.Update.truthy (data.get "public") then "public" else "private"
  output cfg (.obj [(name,.str level)])

private def preview (cfg : Layers) : Work Unit := log (logLines cfg "warn" "Dry run, no access changes submitted")

private def named (cfg : Layers) (p : Package.Spec.Result) : Work Unit := do
  unless p.registry do throw (commandError cfg "" "must use package name only")

private def setAccess (doc : CommandDoc) (cl : HttpClient.Client) (p : Package.Spec.Result) (name : String)
    (setting : Setting) : Work Unit := do
  let cfg := cl.cfg
  if setting.scoped && p.request.scope?.isNone then
    throw (usageError cfg doc "" "This command is only available for scoped packages.")
  named cfg p
  let some op := setting.change (cfg.flag "dry-run") p.request | do
    if p.request.name.isNone then throw (commandError cfg "EINVALIDPACKAGENAME" "Package name required")
    return ← preview cfg
  discard (write cl (RegistryAPI.package cl p (packagePath p.request "access")) op true)
  if setting.scoped then visibility cl name p

private def grant (loaded : Loaded) (cl : HttpClient.Client) (raw : String) (arg : Option String)
    (perm : Option Permission) : Work Unit := do
  let cfg := cl.cfg
  let some name := arg | throw (noSpec cfg)
  let p ← spec loaded name
  named cfg p
  let e := Registry.Access.split raw
  if e.org.isEmpty || e.team.isEmpty then throw (commandError cfg "" "team must be in format `scope:team`")
  if (raw.splitOn ":").length != 2 || !e.safe then
    throw (commandError cfg "EINVALIDTEAM" "Invalid team or organization name")
  let some op := permissions e p.request.name perm (cfg.flag "dry-run") | do
    if p.request.name.isNone then throw (commandError cfg "EINVALIDPACKAGENAME" "Package name required")
    return ← preview cfg
  let source := cfg.atSource .cli
  let selected := cfg.set .cli {source with bindings := ("scope",.text e.org) :: source.bindings}
  let base := HttpClient.registry selected p.request.scope?
  discard (write cl {base, path := packageListPath e, headers := [("npm-scope",e.org)], id := p.format} op true)

def execute (loaded : Loaded) (doc : CommandDoc) (args : List String) : Work Result := do
  let cfg := loaded.config
  let cmd := args.headD ""
  let sub := args[1]?.getD ""
  let a := args[2]?.getD ""
  let b := args[3]?.getD ""
  if cmd.isEmpty then throw (usageError cfg doc)
  if !["grant","revoke","get","set","list"].contains cmd then
    throw (usageError cfg doc "" (cmd ++ " is not a valid access command"))
  if sub.isEmpty then throw (usageError cfg doc)
  let invalid := usageError cfg doc "" (cmd ++ " " ++ sub ++ " is not a valid access command")
  let cl ← start loaded "access"
  match cmd with
  | "grant" =>
    let some perm := Permission.parse sub |
      throw (usageError cfg doc "" "grant must be either `read-only` or `read-write`")
    if a.isEmpty then throw (usageError cfg doc "" "`<scope:team>` argument is required")
    grant loaded cl a args[3]? (some perm)
  | "revoke" => grant loaded cl sub args[2]? none
  | "list" =>
    if sub == "packages" then output cfg (← packages cl a) b
    else if sub == "collaborators" then
      let p ← spec loaded (← pkgName loaded a)
      named cfg p
      let ep := accountEndpoint (cfg.string "registry") (packagePath p.request "collaborators")
      output cfg (← read cl ep) b
    else throw invalid
  | "get" =>
    if sub != "status" then throw invalid
    let name ← pkgName loaded a
    let p ← spec loaded name
    named cfg p
    visibility cl name p
  | "set" =>
    let some setting := Setting.parse sub | throw invalid
    let name ← pkgName loaded a
    setAccess doc cl (← spec loaded name) name setting
  | _ => throw invalid
  return {}

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  RegistryAPI.run (execute loaded doc args)

end Vnpm.AccessCommand
