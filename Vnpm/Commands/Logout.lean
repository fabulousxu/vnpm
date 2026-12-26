import Vnpm.Registry.Logout
import Vnpm.CLI.Trace
import Vnpm.Runtime.Identity
import Vnpm.Runtime.ConfigFile

namespace Vnpm.LogoutCommand

open CLI Config Vnpm.Runtime RegistryAPI Registry.Logout

/-- Report the chosen registry, never the DELETE resource. The latter
    includes the encoded credential. A preview clears neither kind. -/
def clearing (cfg : Layers) (base : String) (action : Action) : String :=
  if cfg.flag "dry-run" then "" else
  let dest := if Registry.Http.safeUrl base && !base.contains '#' && !Trace.sensitive base
    then redact base else "***"
  let what := match action with
    | .localOnly => "user credentials"
    | .revoke _ => "token"
  Trace.terminal cfg (Trace.event .verbose "logout" ("clearing " ++ what ++ " for " ++ dest))

private def revoke (cl : HttpClient.Client) (base token : String) : Run Unit := do
  let cfg := cl.cfg
  let req := (accountEndpoint base (path token)).request
  match ← cl.submitDirect base req {method := .delete} with
  | .error e => throw (commandError cfg e.code "Unable to revoke registry token.")
  | .ok none => throw (commandError cfg "ELOGOUT" "Registry token was not revoked.")
  | .ok (some r) =>
    if r.status == 401 then
      throw (RegistryError.challenge cfg (challenge r) "" "Unable to revoke registry token.")
    unless 200 ≤ r.status && r.status < 300 do
      throw (commandError cfg ("E" ++ toString r.status) "Unable to revoke registry token.")

def execute (loaded : Loaded) : Run Result := do
  let cfg := loaded.config
  let base := HttpClient.registry cfg
  let reject := commandError cfg "ELOGOUTUNSAFE" "Cannot safely identify the credential and its configuration file."
  let p ← take ((plan cfg base).mapError fun
    | .missing => needAuth cfg ("not logged in to " ++ redact base ++ ", so can't log out!")
    | .ambiguous => reject)
  let layer := cfg.atSource p.location.source
  let some filename := layer.path | throw reject
  let some raw := layer.raw | throw reject
  let file : System.FilePath := filename
  let .ok info ← file.symlinkMetadata.toBaseIO | throw reject
  unless info.type == .file && (← IO.FS.realPath file) == file && (← IO.FS.readFile file) == raw do
    throw reject
  let doc := clear layer.document p.erase
  let cl ← start loaded "logout"
  log (clearing cfg base p.action)
  perform (cfg.flag "dry-run") p.action (revoke cl base) fun _ => do
    -- Avoid granting local users access to any remaining registry credentials.
    let permission := if doc.entries.any (fun e => protectedKey e.1) then Edit.Location.user else p.location
    saveConfig layer permission (Ini.encode doc)
  return {}

def run (loaded : Loaded) : IO Result := RegistryAPI.run (execute loaded)

end Vnpm.LogoutCommand
