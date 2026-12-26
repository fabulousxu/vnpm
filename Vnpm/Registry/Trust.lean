import Vnpm.Data.Uuid
import Vnpm.Package.Hosted
import Vnpm.Registry.Access

namespace Vnpm.Registry.Trust

open Config

inductive Provider where
  | github | gitlab | circleci
  deriving Repr, DecidableEq

def Provider.key : Provider → String
  | .github => "github"
  | .gitlab => "gitlab"
  | .circleci => "circleci"

def Provider.title : Provider → String
  | .github => "GitHub Actions"
  | .gitlab => "GitLab CI/CD"
  | .circleci => "CircleCI"

def Provider.entity : Provider → String
  | .github => "GitHub repository"
  | .gitlab => "GitLab project"
  | .circleci => "CircleCI pipeline"

inductive Claims where
  | github (file repository environment : String)
  | gitlab (file project environment : String)
  | circleci (org project pipeline origin : String) (contexts : List String)
  deriving Repr, DecidableEq

def Claims.provider : Claims → Provider
  | .github .. => .github
  | .gitlab .. => .gitlab
  | .circleci .. => .circleci

def optional (key v : String) : Json.Fields := if v.isEmpty then [] else [(key,.str v)]

def ids (key : String) (items : List String) : Json.Fields :=
  if items.isEmpty then [] else [(key,.arr (items.map Json.str))]

def Claims.fields : Claims → Json.Fields
  | .github f repo env =>
    [("file",.str f),("repository",.str repo)] ++ optional "environment" env
  | .gitlab f project env =>
    [("file",.str f),("project",.str project)] ++ optional "environment" env
  | .circleci org project pipeline origin contexts =>
    [("orgId",.str org),("projectId",.str project),("pipelineDefinitionId",.str pipeline),
      ("vcsOrigin",.str origin)] ++ ids "contextIds" contexts

def Claims.json : Claims → Json
  | .github f repo env =>
    .obj ([("repository",.str repo),("workflow_ref",.obj [("file",.str f)])] ++ optional "environment" env)
  | .gitlab f project env =>
    .obj ([("project_path",.str project),("ci_config_ref_uri",.obj [("file",.str f)])] ++ optional "environment" env)
  | .circleci org project pipeline origin contexts =>
    .obj ([("oidc.circleci.com/org-id",.str org),("oidc.circleci.com/project-id",.str project),
      ("oidc.circleci.com/pipeline-definition-id",.str pipeline),("oidc.circleci.com/vcs-origin",.str origin)]
      ++ ids "oidc.circleci.com/context-ids" contexts)

def Claims.urls : Claims → Json.Fields
  | .github f repo _ =>
    let base := "https://github.com/" ++ Uri.escape repo "\"<>`{}"
    [("file", .str (base ++ "/blob/HEAD/.github/workflows/" ++ Uri.escape f "\"<>`{}")),
      ("repository", .str base)]
  | .gitlab f project _ =>
    let base := "https://gitlab.com/" ++ Uri.escape project "\"<>`{}"
    [("file", .str (base ++ "/-/blob/HEAD/" ++ Uri.escape f "\"<>`{}")), ("project", .str base)]
  | .circleci _ _ _ origin _ => [("vcsOrigin", .str ("https://" ++ origin))]

inductive Warning where
  | wrongHost
  | different (localName entered : String)
  deriving Repr, DecidableEq

structure Plan where
  name : String
  claims : Claims
  publish : Bool
  stage : Bool
  inferred : List String := []
  warning : Option Warning := none
  deriving Repr, DecidableEq

def permissions (publish stage : Bool) : List Json :=
  (if publish then [.str "createPackage"] else []) ++
  (if stage then [.str "createStagedPackage"] else [])

def Plan.permissions (p : Plan) : Json := .arr (Trust.permissions p.publish p.stage)

def Plan.body (p : Plan) : Json :=
  .arr [.obj [("type",.str p.claims.provider.key),("claims",p.claims.json),("permissions",p.permissions)]]

def Plan.submit (p : Plan) (preview consent : Bool) : Option Submit.Change :=
  if preview || !consent || (!p.publish && !p.stage) then none else some (Submit.json .post p.body)

def revocation (preview : Bool) (id : String) : Option (String × Submit.Change) :=
  if preview || !Membership.resource id || !Http.safeValue id then none
  else some ("trust/" ++ Membership.component id,{method := .delete})

def consent (answer : String) : Bool :=
  ["y","yes"].contains answer.toLower

def text (opts : Bindings) (key : String) : String :=
  match opts.lookup key with
  | none | some .null => ""
  | some v => v.render

def safePart (s : String) : Bool :=
  Membership.resource s && Http.safeValue s && !(s.toList.any fun c => "\\?#%:".contains c)

def circle (opts : Bindings) : Except String Claims := do
  let org := text opts "org-id"
  let project := text opts "project-id"
  let pipeline := text opts "pipeline-definition-id"
  let origin := text opts "vcs-origin"
  let contexts := opts.reverse.filterMap fun (key,v) =>
    if key == "context-id" && v != .null then some v.render else none
  let required := [("org-id",org),("project-id",project),("pipeline-definition-id",pipeline)]
  for (key,v) in required ++ [("vcs-origin",origin)] do
    if v.isEmpty then throw (key ++ " is required")
  for (key,v) in required do
    unless Uuid.valid v do throw (key ++ " must be a valid UUID")
  if origin.contains "://" then
    throw "vcs-origin must not include a scheme (e.g., use 'github.com/owner/repo' not 'https://github.com/owner/repo')"
  let parts := origin.splitOn "/"
  if parts.length < 3 then throw "vcs-origin must be in format 'provider/owner/repo'"
  unless contexts.all Uuid.valid do throw "context-id must be a valid UUID"
  unless parts.all safePart && !(parts.headD "").contains '@' do throw "Invalid vcs-origin"
  return .circleci org project pipeline origin contexts

def fromManifest (pkg : Json) : Option Package.Hosted.Repo :=
  let repo := pkg.get "repository"
  Package.Hosted.parse? (repo.text "url" (repo.string?.getD ""))

def plan (provider : Provider) (arg : String) (opts : Bindings) (pkg : Json) :
    Except String Plan := do
  let publish := opts.lookup "allow-publish" == some (.flag true)
  let stage := opts.lookup "allow-stage-publish" == some (.flag true)
  unless publish || stage do
    throw "At least one permission flag is required (--allow-publish, --allow-stage-publish)"
  let name := if arg.isEmpty then pkg.text "name" else arg
  if name.isEmpty then throw "Package name must be specified either as an argument or in package.json file"
  unless Http.safeValue name && !name.contains "://" do throw "Invalid package name"
  if provider == .circleci then return {name, publish, stage, claims := ← circle opts}
  let github := provider == .github
  let kind := if github then "GitHub Actions Workflow" else "GitLab CI/CD Pipeline"
  let key := if github then "repository" else "project"
  let file := text opts "file"
  if file.isEmpty then throw (kind ++ " must be specified with the file option")
  unless file.endsWith ".yml" || file.endsWith ".yaml" do throw (kind ++ " must end in .yml or .yaml")
  if file.contains '/' then throw ((if github then "GitHub Actions workflow" else "GitLab CI/CD pipeline file") ++
    " must be just a file not a path")
  let same := arg.isEmpty || arg == pkg.text "name"
  let repo := fromManifest pkg
  let supplied := text opts key
  let entity := if supplied.isEmpty then (repo.map (·.project)).getD "" else supplied
  let mut warning := none
  if let some r := repo then
    if same && r.provider != provider.key then
      if supplied.isEmpty then throw ("Repository in package.json is not a " ++ provider.entity)
      warning := some .wrongHost
    else if same && r.project != entity then warning := some (.different r.project entity)
  if entity.isEmpty then throw (provider.entity ++ " must be specified with " ++ key ++ " option" ++
    if same then " or inferred from the package.json repository field" else "")
  let parts := entity.splitOn "/"
  if github && parts.length != 2 then throw "GitHub repository must be specified in the format owner/repository"
  if !github && parts.length < 2 then
    throw "GitLab project must be specified in the format group/project or group/subgroup/project"
  let env := text opts "environment"
  unless parts.all safePart && safePart file && Http.safeValue env && !env.contains "://" do
    throw "Invalid trusted publishing configuration"
  let inferred := (if arg.isEmpty then ["package"] else []) ++ (if supplied.isEmpty then [key] else [])
  let claims := if github then Claims.github file entity env else .gitlab file entity env
  return {name, publish, stage, claims, inferred, warning}

def response (provider : String) (data : Json) : Json.Fields :=
  let c := data.get "claims"
  let fields : Json.Fields := match provider with
    | "github" => [("file",(c.get "workflow_ref").get "file"),("repository",c.get "repository"),
        ("environment",c.get "environment")]
    | "gitlab" => [("file",(c.get "ci_config_ref_uri").get "file"),("project",c.get "project_path"),
        ("environment",c.get "environment")]
    | "circleci" => [("orgId",c.get "oidc.circleci.com/org-id"),("projectId",c.get "oidc.circleci.com/project-id"),
        ("pipelineDefinitionId",c.get "oidc.circleci.com/pipeline-definition-id"),
        ("vcsOrigin",c.get "oidc.circleci.com/vcs-origin"),("contextIds",c.get "oidc.circleci.com/context-ids")]
    | _ => []
  ([("id",data.get "id"),("type",data.get "type")] ++ fields).filter fun p => Package.Update.truthy p.2

end Vnpm.Registry.Trust
