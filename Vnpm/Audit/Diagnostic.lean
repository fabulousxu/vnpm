import Vnpm.CLI.RegistryError
import Vnpm.Data.Inspect

namespace Vnpm.Audit.Diagnostic

open Registry.Http

inductive Failure where
  | request (code text : String)
  | invalid (text : String)
  | status (res : Response)

def Failure.response : Failure → Option Response
  | .status res => some res
  | _ => none

def Failure.cause : Failure → CLI.RegistryError.Cause
  | .status res => CLI.RegistryError.cause res "POST"
  | .request code text => ⟨"FetchError",code,text⟩
  | .invalid text => ⟨"FetchError","FETCH_ERROR",text⟩

def Failure.message (f : Failure) : String := f.cause.message

def privateHeader (name : String) :=
  let keys := ["authorization","proxy-authorization","set-cookie","cookie","npm-otp","x-fetch-attempts"]
  keys.contains name || keys.contains name.toLower

/-- The response is not authoritative for the local attempt number. -/
def headerRows (r : Response) : Json.Fields :=
  let rows := r.headers.filter fun (k,_) => !privateHeader k
  let keys := (rows.map Prod.fst).eraseDups
  let entries := keys.map fun k => (k,Json.arr (rows.filterMap fun (name,v) =>
    if name == k then some (.str v) else none))
  entries ++ [("x-fetch-attempts",.arr [.str (toString r.attempts)])]

def headers (r : Response) : Json := Json.object (headerRows r)

/-- An optional audit failure suppresses only the report. Required audits
    propagate the original error. A successful empty object is still a report. -/
def select {ε α : Type} (required : Bool) : Except ε α → Except ε (Option α)
  | .ok report => .ok (some report)
  | .error e => if required then .error e else .ok none

structure Details where
  method : String
  uri : String
  headers : Json
  statusCode : Json
  body : Json

structure Message where
  message : String
  details : Option Details := none

def Failure.diagnostic (f : Failure) : Message :=
  {message := f.message, details := f.response.map fun r =>
    {method := "POST", uri := r.url, headers := headers r,
     statusCode := .num r.status, body := r.json.getD (.str r.text)}}

def Message.fields (m : Message) : Json.Fields :=
  ("message",Json.str (Config.redact m.message)) :: m.details.toList.flatMap fun d =>
    [("method",Json.str d.method), ("uri",.str (Config.redact d.uri)), ("headers",d.headers),
      ("statusCode",d.statusCode), ("body",d.body)]

/-- The utility buffers the fields above. A failing CLI appends its own
    error object before flushing, without changing the original fields. -/
def Message.output (m : Message) (json color : Bool) (trailer : Json.Fields := []) : String :=
  Config.redact <| if json then (Json.obj (m.fields ++ trailer)).render "  "
    else match m.details.map Details.body with
      | some (Json.str text) => text
      | value => Inspect.value value color 2

def failureText := "audit endpoint returned an error"

end Vnpm.Audit.Diagnostic
