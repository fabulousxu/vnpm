import Vnpm.Config.Input
import Vnpm.Config.Url
import Vnpm.Config.Vendors

namespace Vnpm.Config.CI

def generalMarkers := [
  "BUILD_ID","BUILD_NUMBER","CI","CI_APP_ID","CI_BUILD_ID","CI_BUILD_NUMBER","CI_NAME",
  "CONTINUOUS_INTEGRATION","RUN_ID"]

def simpleMarkers : Predicate → List String
  | .present k => [k]
  | .either keys => keys
  | _ => []

/-- The remaining rules are covered by a general variable or by the
    Heroku check in detect. See detect_iff for the pinned vendor table. -/
def markers := generalMarkers ++ vendors.flatMap fun v => simpleMarkers v.2

def detect (env : Environment) : Bool :=
  env.lookup "CI" != some "false" &&
    ((env.lookup "NODE").any (·.contains "/app/.heroku/node/bin/node") ||
      markers.any fun k => (env.lookup k).any (!·.isEmpty))

def enabled (env : Environment) := env.lookup "CI" != some "false"

def present (env : Environment) (key : String) :=
  (env.lookup key).any (!·.isEmpty)

def matchesEnv (env : Environment) : Predicate → Bool
  | .present key => present env key
  | .every keys => keys.all (present env)
  | .either keys => keys.any (present env)
  | .equals key value => env.lookup key == some value
  | .includes key text => (env.lookup key).any (·.contains text)

def github (env : Environment) := enabled env && present env "GITHUB_ACTIONS"
def gitlab (env : Environment) := enabled env && present env "GITLAB_CI"
def circle (env : Environment) := enabled env && present env "CIRCLECI"

/-- ci-info keeps the name of the last matching vendor. Individual provider
    flags remain available even when more than one match succeeds. -/
def vendor (env : Environment) : Option String :=
  if enabled env then (vendors.reverse.find? fun v => matchesEnv env v.2).map Prod.fst else none

def serverName (host runner : String) : String :=
  if host.isEmpty then ""
  else if host == "github.com" then
    match runner with
    | "github-hosted" => "dotcom-hosted"
    | "self-hosted" => "dotcom-selfhosted"
    | _ => "dotcom"
  else if host == "ghe.com" || host.endsWith ".ghe.com" then "ghecom"
  else "ghes"

/-- Read only the authority of a validated href. Special schemes have
    already gone through IDNA, port validation and path normalization.
    An opaque path containing a later "://" has no authority. -/
def serializedHost (href : String) : String :=
  let after := (Url.cut href ':').2.getD ""
  if !after.startsWith "//" then ""
  else
    let authority := ((after.drop 2).takeWhile (fun c : Char => !"/?#".contains c)).toString
    let endpoint := (authority.splitOn "@").getLast?.getD ""
    if endpoint.startsWith "[" then (Url.cut endpoint ']').1 ++ "]"
    else (Url.cut endpoint ':').1

def server (raw runner : String) : String :=
  match Url.option (JS.trim raw) with
  | none => ""
  | some href => serverName (serializedHost href).toLower (JS.trim runner)

def agent (env : Environment) : String := Id.run do
  let some name := vendor env | return ""
  let sub := if github env then server ((env.lookup "GITHUB_SERVER_URL").getD "")
      ((env.lookup "RUNNER_ENVIRONMENT").getD "") else ""
  return "ci/" ++ name ++ if sub.isEmpty then "" else "/" ++ sub

end Vnpm.Config.CI
