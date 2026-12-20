import Vnpm.Package.Spec.Registry
import Vnpm.Package.Spec.Git
import Vnpm.Package.Spec.Local
import Vnpm.Config.Url

namespace Vnpm.Package.Spec

structure Context where
  base : String
  home : String
  deriving BEq, Repr

inductive Source where
  | registry (constraint : Constraint)
  | alias (target : Request) (constraint : Constraint)
  | path (value : Local)
  | remote (url : String)
  | git (repo : Git)
  deriving Repr, BEq

structure Result where
  request : Request
  source : Source
  deriving Repr, BEq

def Result.type (out : Result) : String :=
  match out.source with
  | .registry c => c.type
  | .alias .. => "alias"
  | .path value => if value.archive then "file" else "directory"
  | .remote _ => "remote"
  | .git _ => "git"

def Result.registry (out : Result) : Bool :=
  match out.source with
  | .registry _ | .alias .. => true
  | _ => false

def Result.save? (out : Result) : Option String :=
  match out.source with
  | .registry _ | .alias .. => none
  | .path path => some path.save
  | .remote url => some url
  | .git repo => some repo.save

def Result.fetch? (out : Result) : Option String :=
  match out.source with
  | .registry _ => some (SemVer.trim out.request.rawSpec)
  | .alias .. => none
  | .path path => some path.fetch
  | .remote url => some url
  | .git repo => repo.fetch

def Result.format (out : Result) := out.request.asString out.save? out.fetch?

def Result.purl (out : Result) (registryUrl := defaultRegistry) : Except Error String :=
  Spec.purl out.request out.type registryUrl

def Result.registryTarget? (out : Result) : Option (Request × Constraint) :=
  match out.source with
  | .alias req c => some (req, c)
  | .registry c => some (out.request, c)
  | _ => none

def alias (req : Request) (target : Result) : Except Error Result :=
  match target.source with
  | .alias .. => .error ⟨"", "nested aliases not supported"⟩
  | .registry c =>
    if target.request.name.isNone then .error ⟨"", "aliases must have a name"⟩
    else .ok ⟨req, .alias target.request c⟩
  | _ => .error ⟨"", "aliases only work for registry deps"⟩

def urlSource (spec scheme : String) : Except Error Source := do
  if gitSchemes.contains scheme then return .git (← fromGitUrl spec scheme)
  if scheme == "http" || scheme == "https" then
    if (Config.url? spec).isNone then throw ⟨"ERR_INVALID_URL", "Invalid URL"⟩
    return .remote spec
  throw ⟨"EUNSUPPORTEDPROTOCOL", s!"Unsupported URL Type \"{scheme}:\": {spec}"⟩

/-- A nested alias can only consume characters from the original spec.
    Keep the bound explicit and report exhaustion separately from invalid input. -/
def classify (ctx : Context) (req : Request) : Nat → Except Error Result
  | 0 => .error ⟨"", "alias nesting exceeds input length"⟩
  | n + 1 => do
    let spec := req.rawSpec
    if fileSpec spec then return ⟨req, .path (fromFile spec ctx.base ctx.home)⟩
    if spec.toLower.startsWith "npm:" then
      let sub ← parseRequest (spec.drop 4).toString
      return ← alias req (← classify ctx sub n)
    if let some repo := Hosted.parse? spec then return ⟨req, .git (← fromHosted repo)⟩
    if let some scheme := protocol? spec then return ⟨req, ← urlSource spec scheme⟩
    if spec.contains '/' || tarball spec then return ⟨req, .path (fromFile spec ctx.base ctx.home)⟩
    return ⟨req, .registry (← registry req)⟩

def resolveRequest (ctx : Context) (req : Request) : Except Error Result :=
  classify ctx req (req.rawSpec.length + 1)

def resolve (ctx : Context) (name spec : String) : Except Error Result := do
  resolveRequest ctx (← request (some name) spec)

def parse (ctx : Context) (raw : String) : Except Error Result := do
  resolveRequest ctx (← parseRequest raw)

end Vnpm.Package.Spec
