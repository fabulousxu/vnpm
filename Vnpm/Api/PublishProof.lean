import Vnpm.Api.Submission
import Vnpm.Registry.Attestation

namespace Vnpm.Api.PublishProof

open Registry Provenance

def usage (message : String) : Error := {code := "EUSAGE",message}

def conflict := usage "provenance and provenanceFile cannot be used together"

def kind (generate supplied offline : Bool) : Result :=
  match Attestation.plan false offline generate (if supplied then "supplied" else "") with
  | .offline => .error {code := "ENOTCACHED",message := "Refusing network-dependent provenance in offline mode"}
  | .conflict => .error conflict
  | .generate => .ok (.str "generate")
  | .supplied _ => .ok (.str "supplied")
  | _ => .error invalid

def subjectOf (p : Submission.Plan) (digest : ByteArray) : Except Error Subject :=
  (subject p.release digest).mapError Submission.problem

def start (p : Submission.Plan) (digest : ByteArray) (generate supplied offline : Bool) : Wire.Reply := do
  let op ← kind generate supplied offline
  let s ← subjectOf p digest
  return {metadata := (p.json.set "subject" s.json).set "kind" op}

def readSubject (raw : Json) : Except Error Subject := do
  let some name := (raw.get "name").string? | throw invalid
  let some sha512 := ((raw.get "digest").get "sha512").string? | throw invalid
  return ⟨name,sha512⟩

def violation (message : String) : Error :=
  if message.startsWith "Cannot read properties" then Request.typeError message
  else if message.startsWith "Failed to parse payload from dsseEnvelope:" then
    {name := "SyntaxError",message}
  else {message}

def checked (s : Subject) (bundle : Json) : Except Error Unit :=
  (inspect s bundle).mapError violation

def checkInput : Json → Result
  | .arr [raw,bundle] => do
    checked (← readSubject raw) bundle
    return .bool true
  | _ => .error invalid

/-- Prepare bytes for the caller to hold until the SDK completes.
    Recompute the subject from the archive in this frame. A previous
    subject check, or an identifier from the caller, is never authority
    for a new payload. Signature verification is a separate JS effect. -/
def attach (p : Submission.Plan) (bundle : Json) (data sha1 sha512 : ByteArray)
    (entries : List Vnpm.Archive.Entry) : Wire.Reply := do
  let s ← subjectOf p sha512
  checked s bundle
  let doc ← (Vnpm.Archive.Publication.body entries p.release p.options
    (Submission.payload data sha1 sha512)).mapError Submission.problem
  return ⟨p.json,(Provenance.attach doc p.release bundle).render.toUTF8⟩

end Vnpm.Api.PublishProof
