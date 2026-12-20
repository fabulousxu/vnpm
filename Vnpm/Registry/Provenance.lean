import Vnpm.Registry.ProvenanceData
import Vnpm.Registry.Publish
import Vnpm.Config.CI
import Vnpm.Data.JsonError
import Vnpm.Data.Utf8

namespace Vnpm.Registry.Provenance

open Config

structure Subject where
  name : String
  sha512 : String
  deriving Repr, BEq

def subject (release : Publish.Release) (digest : ByteArray) : Except Package.Spec.Error Subject := do
  return ⟨← release.spec.purl, Binary.hex digest⟩

def Subject.json (s : Subject) : Json :=
  .obj [("name",.str s.name),("digest",.obj [("sha512",.str s.sha512)])]

def provider (env : Environment) :=
  ((CI.vendor env).bind (names.lookup ·)).getD "null"

def payloadType := "application/vnd.in-toto+json"

def field (env : Environment) (name : String) := (env.lookup name).getD "undefined"

def picked (env : Environment) (keys : List (String × String)) : Json :=
  .obj (keys.filterMap fun (k,var) => (env.lookup var).map (fun val => (k,.str val)))

def workflow (env : Environment) : String × String :=
  let value := (env.lookup "GITHUB_WORKFLOW_REF").getD ""
  let repo := field env "GITHUB_REPOSITORY" ++ "/"
  let relative := match value.splitOn repo with
    | a :: b :: tail => a ++ String.intercalate repo (b :: tail)
    | _ => value
  match relative.splitOn "@" with
  | first :: ref :: more => (first,String.intercalate "@" (ref :: more))
  | _ => ((relative.dropEnd 1).toString,relative)

def github (env : Environment) : Json :=
  let e := field env
  let (path,ref) := workflow env
  let repo := e "GITHUB_SERVER_URL" ++ "/" ++ e "GITHUB_REPOSITORY"
  let descriptor := Json.obj [("ref",.str ref),("repository",.str repo),("path",.str path)]
  let internal := picked env [("event_name","GITHUB_EVENT_NAME"),("repository_id","GITHUB_REPOSITORY_ID"),
    ("repository_owner_id","GITHUB_REPOSITORY_OWNER_ID")]
  let dep := Json.obj [("uri",.str ("git+" ++ repo ++ "@" ++ e "GITHUB_REF")),
    ("digest",picked env [("gitCommit","GITHUB_SHA")])]
  let build := Json.obj [
    ("buildType",.str "https://slsa-framework.github.io/github-actions-buildtypes/workflow/v1"),
    ("externalParameters",.obj [("workflow",descriptor)]),("internalParameters",.obj [("github",internal)]),
    ("resolvedDependencies",.arr [dep])]
  let invocation := repo ++ "/actions/runs/" ++ e "GITHUB_RUN_ID" ++ "/attempts/" ++ e "GITHUB_RUN_ATTEMPT"
  let builder := "https://github.com/actions/runner/" ++ e "RUNNER_ENVIRONMENT"
  let run := Json.obj [("builder",.obj [("id",.str builder)]),("metadata",.obj [("invocationId",.str invocation)])]
  .obj [("buildDefinition",build),("runDetails",run)]

def parameters (env : Environment) := picked env (gitlabKeys.map fun key => (key,key))

def gitlab (env : Environment) : Json :=
  let e := field env
  let material := Json.obj [("uri",.str ("git+" ++ e "CI_PROJECT_URL")),
    ("digest",picked env [("sha1","CI_COMMIT_SHA")])]
  let config := material.assign "entryPoint" ((env.lookup "CI_JOB_NAME").map Json.str)
  let context := picked env [("name","CI_RUNNER_DESCRIPTION"),("architecture","CI_RUNNER_EXECUTABLE_ARCH"),
    ("server","CI_SERVER_URL"),("project","CI_PROJECT_PATH")]
  let context := context.set "job" (picked env [("id","CI_JOB_ID")])
  let context := context.set "pipeline" (picked env [("id","CI_PIPELINE_ID"),("ref","CI_CONFIG_PATH")])
  let invocation := Json.obj [("configSource",config),("parameters",parameters env),("environment",context)]
  let completeness := Json.obj [("parameters",.bool true),("environment",.bool true),("materials",.bool false)]
  let details := Json.obj [("buildInvocationId",.str (e "CI_JOB_URL")),("completeness",completeness),
    ("reproducible",.bool false)]
  let builder := e "CI_PROJECT_URL" ++ "/-/runners/" ++ e "CI_RUNNER_ID"
  .obj [("buildType",.str "https://github.com/npm/cli/gitlab/v0alpha1"),("builder",.obj [("id",.str builder)]),
    ("invocation",invocation),("metadata",details),("materials",.arr [material])]

def statement (s : Subject) (isGitlab : Bool) (predicate : Json) : Json :=
  .obj [("_type",.str ("https://in-toto.io/Statement/" ++ if isGitlab then "v0.1" else "v1")),
    ("subject",.arr [s.json]),
    ("predicateType",.str ("https://slsa.dev/provenance/" ++ if isGitlab then "v0.2" else "v1")),
    ("predicate",predicate)]

def build (env : Environment) (s : Subject) : Option Json :=
  if CI.gitlab env then some (statement s true (gitlab env))
  else if CI.github env then some (statement s false (github env))
  else none

def missing := "No subject found in sigstore bundle payload"
def many := "Found more than one subject in the sigstore bundle payload"
def wrongDigest := "Provenance subject digest does not match the package"
def noPayload := "No dsseEnvelope with payload found in sigstore bundle"

def compareSubject (s : Subject) (v : Json) : Except String Unit :=
  if (v.get "name").string? != some s.name then
    let got := ((v.get? "name").map Inspect.asString).getD "undefined"
    .error ("Provenance subject " ++ got ++ " does not match the package: " ++ s.name)
  else if (v.get? "digest").isNone then .error "Cannot read properties of undefined (reading 'sha512')"
  else if v.get "digest" == .null then .error "Cannot read properties of null (reading 'sha512')"
  else if ((v.get "digest").get "sha512").string? != some s.sha512 then .error wrongDigest
  else .ok ()

def check (s : Subject) (doc : Json) : Except String Unit :=
  match (doc.get "subject").items with
  | [] => .error missing
  | [v] => compareSubject s v
  | _ => .error many

/-- This only checks the expected subject. Signature and log verification
    are separate required operations on the same bundle. -/
def extract (bundle : Json) : Except String Json := do
  let encoded := (bundle.get "dsseEnvelope").text "payload"
  if encoded.isEmpty then throw noPayload
  let data := Utf8.decode (Binary.displayBase64 encoded)
  (Json.parse data).mapError (fun _ => "Failed to parse payload from dsseEnvelope: " ++ JsonError.describe data false)

def inspect (s : Subject) (bundle : Json) : Except String Unit := do
  check s (← extract bundle)

def attachment (bundle : Json) : Json :=
  let serialized := bundle.render
  let media := (Json.obj []).assign "content_type" (bundle.get? "mediaType")
  (media.set "data" (.str serialized)).set "length" (.num (Utf16.length serialized))

def filename (r : Publish.Release) := r.name ++ "-" ++ r.version ++ ".sigstore"

def attach (doc : Json) (r : Publish.Release) (bundle : Json) : Json :=
  doc.set "_attachments" ((doc.get "_attachments").set (filename r) (attachment bundle))

end Vnpm.Registry.Provenance
