import Vnpm.Api.PublishProof

namespace Vnpm.Api.PublishBuild

open Config Registry Provenance PublishProof

def vendorFlags : CI.Predicate → List String
  | .present k => [k]
  | .either ks | .every ks => ks
  | .equals .. | .includes .. => []

def indicators :=
  ["ACTIONS_ID_TOKEN_REQUEST_URL","SIGSTORE_ID_TOKEN"] ++
  CI.vendors.flatMap fun pair => vendorFlags pair.2

/-- Only these strings are needed to construct the statement and select
    a CI vendor. For provider detection and identity availability pass
    a separate set of booleans, never the token or the request URL. -/
def values := gitlabKeys ++ ["CI_NAME","NODE","CI_RUNNER_EXECUTABLE_ARCH",
  "GITHUB_WORKFLOW_REF","GITHUB_REPOSITORY","GITHUB_SERVER_URL","GITHUB_EVENT_NAME",
  "GITHUB_REPOSITORY_ID","GITHUB_REPOSITORY_OWNER_ID","GITHUB_REF","GITHUB_SHA",
  "GITHUB_RUN_ID","GITHUB_RUN_ATTEMPT","RUNNER_ENVIRONMENT"]

def keys : Json → Result
  | .null => .ok (.arr [.arr (values.map Json.str),.arr (indicators.map Json.str)])
  | _ => .error invalid

def project (key : String) (v : Json) : Option String :=
  if values.contains key then v.string?
  else if indicators.contains key && v == .bool true then some "1"
  else none

def environment (raw : Json) : Environment :=
  raw.fields.filterMap fun (key,v) => (project key v).map fun value => (key,value)

def visibility (p : Submission.Plan) : String :=
  "/-/package/" ++ p.release.spec.request.escapedName?.getD "undefined" ++ "/visibility"

def requirements (p : Submission.Plan) (env : Environment) : Result := do
  (Attestation.prerequisites env).mapError usage
  if p.options.access.string? == some "public" then return .null
  return .str (visibility p)

def affirmative : Json → Bool
  | .bool b => b
  | _ => false

def authorize (p : Submission.Plan) (env : Environment) (evidence : Json) : Result := do
  let request ← requirements p env
  if request.string?.isSome && !affirmative evidence then throw (usage Attestation.privatePackage)
  return .str (provider env)

def permission : Json → Result
  | .arr [fields,.obj input] => do
    requirements (← Submission.plan fields) (environment (.obj input))
  | .arr [fields,.obj input,evidence] => do
    authorize (← Submission.plan fields) (environment (.obj input)) evidence
  | _ => .error invalid

def unsupported : Error :=
  Request.typeError ("The first argument must be of type string or an instance of Buffer, ArrayBuffer, " ++
    "or Array or an Array-like Object. Received undefined") "ERR_INVALID_ARG_TYPE"

def signing (env : Environment) (s : Subject) : Result :=
  match build env s with
  | none => .error unsupported
  | some doc => .ok (.arr [.str payloadType,.str doc.render])

def statement : Json → Result
  | .arr [.obj input,.arr [raw]] => do
    signing (environment (.obj input)) (← readSubject raw)
  | _ => .error invalid

def changed := ({code := "EPROVENANCE",message := "Signer returned a different statement"} : Error)

def location (bundle : Json) : Option String := do
  let entry ← ((bundle.get "verificationMaterial").get "tlogEntries").items.head?
  guard (Package.Update.truthy entry)
  let index := ((entry.get? "logIndex").map Inspect.asString).getD "undefined"
  return "https://search.sigstore.dev/?logIndex=" ++ index

/-- This checks byte identity, not signature validity. Production signing
    remains an explicit SDK capability outside the Lean kernel. -/
def receipt (text : String) (bundle : Json) : Result :=
  let dsse := bundle.get "dsseEnvelope"
  if dsse.text "payloadType" == payloadType &&
      dsse.text "payload" == Binary.base64 text.toUTF8 then
    .ok ((location bundle).map Json.str |>.getD .null)
  else .error changed

def confirm : Json → Result
  | .arr [.str text,.obj bundle] => receipt text (.obj bundle)
  | _ => .error invalid

end Vnpm.Api.PublishBuild
