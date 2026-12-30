import Vnpm.Install.Isolated.Graph
import Vnpm.Install.BinLinks
import Vnpm.Data.Base64

namespace Vnpm.Install.Isolated

open Graph

def package (n : Node) :=
  Workspaces.folderName (if n.packageName.isEmpty then n.path else n.packageName)

def keyId (name version : String) := name ++ "@" ++ version

def keySource (source : String) (patch : Option String) :=
  "::" ++ source ++ ((patch.map ("::patch:" ++ ·)).getD "")

/-- Arborist memoizes two proxies per source node. An optional edge to
    a local directory visits its external proxy, even when no store
    entry will be materialized for that directory. -/
structure ProxyRef where
  loc : String
  stored : Bool
  deriving Repr, BEq, DecidableEq, Hashable, ReflBEq, LawfulBEq

instance : ToString ProxyRef := ⟨(·.loc)⟩

def start (g : View) (loc : String) : ProxyRef :=
  ⟨loc, !loc.isEmpty && !g.isMember loc⟩

def Branch.references (b : Branch) :=
  hashGroups (b.dirs.map (ProxyRef.mk · false)) (b.deps.map (ProxyRef.mk · true))
    (b.optional.map (ProxyRef.mk · true))

def labelFor (n : Node) (stored : Bool) :=
  keyId (package n) (if stored then n.version else "undefined")

def identifier (g : View) (n : Node) := labelFor n (start g n.location).stored

def suffix (g : View) (n : Node) :=
  let source := if n.isRoot then "undefined" else if n.resolved.isEmpty then "null" else n.resolved
  let patch := g.opts.patches.byLocation[n.location]?
  keySource source (patch.map (·.integrity))

structure KeyRecord (α : Type) where
  label : String
  source : String
  children : List α

abbrev KeyEntry := KeyRecord String

def entryAt (g : View) (ref : ProxyRef) : Option (KeyRecord ProxyRef) := do
  let n ← g.tree.node? ref.loc
  return ⟨labelFor n ref.stored, suffix g n, (g.out ref.loc).references⟩

structure WalkRows (α : Type) [BEq α] [Hashable α] where
  seen : Std.HashSet α := {}
  lines : Array String := #[]

abbrev Rows := WalkRows String

/-- Keep the first path to each reachable object in ordered DFS, also for
    diamonds and cycles. The depth bound counts only new nodes. -/
def visitUsing {α : Type} [BEq α] [Hashable α] [ToString α]
    (lookup : α → Option (KeyRecord α)) (loc : α) (path : String)
    (rows : WalkRows α) (fuel : Nat) : Except Graph.Error (WalkRows α) := do
  if rows.seen.contains loc then return rows
  match fuel with
  | 0 => throw ⟨"EINVALIDTREE","Store traversal exceeded inventory"⟩
  | fuel + 1 =>
    let some n := lookup loc | throw ⟨"EINVALIDTREE","Missing store dependency " ++ toString loc⟩
    let next := path ++ n.label
    let line := next ++ n.source
    let mut out : WalkRows α := ⟨rows.seen.insert loc,rows.lines.push line⟩
    for dep in n.children do
      out ← visitUsing lookup dep (next ++ "->") out fuel
    return out

def visit (g : View) := visitUsing (entryAt g)

def WalkRows.render {α : Type} [BEq α] [Hashable α] (rows : WalkRows α) :=
  let sorted := rows.lines.toList.mergeSort fun a b => Utf16.units a <= Utf16.units b
  String.intercalate "," sorted

def keyText (g : View) (loc : String) : Except Graph.Error String := do
  return (← visit g (start g loc) "" {} (g.tree.nodes.size * 2)).render

def token (digest : ByteArray) : String :=
  ((((Binary.base64 digest).replace "+" "-").replace "/" "_").dropEndWhile (· == '=')).toString

def renderKey (label : String) (digest : ByteArray) (patched : Bool) :=
  label ++ "-" ++ token digest ++ (if patched then "+patch" else "")

def storageKey (g : View) (n : Node) (digest : ByteArray) : String :=
  renderKey (identifier g n) digest (g.opts.patches.byLocation.contains n.location)

def slotName (s : String) : Bool :=
  Package.Name.validOld s && BinLinks.safe s

def keyShape (s : String) : Bool :=
  BinLinks.safe s && match s.splitOn "/" with
  | [_] => true
  | [scope,_] => scope.startsWith "@"
  | _ => false

def base (key : String) := "node_modules/.store/" ++ key

/-- Treat all names, versions and key bytes as untrusted, even when
    an archive or the previous lock supplied the metadata. -/
def location (key name : String) : Option String := do
  if !keyShape key || !slotName name then none
  return Location.dependency (base key) name

end Vnpm.Install.Isolated
