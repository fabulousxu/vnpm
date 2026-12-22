import Vnpm.Graph.Bundle
import Vnpm.Lifecycle.GitScope
import Vnpm.Lockfile.Rebuild
import Vnpm.Config.Redact

namespace Vnpm.Lifecycle.ScriptIdentity

open Package Config Graph

/-- Only resolution metadata and incoming dependencies are used to grant
    permission. The installed manifest's name and version are display data. -/
structure Inbound where
  registry : Bool
  edges : List (String × String)
  resolved : String
  deriving Repr

structure Subject extends Inbound where
  ctx : Spec.Context
  rootReal : String
  path : String
  realpath : String
  links : List Inbound := []
  inStore : Bool := false
  bundled : Bool := false
  deriving Repr

abbrev LinkIndex := Graph.Map (List Inbound)

def inbound (t : Tree) (n : Node) : Inbound :=
  ⟨Lockfile.Rebuild.registryDependency t n.location,
    (t.edgesIn n.location).map (fun e => (e.name,e.spec)), n.resolved⟩

def linkIndex (t : Tree) : LinkIndex :=
  t.all.foldr (fun n acc => match n.link with
    | some target => acc.insert target (inbound t n :: acc[target]?.getD [])
    | none => acc) {}

def subject (t : Tree) (idx : LinkIndex) (n : Node) : Subject :=
  { toInbound := inbound t n, ctx := ⟨t.opts.root,t.opts.home⟩
    rootReal := ((t.node? "").map (·.realpath)).getD t.opts.root
    path := n.path, realpath := n.realpath, links := idx[n.location]?.getD []
    inStore := n.inStore, bundled := (Bundle.bundler t n.location).isSome }

def store (s : Subject) : Bool :=
  s.inStore || [s.ctx.base,s.rootReal].any fun root =>
    let dir := Path.absolute root "node_modules/.store" ++ "/"
    s.path.startsWith dir || s.realpath.startsWith dir

def registryNode (s : Subject) : Bool :=
  s.registry || (store s && s.edges.isEmpty && !s.links.isEmpty && s.links.all (·.registry))

def sources (s : Subject) : List String :=
  if !s.resolved.isEmpty then [s.resolved]
  else if store s || s.links.isEmpty then []
  else (((s.links.map (·.resolved)) ++ [s.realpath,s.path]).filter (!·.isEmpty)).eraseDups

def edgeName (ctx : Spec.Context) (i : Inbound) : Option String :=
  i.edges.findSome? fun (name,spec) => do
    let parsed ← (Spec.resolve ctx name spec).toOption
    let (request,_) ← parsed.registryTarget?
    request.name

def fromEdges (s : Subject) : Option String := do
  if let some name := edgeName s.ctx s.toInbound then return name
  guard (store s && s.edges.isEmpty)
  let first ← s.links.head?
  let name ← edgeName s.ctx first
  guard (s.links.all fun link => link.registry && edgeName s.ctx link == some name)
  return name

structure Trusted where
  name : String
  version : Option String
  deriving Repr, DecidableEq

def fromAddress (url : String) : Option Trusted := do
  let (name,version) ← Lockfile.Legacy.fromTgz "" url
  guard (!name.isEmpty && !version.isEmpty)
  return ⟨name,some version⟩

def trusted (s : Subject) : Option Trusted :=
  fromAddress s.resolved <|> (fromEdges s).map (⟨·,none⟩)

def display (s : Subject) (nodeName nodeVersion : String) : String × String :=
  match trusted s with
  | none => (nodeName,nodeVersion)
  | some t => (t.name,t.version.getD nodeVersion)

def exact (raw : String) : Bool :=
  (raw.splitOn "||").all fun item => (SemVer.valid (SemVer.trim item)).isSome

def bare (spec : String) : Bool := spec == "*" || spec.isEmpty

def accepts (constraint : Spec.Constraint) (spec : String) (version : Option String)
    (deny : Bool) : Bool :=
  match constraint with
  | .tag _ => false
  | .version _ => (version.map (· == spec)).getD deny
  | .range r => bare spec || (exact spec && (version.map r.satisfies).getD deny)

def registryMatch (s : Subject) (req : Spec.Request) (c : Spec.Constraint) (deny : Bool) : Bool :=
  registryNode s && (trusted s).any fun t =>
    req.name == some t.name && accepts c (SemVer.trim req.rawSpec) t.version deny

def gitRef (g : Spec.Git) : String :=
  (g.attrs.commit.filter (!·.isEmpty)).getD
    ((g.hosted.map (fun h => (h.ref.dropPrefix "#").toString)).getD "")

def gitPolicy (repo key : Spec.Git) (deny : Bool) : Bool :=
  GitScope.grant repo key || (deny && (gitRef repo).startsWith (gitRef key))

def gitMatch (resolved : String) (key : Spec.Git) (deny := false) : Bool := Id.run do
  if !resolved.startsWith "git" then return false
  let .ok parsed := Spec.parse ⟨"/","/"⟩ resolved | return false
  let .git repo := parsed.source | return false
  let same := match key.hosted,repo.hosted with
    | some a,some b => a.host == b.host && a.project == b.project
    | _,_ => key.fetch.any (fun url => !url.isEmpty && repo.fetch == some url)
  return same && gitPolicy repo key deny

def matchParsed (s : Subject) (parsed : Spec.Result) (deny : Bool) : Bool :=
  match parsed.source with
  | .registry c => registryMatch s parsed.request c deny
  | .alias .. => false
  | .git g =>
    -- Hosted keys may drop a trailing '#'. Inspect the caller's actual
    -- fragment when deciding whether the key is a whole-repository grant.
    gitMatch s.resolved {g with save := parsed.request.rawSpec} deny
  | .path p => (sources s).any fun value =>
    value == p.save || value == p.fetch || value == "file:" ++ p.fetch
  | .remote url => (sources s).contains url

def matchesKey (s : Subject) (key : String) (deny := false) : Bool :=
  (Spec.parse s.ctx key).toOption.any (matchParsed s · deny)

private def gitTransport (scheme : String) :=
  ["git+ssh","git+http","git+https","git+git"].contains scheme.toLower

private def splitUrl (input : String) : Option (String × String × String) := do
  let scheme :: _ :: _ := input.splitOn "://" | none
  let rest := (input.drop (scheme.length + 3)).toString
  let host := (rest.takeWhile (fun (c : Char) => !"/?#".contains c)).toString
  return (scheme,host,(rest.drop host.length).toString)

def withoutAuth (key : String) : String := Id.run do
  let some (scheme,host,path) := splitUrl key | return key
  if !gitTransport scheme then return key
  return scheme ++ "://" ++ ((host.splitOn "@").getLast?.getD "") ++ path

private def userInfo (key : String) : Bool :=
  let authority := if key.startsWith "//" then
      ((key.drop 2).takeWhile fun (c : Char) => !"/?#".contains c).toString
    else ((splitUrl key).map fun (_,host,_) => host).getD ""
  let first := (key.takeWhile (fun (c : Char) => !"/\\".contains c)).toString
  authority.contains '@' || match first.splitOn "@" with
    | user :: host :: _ => !user.isEmpty && !user.contains ':' && host.contains ':'
    | _ => false

/-- New suggested policy entries must not persist URL credentials,
    opaque query strings, tokens or mutable Git branch labels. -/
def safeKey (ctx : Spec.Context) (key : String) : Bool := Id.run do
  if key.contains '?' || redact key != key || userInfo key then return false
  let .ok parsed := Spec.parse ctx key | return false
  let raw := (key.dropPrefix "git+").toString
  let scheme := ((raw.splitOn ":").headD "").toLower
  if scheme == "http" || scheme == "https" then
    let some url := Config.url? raw | return false
    let some (_,host,_) := splitUrl url | return false
    if host.contains '@' || (host.contains '[' != host.contains ']') then return false
  match parsed.source with
  | .remote _ => return !((key.splitOn "#").tail.any (!·.isEmpty))
  | .git g =>
    let ref := gitRef g
    return ref.isEmpty || (7 ≤ ref.length && ref.length ≤ 40 &&
      ref.toList.all (fun c => c.isDigit || ('a' ≤ c.toLower && c.toLower ≤ 'f')))
  | _ => return true

def sourceKey (s : Subject) : Option String := Id.run do
  if (trusted s).any (fun t => matchesKey s t.name) then return none
  let path := Path.relative s.ctx.base s.realpath
  let localKeys := if path.isEmpty then [] else
    [if path.startsWith "." then "file:" ++ path else "file:./" ++ path]
  let raw := sources s
  return (localKeys ++ raw.map withoutAuth ++ raw).find? fun key =>
    safeKey s.ctx key && matchesKey s key

end Vnpm.Lifecycle.ScriptIdentity
