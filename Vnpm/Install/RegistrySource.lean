import Vnpm.Graph.Bundle
import Vnpm.Registry.Proxy
import Vnpm.Registry.SourcePolicy
import Vnpm.Install.Diff

namespace Vnpm.Install.RegistrySource

open Graph Registry Registry.Address Package

def prefixPath (path base : String) : Bool :=
  path == base || path.startsWith (base ++ "/")

def strip (path : String) := (path.dropSuffix "/").toString

/-- Match a full source URL by authority and a component boundary.
    A bare host rule deliberately ignores the source port. -/
def rewrite? (u registry : URL) (rule : String) (source : Option URL) : Option URL := do
  let host := source.map (·.host) |>.getD rule
  let base := (source.map (strip ·.path)).getD ""
  guard (rule == "always" || host == (if source.isSome then u.host else Proxy.hostname u))
  guard (base.isEmpty || prefixPath u.path base)
  let dir := strip registry.path
  let path := if !base.isEmpty then dir ++ (u.path.drop base.length).toString
    else if dir.isEmpty || prefixPath u.path dir then u.path
    else dir ++ u.path
  return {u with scheme := registry.scheme, host := registry.host, path}

def replace (u registry : URL) (rule : String) : URL :=
  let rule := if rule == "npmjs" || rule.isEmpty then "registry.npmjs.org" else rule
  match rewrite? u registry rule (Address.parse rule) with
  | some result => {result with path := if result.path.isEmpty then "/" else result.path}
  | none => u

structure Claim where
  name : String
  root : Bool
  peer : Bool
  alias : Bool
  deriving Repr, BEq

def ordinaryPeer (peer alias : Bool) := peer && !alias

def makeClaim (name : String) (root peer alias : Bool) : Claim :=
  ⟨name,root,ordinaryPeer peer alias,alias⟩

def useRaw (bundled conditional valid : Bool) : Bool :=
  bundled || (conditional && !valid)

def claim (t : Tree) (n : Node) (e : Edge) : Option Claim := do
  let parent ← t.node? e.src
  let bundled := (Bundle.bundler t n.location).any (!·.isEmpty)
  let valid := bundled || e.selector.isNone ||
    (e.toDependency.validate (parent.origin t.opts t.lock) n.candidate).valid
  let raw := useRaw bundled e.selector.isSome valid
  let ctx : Spec.Context := ⟨t.opts.root,t.opts.home⟩
  let spec ← (Spec.resolve ctx e.name (if raw then e.rawSpec else e.spec)).toOption
  let (target, _) ← spec.registryTarget?
  let name ← target.name
  let alias := spec.type == "alias"
  return makeClaim name (parent.isRoot || parent.workspace) e.kind.isPeer alias

/-- Ordinary peer declarations constrain the slot. Aliases select the actual
    registry package. Preserve all explicit aliases when a root name wins. -/
def preferred (claims : List Claim) : List Claim :=
  let regular := claims.filter (!·.peer)
  let roots := regular.filter (·.root)
  if !roots.isEmpty then roots else if !regular.isEmpty then regular else claims

def names (claims : List Claim) : List String :=
  (preferred claims ++ claims.filter (·.alias)).map (·.name) |>.eraseDups

def selected (t : Tree) (n : Node) : Option (List String) := do
  let valid := (t.edgesIn n.location).filter (·.problem.isNone)
  return names (← valid.mapM (claim t n))

def directory (reg : URL) := strip reg.path ++ "/"

def covers (reg u : URL) : Bool :=
  sameOrigin reg u && u.path.startsWith (directory reg)

def agrees (reg other : URL) : Bool :=
  sameOrigin reg other && directory reg == directory other

def mediated (registries : List URL) (u : URL) : Bool :=
  match registries with
  | [] => false
  | first :: rest => covers first u && rest.all (agrees first)

def authorized (t : Tree) (n : Node) (pick : String → String) (u : URL) : Bool :=
  match selected t n |>.bind (·.mapM (fun name => Address.parse (pick name))) with
  | some registries => mediated registries u
  | none => false

/-- Exemption is confined to the checked HTTP address. Otherwise the
    usual remote-source policy, including the root edge check, applies. -/
def denial (cfg : Config.Layers) (u : URL) (spec : Spec.Result) (approved direct : Bool) :
    Option Registry.SourcePolicy.Denial :=
  if approved && spec.type == "remote" && spec.fetch? == some u.format then none
  else SourcePolicy.check cfg spec direct

/-- The project node_modules has already been checked before loading
    trees. All other parents wait for the same directory check, regardless
    of depth. Within each group preserve the original diff visit order.
    Force changes scheduling only, never filesystem checks. -/
def atRoot (t : Tree) (n : Node) : Bool :=
  (n.parent.bind t.node?).any Node.isRoot

def queue (t : Tree) (p : Diff.Plan) (force := false) : List Node :=
  let jobs := p.visits.filterMap (·.edit.desired?)
  if force then jobs else
  let (first, later) := jobs.partition (atRoot t)
  first ++ later

end Vnpm.Install.RegistrySource
