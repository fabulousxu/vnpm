import Vnpm.Registry.TokenCreate
import Vnpm.Runtime.UserInput
import Vnpm.Runtime.AccountSession

namespace Vnpm.TokenCommand

open Config CLI Vnpm.Runtime RegistryAPI HttpClient Registry.Token

def pages (cl : Client) (base : String) : Run Rows := do
  let mut seen : Std.HashSet String := {}
  let mut url := initial base
  let mut items := #[]
  let failure := commandError cl.cfg "ETOKENPAGE" "Invalid or repeated token list page."
  repeat
    if seen.contains url then throw failure
    seen := seen.insert url
    let doc ← direct cl {url,cache := false}
    let result ← value cl.cfg (page doc)
    items := items ++ result.rows.toArray
    let some link := result.next | return items.toList
    let some next := nextPage base link | throw failure
    url := next
  throw failure

private def whitelist (cfg : Layers) (v : Json) (name := "token") : Run String := do
  let .arr _ := v | throw (commandError cfg "" (name ++ ".cidr_whitelist.join is not a function"))
  return Inspect.asString v

private def column (item : Json) (key : String) (tab := false) : String :=
  match item.get? key with
  | some .null => if tab then "" else "null"
  | some v => Inspect.asString v
  | none => if tab then "" else "undefined"

private def ip (cfg : Layers) (text : String) : Run Unit :=
  emit (redact ("with IP whitelist: " ++ paint (cfg.string "color" == "always") "32" "39" text))

def list (cl : Client) (base : String) : Run Unit := do
  let cfg := cl.cfg
  let tokens ← value cfg (entries (← pages cl base))
  if cfg.flag "json" then return ← buffered (.arr tokens) redact
  let tab := cfg.flag "parseable"
  let chalk := fun color => paint (cfg.string "color" == "always") color "39"
  if tab then emit "key\ttoken\tid\tname\tcreated\treadonly\tCIDR whitelist"
  for item in tokens do
    let cidr := item.get "cidr_whitelist"
    let enabled := Package.Update.truthy cidr
    if tab then
      let limit ← if enabled then whitelist cfg cidr else pure ""
      let info := ["key","token","id","name","created"].map fun k => column item k true
      emit (redact (String.intercalate "\t" (info ++ [toString (Package.Update.truthy (item.get "readonly")),limit])))
    else
      let created := part (column item "created") 10
      emit (redact (chalk "34" "Token" ++ " " ++ column item "token" ++ "… with id " ++
        chalk "36" (column item "id") ++ " name " ++ chalk "35" (column item "name") ++ " created " ++ created))
      if enabled then ip cfg (← whitelist cfg cidr)
      emit ""

def remove (cl : Client) (base : String) (ids : List String) : Run Unit := do
  let cfg := cl.cfg
  let tokens ← value cfg (records (← pages cl base))
  let targets ← value cfg (← revoke (cfg.flag "dry-run") (cfg.flag "offline") tokens ids fun target => do
    let secrets := if target.secret then [target.value] else []
    discard (AccountSession.submit cl (accountEndpoint base target.path) {method := .delete} secrets
      (privatePath := target.secret)))
  if cfg.flag "dry-run" then
    log (logLines cfg "warn" "Dry run, no tokens revoked")
    return
  let keys := targets.map (·.value)
  if cfg.flag "json" then buffered (.arr (keys.map Json.str)) redact
  else if cfg.flag "parseable" then emit (redact (String.intercalate "\t" keys))
  else emit ("Removed " ++ toString keys.length ++ " token" ++ (if keys.length == 1 then "" else "s"))

def created (cfg : Layers) (reply : Json) : Run Unit := do
  if reply == .null then throw (commandError cfg "" "Cannot convert undefined or null to object")
  let doc := Create.visible reply
  if cfg.flag "json" then return ← buffered doc redact
  if cfg.flag "parseable" then
    for (k,v) in Package.Update.entries doc do emit (redact (k ++ "\t" ++ Inspect.asString v))
    return
  emit ("Created token " ++ column doc "token")
  let cidrs := doc.get "cidr_whitelist"
  if !cidrs.items.isEmpty || !(cidrs.string?.getD "").isEmpty || Package.Update.truthy (cidrs.get "length") then
    ip cfg (← whitelist cfg cidrs "result")
  if Package.Update.truthy (doc.get "expires") then emit (redact ("expires: " ++ column doc "expires"))

def create (cl : Client) (base : String) : Run Unit := do
  let cfg := cl.cfg
  let cidrs ← take ((Cidr.validate (Create.values cfg "cidr")).mapError (commandError cfg "EINVALIDCIDR"))
  if Create.grantsPublish cfg then log (warnTar cfg "token" Create.warning)
  if cfg.flag "dry-run" then
    log (logLines cfg "warn" "Dry run, no token created")
    return
  if cfg.flag "offline" then throw (commandError cfg "ENOTCACHED" "Token creation requires an online registry")
  let result ← Create.request cfg cidrs (fun _ => UserInput.password cfg) fun password data => do
    let r ← AccountSession.submit cl (accountEndpoint base endpoint) (Registry.Submit.json .post data) [password]
    let doc ← take (jsonBody cfg r)
    if doc.text "token" == password then
      throw (commandError cfg "ETOKEN" "Invalid token response")
    return doc
  let some reply := result |
    throw (commandError cfg "ETOKEN" "Token creation requires user-provided settings and credentials.")
  created cfg reply

def execute (loaded : Loaded) (doc : CommandDoc) (args : List String) : Run Result := do
  let cfg := loaded.config
  let cmd := args.headD "list"
  let deleting := ["rm","delete","revoke","remove"].contains cmd
  if deleting && args.tail.isEmpty then throw (usageError cfg doc "" "`<tokenKey>` argument is required.")
  if !deleting && !["list","ls","create"].contains cmd then
    throw (usageError cfg doc "" (redact cmd ++ " is not a recognized subcommand."))
  let base ← AccountSession.baseFor cfg
  let cl ← start loaded "token"
  if deleting then remove cl base args.tail
  else if cmd == "create" then create cl base
  else list cl base
  return {}

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  RegistryAPI.run (execute loaded doc args)

end Vnpm.TokenCommand
