import Vnpm.Graph.Dependency
import Vnpm.Package.GitIdentity

namespace Vnpm.Graph

open Package

/-- The declaration that ties an immutable Git object to a symbolic ref.
    A transplanted installation lacks the parent's public lock record. -/
inductive GitReference where
  | parent
  | installed
  | fetched (ref : String)
  deriving Repr, DecidableEq

/-- Only properties read by dep-valid. 'name' denotes the installation slot,
    which can differ from the package name when the request is an alias. -/
structure Candidate where
  name : String
  version : String := ""
  realpath : String := ""
  resolved : String := ""
  isLink : Bool := false
  workspace : Bool := false
  saved : Option String := none
  gitRef : GitReference := .parent
  deriving Repr, DecidableEq

structure Origin where
  ctx : Spec.Context
  installLinks : Bool := false
  resolved : String := ""
  locked : Json := .null
  deriving Repr

structure Validation where
  valid : Bool
  errors : List (String × Spec.Error) := []
  deriving Repr, BEq

namespace Validity

def context (o : Origin) : Spec.Context := Id.run do
  if o.resolved.isEmpty then return o.ctx
  let .ok ⟨_, .path p⟩ := Spec.parse o.ctx o.resolved | return o.ctx
  return if p.archive then { o.ctx with base := Config.Path.parent p.fetch } else o.ctx

def lockFields := ["dependencies", "optionalDependencies", "devDependencies", "peerDependencies"]

def lockedCommit (o : Origin) (name : String) : Option String := do
  let spec ← lockFields.findSome?
    fun k => (((o.locked.get k).get name).string?).filter (!·.isEmpty)
  let ⟨_, .git git⟩ ← (Spec.resolve o.ctx name spec).toOption | none
  return git.attrs.commit.getD ""

def pinned (commit : String) : Bool :=
  commit.length ≥ 40 && commit.length ≤ 64 &&
    commit.toList.all (fun c => c.isDigit || "abcdefABCDEF".contains c)

def sameRepo (request : Spec.Git) (result : Spec.Result) (pin : Bool) : Bool :=
  let host := match result.source with
    | .git git => git.hosted
    | _ => none
  match host with
  | none => result.fetch? == request.fetch
  | some dest => request.hosted.any fun src =>
    src.host == dest.host && src.project == dest.project && (!pin || src.ref == dest.ref)

def satisfiesLoose (version text : String) : Bool :=
  (SemVer.Range.parse text true).any (·.satisfies version)

def commitValid (commit : String) (locked : Option String) : Bool :=
  locked.all (· == commit)

def referenceMatches (o : Origin) (c : Candidate) (commit : String) : Bool :=
  match c.gitRef with
  | .parent => commitValid commit (lockedCommit o c.name)
  | .installed => commit.isEmpty
  | .fetched ref => ref == commit

def git (o : Origin) (c : Candidate) (repo : Spec.Git) : Bool := Id.run do
  let .ok result := Spec.parse o.ctx c.resolved | return false
  let commit := repo.attrs.commit.getD ""
  let pin := pinned commit
  let .git actual := result.source | return false
  if !sameRepo repo result pin || !GitSource.matchesResolution repo.attrs actual.attrs then return false
  if let some text := repo.attrs.range.filter (!·.isEmpty) then
    return satisfiesLoose c.version text
  -- The parent lock describes the old installation. A newly fetched
  -- commit instead answers the request that produced this candidate.
  return pin || referenceMatches o c commit

def directory (installLinks : Bool) (c : Candidate) (path : String) : Bool :=
  if installLinks && !c.workspace then !c.isLink
  else c.isLink && Config.Path.absolute "/" c.realpath == path

def fileResolution (resolved fetch : String) : Bool :=
  resolved.replace "\\" "/" == "file:" ++ fetch.replace "\\" "/"

def tarball (c : Candidate) (p : Spec.Local) : Bool :=
  !c.isLink && (if c.resolved.isEmpty then c.saved == some p.save
    else fileResolution c.resolved p.fetch)

def registry (ctx : Spec.Context) (c : Candidate) (req : Spec.Request) :
    Spec.Constraint → Bool
  | .tag _ => (Spec.parse ctx c.resolved).toOption.any (·.type == "remote")
  | .version target => (SemVer.parse c.version true).any fun v => SemVer.cmp v target == .eq
  | .range r => SemVer.trim req.rawSpec == "*" || r.satisfies c.version

def satisfies (o : Origin) (c : Candidate) (spec : Spec.Result) : Bool :=
  match spec.source with
  | .registry k => registry o.ctx c spec.request k
  | .alias target k => registry o.ctx c target k
  | .path p => if p.archive then tarball c p else directory o.installLinks c p.fetch
  | .remote url => c.resolved == url
  | .git repo => git o c repo

def check (o : Origin) (c : Candidate) (text : String) : Validation :=
  match Spec.resolve (context o) c.name (if text.isEmpty then "*" else text) with
  | .error e => ⟨false, [(text, e)]⟩
  | .ok spec => ⟨satisfies o c spec, []⟩

def accepted (o : Origin) (c : Candidate) (spec : String) (accept : Option String) : Validation :=
  let first := check o c spec
  if first.valid then first
  else match accept with
    | none => first
    | some alt =>
      let second := check o c alt
      ⟨second.valid, first.errors ++ second.errors⟩

end Validity

def Dependency.validate (dep : Dependency) (o : Origin) (c : Candidate) : Validation :=
  if c.name != dep.name then ⟨false, []⟩
  else Validity.accepted o c dep.spec dep.accept

/-- On an unlocked edge validation is a pure function of the complete
    declaration, origin and candidate. Locked origins can consult the
    parent's lock entry and are always checked directly. -/
structure Validation.Input where
  dependency : Dependency
  base : String
  home : String
  installLinks : Bool
  resolved : String
  candidate : Candidate
  deriving DecidableEq

def Validation.Input.run (input : Input) : Validation :=
  input.dependency.validate
    ⟨⟨input.base, input.home⟩, input.installLinks, input.resolved, .null⟩ input.candidate

structure Validation.Saved where
  input : Input
  result : Validation
  correct : result = input.run

def Validation.recall (q : Input) (old : Option Saved) : Saved :=
  match old with
  | some hit => if hit.input = q then hit else ⟨q, q.run, rfl⟩
  | none => ⟨q, q.run, rfl⟩

def Dependency.checkCached (d : Dependency) (old : Option Validation.Saved)
    (o : Origin) (c : Candidate) : Validation × Option Validation.Saved :=
  match o.locked with
  | .null =>
    let checked := Validation.recall ⟨d, o.ctx.base, o.ctx.home, o.installLinks, o.resolved, c⟩ old
    (checked.result, some checked)
  | _ => (d.validate o c, none)

/-- A selective override excludes the versions matched by its selector.
    Versions elsewhere in the original range remain eligible. Bundled
    dependencies of installed packages keep their raw requirements. -/
def Dependency.constrained (dep : Dependency) (o : Origin) (c : Candidate)
    (selector : Option String) (bundled : Bool) : Validation := Id.run do
  let some key := selector | return dep.validate o c
  let raw := {dep with spec := dep.rawSpec}
  if bundled then return raw.validate o c
  let first := dep.validate o c
  if first.valid || dep.rawSpec == dep.spec then return first
  let original := raw.validate o c
  let errors := first.errors ++ original.errors
  if !original.valid then return ⟨false, errors⟩
  let excluded := {dep with spec := key}.validate o c
  return ⟨!excluded.valid, errors ++ excluded.errors⟩

inductive Problem where
  | missing | peerLocal | invalid
  deriving DecidableEq, Repr

def Problem.label : Problem → String
  | .missing => "MISSING"
  | .peerLocal => "PEER LOCAL"
  | .invalid => "INVALID"

def Dependency.problem (dep : Dependency) (top localChild : Bool)
    (result : Option Validation) : Option Problem :=
  match result with
  | none => if dep.kind.isOptional then none else some .missing
  | some r =>
    if dep.kind.isPeer && localChild && !top then some .peerLocal
    else if r.valid then none else some .invalid

end Vnpm.Graph
