import Vnpm.Registry.Membership
import Vnpm.Runtime.Identity
import Vnpm.CLI.Run
import Vnpm.Runtime.Mfa

namespace Vnpm.MembershipCommand

open CLI Config Vnpm.Runtime Registry.Membership
open RegistryAPI (Endpoint emit log take write start value accountEndpoint)

private abbrev Work := RegistryAPI.Run

def listMembers (cl : HttpClient.Client) (ep : Endpoint) : Work Json := do
  let res ← RegistryAPI.otpRead cl ep.request
  value cl.cfg (stream res.text)

private def preview (cfg : Layers) : Work Unit :=
  log (logLines cfg "warn" "Dry run, no membership changes submitted")

private def output (text : String) : Work Unit := emit (redact text)

private def json (doc : Json) : Work Unit := RegistryAPI.buffered doc redact

private def plural (one : Bool) := if one then "" else "s"

private def showRoster (cfg : Layers) (rows : Json.Fields) (user : String) : Work Unit := do
  let visible := filtered rows user
  if cfg.flag "json" then return ← json (← value cfg (CLI.Run.buffer [.obj visible]))
  if cfg.flag "parseable" then
    emit "user\trole"
    for (key,role) in visible do output (key ++ "\t" ++ Inspect.asString role)
  else if cfg.string "loglevel" != "silent" then
    let sorted := visible.mergeSort fun a b => Utf16.units a.1 ≤ Utf16.units b.1
    for (key,role) in sorted do
      output (key ++ " - " ++ paint (cfg.string "color" == "always") "36" "39" (Inspect.asString role))

private def column (obj : Json) (k : String) (tab : Bool) : String :=
  match obj.get? k with
  | none => if tab then "" else "undefined"
  | some v => if tab && v == .null then "" else Inspect.asString v

private def showAdded (cfg : Layers) (raw : Json) : Work Unit := do
  let data := Json.object ((Package.Update.entries raw).filter (·.1 != "__proto__"))
  if cfg.flag "json" then return ← output (data.render "  ")
  let tab := cfg.flag "parseable"
  if tab then emit "org\torgsize\tuser\trole"
  else if cfg.string "loglevel" == "silent" then return
  let org := data.get "org"
  if org == .null then
    throw (commandError cfg "" ("Cannot read properties of " ++ column data "org" false ++ " (reading 'name')"))
  let name := column org "name" tab
  let size := column org "size" tab
  let user := column data "user" tab
  let role := column data "role" tab
  if tab then output (String.intercalate "\t" [name,size,user,role])
  else
    let suffix := plural (org.get "size" == .num 1)
    output s!"Added {user} as {role} to {name}. You now have {size} member{suffix} in this org."

private def showRemoved (cfg : Layers) (org user : String) (n : Nat) : Work Unit := do
  let org := displayName org
  let user := displayName user
  if cfg.flag "json" then
    json (.obj [("user",.str user),("org",.str org),("userCount",.num ⟨n,0⟩),("deleted",.bool true)])
  else if cfg.flag "parseable" then
    emit "user\torg\tuserCount\tdeleted"
    output s!"{user}\t{org}\t{n}\ttrue"
  else if cfg.string "loglevel" != "silent" then
    output s!"Successfully removed {user} from {org}. You now have {n} member{plural (n == 1)} in this org."

private def writeBody (cl : HttpClient.Client) (ep : Endpoint) (change : Registry.Submit.Change) :
    Work Json := do
  let some res ← write cl ep change true | throw (commandError cl.cfg "EFAILED" "No registry response")
  if change.method == .delete then return .null
  take (HttpClient.jsonBody cl.cfg res)

def org (loaded : Loaded) (doc : CommandDoc) (args : List String) : Work Unit := do
  let cfg := loaded.config
  let cmd := args.headD ""
  let name := args[1]?.getD ""
  let user := args[2]?.getD ""
  if !["add","set","ls","rm"].contains cmd then throw (usageError cfg doc)
  if name.isEmpty then throw (commandError cfg "" "First argument `orgname` is required.")
  if cmd != "ls" && user.isEmpty then throw (commandError cfg "" "Second argument `username` is required.")
  let op ← if cmd == "ls" then pure (Org.list user) else if cmd == "rm" then pure (Org.remove user) else do
    let some role := Role.parse (args[3]?.getD "") |
      throw (commandError cfg "" ("Third argument `role` must be one of `owner`, `admin`, or `developer`, " ++
        "with `developer` being the default value if omitted."))
    pure (Org.add user role)
  if !resource (strip name) then throw (commandError cfg "EINVALIDORG" "Invalid organization name")
  let cl ← start loaded doc.name
  let ep := accountEndpoint (cfg.string "registry") (Org.path name)
  let some reply ← op.execute (cfg.flag "dry-run") (fun _ => listMembers cl ep) (writeBody cl ep) |
    return ← preview cfg
  match op with
  | .add .. => showAdded cfg reply
  | .remove who => showRemoved cfg name who (roster reply).length
  | .list who => showRoster cfg (roster reply) who

private def showList (cfg : Layers) (name : String) (users : Bool) (rows : List Json) : Work Unit := do
  if cfg.flag "json" then return ← json (.arr rows)
  if cfg.flag "parseable" then return ← output (String.intercalate "\n" (rows.map Inspect.asString))
  if cfg.string "loglevel" == "silent" then return
  let kind := if users then "user" else "team"
  let more := if rows.isEmpty then "" else ":"
  output s!"@{name} has {rows.length} {kind}{plural (rows.length == 1)}{more}"
  for row in rows do
    if users then output (row.string?.getD (Inspect.value (some row) (cfg.string "color" == "always") 2))
    else output ("@" ++ Inspect.asString row)

private def showTeam (cfg : Layers) (op : Team) (name user : String) : Work Unit := do
  if cfg.flag "json" then
    let fields := if op.members then [("user",Json.str user)] else []
    json (.obj ([(op.verb,.bool true),("team",.str name)] ++ fields))
  else if cfg.flag "parseable" then
    output ((if op.members then user ++ "\t" else "") ++ name ++ "\t" ++ op.verb)
  else if cfg.string "loglevel" != "silent" then
    output (match op with
      | .create => "+@" ++ name
      | .destroy => "-@" ++ name
      | .add => user ++ " added to @" ++ name
      | .remove => user ++ " removed from @" ++ name)

def team (loaded : Loaded) (doc : CommandDoc) (args : List String) : Work Unit := do
  let cfg := loaded.config
  let cmd := args.headD ""
  let name := strip (args[1]?.getD "")
  let user := args[2]?.getD ""
  let base := cfg.string "registry"
  let invalid := commandError cfg "EINVALIDTEAM" "Invalid team or organization name"
  let cl ← start loaded doc.name
  if cmd == "ls" then
    let some (path,users) := listing name | throw invalid
    let data ← listMembers cl (accountEndpoint base path)
    return ← showList cfg name users (values data)
  let some op := Team.parse cmd | throw (usageError cfg doc)
  let some e := splitEntity name |
    throw (commandError cfg "EINVALIDTYPE" "Argument #1: Expected string but got null")
  let some (path,change) := op.plan e user (cfg.flag "dry-run") | do
    if !e.safe then throw invalid
    return ← preview cfg
  let ep := accountEndpoint base path
  discard (writeBody cl {ep with headers := [("npm-scope",e.org)]} change)
  showTeam cfg op name user

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  RegistryAPI.run do
    if doc.name == "org" then org loaded doc args else team loaded doc args
    return {}

end Vnpm.MembershipCommand
