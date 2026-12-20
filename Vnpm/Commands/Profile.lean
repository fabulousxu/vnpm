import Vnpm.Registry.Profile
import Vnpm.Runtime.AccountSession
import Vnpm.Runtime.UserInput
import Vnpm.CLI.Run

namespace Vnpm.ProfileCommand

open CLI Config Vnpm.Runtime RegistryAPI Registry.Profile

def read (cl : HttpClient.Client) (base : String) : Run Json :=
  direct cl (accountEndpoint base endpoint).request

def submit (cl : HttpClient.Client) (base : String) (data : Json) (secrets : List String)
    (allowOtp := true) : Run Json := do
  let res ← AccountSession.submit cl (accountEndpoint base endpoint) (Registry.Submit.json .post data)
    secrets allowOtp
  take (HttpClient.jsonBody cl.cfg res)

def missing (cfg : Layers) (prop : String) :=
  commandError cfg "" ("Cannot read properties of null (reading '" ++ prop ++ "')")

def showProfile (cl : HttpClient.Client) (base : String) (args : List String) : Run Unit := do
  let cfg := cl.cfg
  let data ← read cl base
  if data == .null then throw (missing cfg "cidr_whitelist")
  let info := visible data
  if cfg.flag "json" then
    if !Package.Update.truthy info then return
    let data ← match info with
      | .obj _ => value cfg (CLI.Run.buffer [info])
      | other => pure other
    buffered data redact
  else
    for line in lines info args (cfg.flag "parseable") do emit (redact line)

private def prepare (cfg : Layers) : Registry.Profile.Edit → Run Registry.Profile.Update
  | .field k v => pure ⟨k,.str v,[]⟩
  | .password => do
    let old ← UserInput.password cfg "Current password: "
    repeat
      let new ← UserInput.password cfg "New password: "
      let again ← UserInput.password cfg "       Again:     "
      if let some op := changePassword old new again then return op
      log (HttpClient.warnTar cfg "profile" "Passwords do not match, please try again.")
    throw (commandError cfg "" "Password required")

private def updated (cfg : Layers) (key : String) (reply : Json) : Run Unit := do
  if reply == .null then throw (missing cfg key)
  let result := shown key reply
  if cfg.flag "json" then
    return ← buffered (.obj (result.toList.map (key,·))) redact
  if cfg.flag "parseable" then return ← emit (redact (key ++ "\t" ++ string result))
  let suffix := match result with
    | none | some .null => ""
    | some (.str s) => " to " ++ s
    | _ => " to " ++ Inspect.value result (cfg.string "color" == "always") 2
  emit (redact ("Set " ++ key ++ suffix))

def setProfile (cl : HttpClient.Client) (base : String) (args : List String) : Run Unit := do
  let cfg := cl.cfg
  let edit ← value cfg (Registry.Profile.parse args)
  let get := fun _ => do
    let old ← read cl base
    if old == .null then throw (missing cfg "email")
    pure old
  let result ← applyChange (cfg.flag "dry-run") (cfg.flag "offline")
    (fun _ => prepare cfg edit) get (submit cl base · ·)
  if let some (key,reply) := result then return ← updated cfg key reply
  if cfg.flag "dry-run" then log (logLines cfg "warn" "Dry run, profile not changed")
  else
    let failure := Registry.Http.unavailable (accountEndpoint base endpoint).request.url
    throw (commandError cfg failure.code failure.message)

def execute (loaded : Loaded) (doc : CommandDoc) (args : List String) : Run Result := do
  let cfg := loaded.config
  let cmd :: rest := args | throw (usageError cfg doc)
  let base ← AccountSession.baseFor cfg
  let cl ← start loaded "profile"
  match cmd with
  | "get" => showProfile cl base rest
  | "set" => setProfile cl base rest
  | _ => throw (commandError cfg "" ("Unknown profile command: " ++ redact cmd))
  return {}

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  RegistryAPI.run (execute loaded doc args)

end Vnpm.ProfileCommand
