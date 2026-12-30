import Vnpm.Lifecycle.Review

namespace Vnpm.Lifecycle.Approval

open ScriptIdentity Graph Package

def primary (s : Subject) := (sources s).headD ""

def hosted (s : Subject) : Option (Hosted.Repo × String) := do
  let parsed ← (Spec.parse s.ctx (primary s)).toOption
  let .git repo := parsed.source | none
  let host ← repo.hosted
  return ({host with ref := ""},gitRef repo)

def localSource (raw : String) := raw.startsWith "file:" || raw.startsWith "/"

def nameKey (s : Subject) : Option String :=
  let raw := primary s
  if raw.startsWith "git" then (hosted s).map (·.1.shortcut)
  else if localSource raw then some raw
  else (trusted s).map (·.name)

def versionedKey (s : Subject) : Option String := do
  let raw := primary s
  if raw.startsWith "git" then
    let (h,ref) ← hosted s
    return h.shortcut ++ (if ref.isEmpty then "" else "#" ++ ref)
  if raw.startsWith "https://" || raw.startsWith "http://" then
    let t ← trusted s
    return t.name ++ "@" ++ (← t.version)
  guard (localSource raw)
  return raw

/-- A denial of another version is relevant to writing a broader approval,
    even though it need not block running the currently installed version. -/
def targets (s : Subject) (key : String) : Bool := Id.run do
  let .ok spec := Spec.parse s.ctx key | return false
  match spec.source with
  | .registry _ => return (trusted s).any (fun t => some t.name == spec.request.name)
  | .git g =>
    let some x := g.hosted | return false
    let some (y,_) := hosted s | return false
    return x.host == y.host && x.project == y.project
  | .path _ | .remote _ => return matchParsed s spec false
  | .alias .. => return false

def matchArgument (s : Subject) (node : Node) (arg : String) : Bool := Id.run do
  let (name,version) := display s node.name node.version
  if name.isEmpty then return false
  let .ok spec := Spec.parse s.ctx arg | return name == arg
  if name != spec.request.name.getD arg then return false
  if !["version","range"].contains spec.type then return true
  let raw := SemVer.trim spec.request.rawSpec
  if bare raw then return true
  return (SemVer.Range.parse raw true).any (·.satisfies version)

structure Selection where
  nodes : List Node := []
  missing : List String := []

def select (t : Tree) (idx : LinkIndex) (args : List String) : Selection := Id.run do
  let mut nodes := []
  let mut missing := []
  let inputs := t.all.map (fun n => (n,subject t idx n))
  for arg in args do
    let mut seen : Locations := {}
    for (n,s) in inputs do
      if !matchArgument s n arg then continue
      let some target := t.node? n.target | continue
      if target.isRoot || target.workspace || (Bundle.bundler t target.location).isSome ||
          seen.contains target.location then continue
      seen := seen.insert target.location
      nodes := target :: nodes
    if seen.isEmpty then missing := arg :: missing
  return ⟨nodes.reverse,missing.reverse⟩

structure Group where
  name : String
  first : Subject
  more : List Subject := []

def Group.members (g : Group) := g.first :: g.more

structure Buckets where
  names : Json.Fields := []
  byName : Graph.Map (List Subject) := {}

def Buckets.add (b : Buckets) (key : String) (s : Subject) : Buckets :=
  let names := if b.byName.contains key then b.names else (key, Json.null) :: b.names
  ⟨names, b.byName.insert key (s :: b.byName[key]?.getD [])⟩

def Buckets.groups (b : Buckets) : List Group :=
  (Json.object b.names.reverse).fields.filterMap fun (name,_) => do
    let first :: more := (b.byName[name]?.getD []).reverse | none
    return (⟨name,first,more⟩ : Group)

def skipped (n : Node) : String :=
  let label := if n.name.isEmpty then "<unknown>" else n.name
  "skipping " ++ label ++ ": no trusted identity for policy key"

/-- Preserve command diagnostics separately from the package writer.
    A node without a trusted key must never reach a writer group. -/
def collect (acc : Buckets × List String) (p : Node × Subject) : Buckets × List String :=
  match nameKey p.2 with
  | some key => (acc.1.add key p.2, acc.2)
  | none => (acc.1, skipped p.1 :: acc.2)

def group (nodes : List (Node × Subject)) : List Group × List String :=
  let (b, warnings) := nodes.foldl collect ({}, [])
  (b.groups, warnings.reverse)

structure Change where
  key : String
  kind : String
  deriving Repr, DecidableEq

structure Edit where
  entries : Json.Fields
  changes : List Change := []
  warning : Option String := none
  deriving Repr

def dropKeys (e : Edit) (why : Option String) (remove : String → Json → Bool) : Edit :=
  let (removed,keep) := e.entries.partition (fun (k,v) => remove k v)
  let changes := why.toList.flatMap fun w => removed.map fun (k,_) => (⟨k,w⟩ : Change)
  {e with entries := keep, changes := e.changes ++ changes}

def put (e : Edit) (key : String) (approve : Bool) : Edit :=
  let changed := match e.entries.lookup key with
    | some (.bool b) => b != approve
    | _ => true
  {e with entries := Json.put key (.bool approve) e.entries
          changes := if changed then e.changes ++ [⟨key,"added"⟩] else e.changes}

def deny (g : Group) (entries : Json.Fields) : Edit :=
  let e := dropKeys {entries} (some "removed-pinned-allow")
    (fun k _ => k != g.name && targets g.first k)
  put e g.name false

def denial (g : Group) (entries : Json.Fields) : Option String :=
  g.members.findSome? fun s => entries.findSome? fun (k,v) => do
    let .bool false := v | none
    guard (targets s k)
    return k

def denyWarning (g : Group) (key : String) : String :=
  let nameOnly := (Spec.parse g.first.ctx key).toOption.any fun p =>
    p.type == "tag" || (p.type == "range" && bare (SemVer.trim p.request.rawSpec))
  if nameOnly then key ++ " is denied; remove the entry from allowScripts to approve " ++ g.name ++ "."
  else key ++ " is a versioned deny; run `npm install-scripts deny " ++ g.name ++ "` " ++
    "to widen the deny to all versions of " ++ g.name ++ ", or remove the entry " ++
    "to approve " ++ g.name ++ "."

def pinWarning (name : String) :=
  name ++ ": approved by name (all versions) because its package-lock.json entry has no " ++
    "\"resolved\" URL, so npm can't pin a specific version. Run `npm install` to refresh " ++
    "the lockfile and enable pinning."

def single (s : Subject) (k : String) (v : Json) :=
  v == .bool true && targets s k && (Spec.parse s.ctx k).toOption.any (·.type == "version")

def approve (g : Group) (entries : Json.Fields) (pin : Bool) : Edit := Id.run do
  if let some key := denial g entries then return {entries,warning := some (denyWarning g key)}
  let versions := g.members.map versionedKey
  let installed := (versions.filterMap id).eraseDups
  if !pin || versions.contains none then
    let e := dropKeys {entries} (if pin then some "removed-pinned-allow" else none)
      (fun k v => k != g.name && single g.first k v)
    let e := put e g.name true
    if pin && !e.changes.isEmpty then return {e with warning := some (pinWarning g.name)}
    return e
  let e := dropKeys {entries} (some "removed-stale")
    (fun k v => single g.first k v && !installed.contains k)
  let e := installed.foldl (fun e k => put e k true) e
  if !installed.isEmpty && !installed.contains g.name then
    return dropKeys e (some "replaced-by-pin") (fun k v => k == g.name && v == .bool true)
  return e

/-- Low-level writer for one package, before CLI grouping. Like
    applyApprovalForPackage, the caller groups versions of one identity.
    A nameless subject can still match an existing denial by URL. The
    fallback is a diagnostic label only and can never become a key. -/
def editPackage (nodes : List Subject) (entries : Json.Fields) (grant pin : Bool) : Edit :=
  match nodes with
  | [] => {entries}
  | first :: more =>
    match nameKey first with
    | some name =>
      let g := {name,first,more : Group}
      if grant then approve g entries pin else deny g entries
    | none =>
      let g := {name := "this package",first,more : Group}
      let warning := if grant then (denial g entries).map (denyWarning g) else none
      {entries,warning}

structure Summary where
  name : String
  changes : List Change

structure UpdateResult where
  entries : Json.Fields
  summaries : List Summary
  warnings : List String

def update (groups : List Group) (entries : Json.Fields) (grant pin : Bool) : UpdateResult := Id.run do
  let mut entries := entries
  let mut summaries := []
  let mut warnings := []
  for g in groups do
    let e := if grant then approve g entries pin else deny g entries
    entries := (Json.object e.entries).fields
    summaries := (⟨g.name,e.changes⟩ : Summary) :: summaries
    if let some w := e.warning then warnings := w :: warnings
  return ⟨entries,summaries.reverse,warnings.reverse⟩

end Vnpm.Lifecycle.Approval
