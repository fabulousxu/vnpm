import Vnpm.Config.Redact
import Vnpm.Config.Url
import Vnpm.Data.Inspect

namespace Vnpm.Registry.Http

abbrev Headers := List (String × String)

structure Request where
  url : String
  headers : Headers := []
  cache : Bool := true
  packageId : String := ""
  deriving Repr, BEq

structure Response where
  url : String
  status : Nat
  reason : String
  headers : Headers
  body : ByteArray
  cached : Bool := false
  attempts : Nat := 1

def Response.text (r : Response) : String := (String.fromUTF8? r.body).getD ""

def Response.json (r : Response) : Option Json := (Json.parse r.text).toOption

structure Failure where
  code : String
  message : String
  deriving Repr, BEq

abbrev Outcome := Except Failure Response

def unavailable (url : String) : Failure :=
  ⟨"ENOTCACHED", "request to " ++ Config.redact url ++
    " failed: cache mode is 'only-if-cached' but no cached response is available."⟩

structure Mode where
  offline : Bool := false
  preferOffline : Bool := false
  preferOnline : Bool := false
  deriving Repr, BEq

inductive Plan where
  | serve | reject | send
  deriving Repr, DecidableEq

def plan (mode : Mode) (present fresh : Bool) : Plan :=
  if present && (mode.offline || mode.preferOffline || (!mode.preferOnline && fresh)) then .serve
  else if mode.offline then .reject else .send

/-- The only path to the transport is the delayed send action. Even requests
    with caching disabled must honor the offline policy. -/
def dispatch {m : Type → Type} [Pure m] (mode : Mode) (url : String) (stored : Option Response)
    (fresh : Bool) (send : Unit → m Outcome) : m Outcome :=
  match plan mode stored.isSome fresh with
  | .serve => pure (match stored with | some r => .ok r | none => .error (unavailable url))
  | .reject => pure (.error (unavailable url))
  | .send => send ()

def retryStatus (status : Nat) := status == 408 || status == 420 || status == 429 || status >= 500

def joinUrl (registry endpoint : String) : String :=
  (registry.trimAscii.dropSuffix "/").toString ++ "/" ++ (endpoint.trimAscii.dropPrefix "/").toString

def safeValue (s : String) : Bool := s.toList.all (fun c => c.toNat >= 32 && c.toNat != 127)

def authority (url : String) : String :=
  let after := ((url.splitOn "://").drop 1).headD ""
  (after.takeWhile (fun (c : Char) => !"/?#".contains c)).toString

def safeUrl (url : String) : Bool :=
  (url.startsWith "https://" || url.startsWith "http://") && safeValue url &&
    !url.contains '\\' && !url.contains ' ' && !(authority url).isEmpty &&
    !(authority url).contains '@'

def safeHeader (line : String × String) : Bool :=
  !line.1.isEmpty && line.1.toList.all (fun c => c.isAlphanum || c == '-') && safeValue line.2

def quoteOption (text : String) : String :=
  "\"" ++ ((text.replace "\\" "\\\\").replace "\"" "\\\"") ++ "\""

def curlInput (req : Request) : Option String := do
  guard (safeUrl req.url && req.headers.all safeHeader)
  let fields := req.headers.map fun (key, value) => "header = " ++ quoteOption (key ++ ": " ++ value)
  return String.intercalate "\n" (("url = " ++ quoteOption req.url) :: fields) ++ "\n"

private def headerEnd (bytes : ByteArray) : Option Nat := Id.run do
  for i in [3:min bytes.size 1048576] do
    if bytes[i]! == 10 && bytes[i-1]! == 13 && bytes[i-2]! == 10 && bytes[i-3]! == 13 then
      return some (i+1)
  return none

def parseResponse (url : String) (bytes : ByteArray) : Option Response := do
  let offset ← headerEnd bytes
  let raw ← String.fromUTF8? (bytes.extract 0 (offset-4))
  let statusLine :: lines := raw.splitOn "\r\n" | none
  let protocol :: code :: reason := statusLine.splitOn " " | none
  guard (protocol.startsWith "HTTP/")
  let status ← code.toNat?
  guard (100 ≤ status && status < 600)
  let headers ← lines.mapM fun line => do
    let key :: values := line.splitOn ":" | none
    guard (!values.isEmpty)
    return (key.toLower, (String.intercalate ":" values).trimAscii.toString)
  return {url, status, reason := String.intercalate " " reason, headers, body := bytes.extract offset bytes.size}

end Vnpm.Registry.Http
