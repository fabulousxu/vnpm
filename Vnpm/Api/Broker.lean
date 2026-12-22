import Vnpm.Api.Wire
import Vnpm.Package.Name
import Vnpm.Registry.Submit
import Vnpm.Registry.ResponseCache

namespace Vnpm.Api.Broker

open Registry Http Address

/-- A child may request metadata or an archive. It cannot send a body,
    override the destination host, choose a method or supply credentials. -/
def readable (line : String × String) : Bool :=
  ["pacote-version","pacote-req-type","pacote-pkg-id","pacote-integrity",
   "accept","if-none-match","if-modified-since"].contains line.1 &&
    safeHeader line && !ResponseCache.sensitive line.1

def canonical (s : String) : Bool :=
  (Address.parse s).any (fun u => u.format == s)

/-- A scoped tarball label contains the complete URL after the package.
    Strip the exact suffix before inspecting its name. A URL is not a name. -/
def source? (kind label url packageId : String) : Option String := do
  match kind with
  | "packument" => return (← label.dropPrefix? "registry:").toString
  | "tarball" =>
    if let some rest := label.dropPrefix? "remote:" then
      return (← rest.dropSuffix? ("@" ++ url)).toString
    let raw ← label.dropPrefix? "registry:"
    return (← raw.dropSuffix? ("@" ++ packageId)).toString
  | _ => none

def scope (req : Http.Request) : Option String := do
  let kind ← req.headers.lookup "pacote-req-type"
  let label ← req.headers.lookup "pacote-pkg-id"
  let name ← source? kind label req.url req.packageId
  guard (Package.Name.validOld name)
  Package.Name.scope? name

def authority (anonymize : Bool) (base target : URL) : Option String :=
  if !anonymize && base.query.isEmpty && Submit.under base target then some base.format else none

structure Ticket where
  id : Nat
  url : String
  scope : Option String
  headers : Headers

def ticket (id : Nat) (base : String) (req : Http.Request) (anonymize : Bool) :
    Except Error Ticket := do
  let some scope := Address.parse base | throw invalid
  let some target := Address.parse req.url | throw invalid
  if target.format != req.url || scope.format != base || !req.headers.all readable then throw invalid
  return ⟨id,req.url,authority anonymize scope target,req.headers⟩

def Ticket.json (t : Ticket) : Json :=
  .arr [.str "get", .str (toString t.id), .str t.url, (t.scope.map Json.str).getD .null,
    .obj (t.headers.map fun (k,v) => (k,.str v))]

def header : Json → Option (String × String)
  | .arr [.str key,.str value] =>
    if safeHeader (key,value) && !ResponseCache.sensitive key then some (key.toLower,value) else none
  | _ => none

structure Receipt where
  id : String
  url : String
  status : Nat
  reason : String
  headers : Headers

def Receipt.valid (r : Receipt) (id : Nat) : Bool :=
  r.id == toString id && canonical r.url && 200 ≤ r.status && r.status < 600 &&
    safeValue r.reason && r.headers.all safeHeader

def malformed : Failure := ⟨"EAPIPROTOCOL","Invalid HTTP reply from API transport"⟩

def deliver (id : Nat) (r : Receipt) (body : ByteArray) : Outcome :=
  if r.valid id then .ok ⟨r.url,r.status,r.reason,r.headers,body,false,1⟩ else .error malformed

def reply (id : Nat) (method : String) (data : Json) (body : ByteArray) : Outcome := do
  match method,data with
  | "http",.arr [.str seq,.str url,.str code,.str reason,.arr fields] =>
    let some status := code.toNat? | throw malformed
    let some headers := fields.mapM header | throw malformed
    deliver id ⟨seq,url,status,reason,headers⟩ body
  | "failure",.arr [.str seq,.str code,.str message] =>
    if seq == toString id && body.isEmpty && safeValue code && !code.isEmpty then
      throw ⟨code,message⟩
    throw malformed
  | _,_ => throw malformed

end Vnpm.Api.Broker
