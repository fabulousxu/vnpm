import Vnpm.Runtime.Registry

namespace Vnpm.Runtime.HttpClient

open Registry Registry.Http

private def forgetResponse (cl : Client) (url : String) : IO Unit := do
  let parts := Cache.bucket (← digest .sha256 (Cache.requestKey url).toUTF8)
  if let some path ← DiskCache.pathFor cl.cachePath parts then IO.FS.removeFile path

/-- Invalidating the precise request URL never removes a blob that
    another cache key may share. Credentials are attached once only. -/
private def submitTo (cl : Client) (req : Request) (change : Submit.Change)
    (follow : Bool) (scope : Address.URL) : IO Outcome := do
  let started ← cl.started
  let mut current := cl.prepare (Submit.annotate req change)
  let mut action := some change
  let cert := (Address.parse req.url).bind (Credentials.identity cl.cfg)
  for hop in [:21] do
    match ← attempt cl current cert action with
    | .error err => return .error err
    | .ok res =>
      if Submit.invalidates res.status action then forgetResponse cl current.url
      unless Redirect.follows res.status do
        cl.completed change.method.text res started
        return .ok res
      unless follow do return .error ⟨"EUNSAFEREDIRECT","Refusing a redirected registry mutation"⟩
      match Submit.next scope cl.cfg current res action hop with
      | .error err => return .error err
      | .ok (next,op) =>
        current := next
        action := op
  return .error ⟨"EMAXREDIRECT","maximum redirect reached at: " ++ Config.redact current.url⟩

def Client.submit (cl : Client) (base : String) (req : Request) (change : Submit.Change) :
    IO Submit.Result :=
  Submit.dispatch (cl.cfg.flag "dry-run") (cl.cfg.flag "offline") base req.url (submitTo cl req change true)

/-- Destructive commands tied to a single resource must not be redirected. -/
def Client.submitDirect (cl : Client) (base : String) (req : Request) (change : Submit.Change) :
    IO Submit.Result :=
  Submit.dispatch (cl.cfg.flag "dry-run") (cl.cfg.flag "offline") base req.url (submitTo cl req change false)

end Vnpm.Runtime.HttpClient
