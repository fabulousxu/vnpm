import Vnpm.Audit.Diagnostic
import Vnpm.Arborist.Log
import Vnpm.Data.Binary
import Vnpm.Data.Utf8

namespace Vnpm.Arborist.AuditError

open Audit.Diagnostic Registry Inspect Config
open Registry.Http (Response Headers)

/-- Limit verbose logging to response fields used for the diagnostic.
    In particular, no cookie, bearer, OTP or opaque extension headers. -/
def publicHeader (k : String) : Bool :=
  ["content-type","content-length","content-encoding","cache-control","date","connection",
   "transfer-encoding","retry-after","expires","www-authenticate","npm-notice"].contains k

def displayHeaders (h : Headers) : Headers :=
  (h.filter fun (k, _) => publicHeader k).map fun (k, v) => (k, redact v)

def hidden (key : String) :=
  let lower := key.toLower
  protectedKey key || privateHeader key ||
    ["auth","authtoken","password","privatekey","token","otp","secret","access_token",
     "refresh_token","id_token","client_secret"].contains lower

def safeBody : Nat → Json → Json
  | 0, _ => .str "***"
  | n+1, .obj rows => .obj (rows.map fun (k,v) =>
      (redact k, if hidden k then .str "***" else safeBody n v))
  | n+1, .arr items => .arr (items.map (safeBody n))
  | _+1, .str text => .str (redact text)
  | _+1, v => v

/-- Recompute the message from the same scrubbed data used by the
    inspector. JSON objects without an error field may appear in full
    in an HTTP exception's first line. -/
def displayResponse (r : Response) : Response :=
  let body := match r.json with
    | some doc => (safeBody 32 doc).render.toUTF8
    | none =>
      let text := Utf8.decode r.body
      let shown := redact text
      if shown == text then r.body else shown.toUTF8
  {r with headers := displayHeaders r.headers, body, reason := redact r.reason, url := redact r.url}

def packageId (url : String) : Option String := do
  let address ← Address.parse url
  let path := (address.path.drop 1).toString
  guard (!path.startsWith "-")
  let fields := path.splitOn "/"
  let value ← match fields.dropWhile (· != "_rewrite") with
    | [] => fields.getLast?
    | _ :: rest => rest.head?
  Uri.decode value

def preview (data : ByteArray) : String :=
  let pieces := (data.extract 0 50).data.toList.map Binary.hexByte
  let left := data.size - 50
  let more := if left == 0 then "" else
    " ... " ++ toString left ++ (if left == 1 then " more byte" else " more bytes")
  "<Buffer " ++ String.intercalate " " pieces ++ more ++ ">"

def headerText (color : Bool) (r : Response) :=
  let fields := (headerRows r).map fun (k,v) => property color k (render color 2 v 9)
  (collection fields 1 false false "[Object: null prototype] ").text

def literal (s : String) : String :=
  (redact s).map fun c => if c.toNat < 32 || (127 ≤ c.toNat && c.toNat ≤ 159) then ' ' else c

def describe (f : Failure) (color : Bool) : String :=
  let f := match f with
    | .status r => Failure.status (displayResponse r)
    | _ => f
  let cause := f.cause
  let field := fun k v => "  " ++ k ++ ": " ++ value v color
  let code := field "code" (some (.str cause.code))
  let rows := match f with
    | .status r =>
      let body := match r.json with
        | some doc => (render color 1 doc 10).text
        | none => preview r.body
      ["  headers: " ++ headerText color r, field "statusCode" (some (.num r.status)), code,
       field "method" (some (.str "POST")), field "uri" (some (.str r.url)), "  body: " ++ body,
       field "pkgid" ((packageId r.url).map Json.str)]
    | .invalid _ => [code, field "errno" (some (.str cause.code)), field "type" (some (.str "invalid-json"))]
    | .request .. => [code, field "errno" (some (.str cause.code)), field "type" (some (.str "system"))]
  "audit error " ++ cause.name ++ ": " ++ literal cause.message ++ " {\n" ++
    String.intercalate ",\n" rows ++ "\n}"

def detail (f : Failure) : String :=
  let text := match f.response with
    | some res =>
      let r := displayResponse res
      (r.json.map Inspect.asString).getD (Utf8.decode r.body)
    | none => "undefined"
  "audit error " ++ literal text

end Vnpm.Arborist.AuditError
