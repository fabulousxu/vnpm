import Vnpm.CLI.RegistryError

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

end Vnpm.Audit.Diagnostic
