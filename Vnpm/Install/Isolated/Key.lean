import Vnpm.Install.Isolated.Graph
import Vnpm.Install.BinLinks
import Vnpm.Data.Base64

namespace Vnpm.Install.Isolated

open Graph

def package (n : Node) :=
  Workspaces.folderName (if n.packageName.isEmpty then n.path else n.packageName)

def identifier (g : View) (n : Node) :=
  let version := if n.isRoot || g.isMember n.location then "undefined" else n.version
  package n ++ "@" ++ version

def suffix (g : View) (n : Node) :=
  let source := if n.isRoot then "undefined" else if n.resolved.isEmpty then "null" else n.resolved
  let patch := g.opts.patches.byLocation[n.location]?
  "::" ++ source ++ ((patch.map (fun p => "::patch:" ++ p.integrity)).getD "")

structure Rows where
  seen : Locations := {}
  lines : Array String := #[]

/-- Keep the first path to each reachable object in ordered DFS, also for
    diamonds and cycles. The depth bound counts only new nodes. -/
def visit (g : View) (loc path : String) (rows : Rows) (fuel : Nat) : Except Graph.Error Rows := do
  if rows.seen.contains loc then return rows
  match fuel with
  | 0 => throw ⟨"EINVALIDTREE","Store traversal exceeded inventory"⟩
  | fuel + 1 =>
    let some n := g.tree.node? loc | throw ⟨"EINVALIDTREE","Missing store dependency " ++ loc⟩
    let next := path ++ identifier g n
    let line := next ++ suffix g n
    let mut out : Rows := ⟨rows.seen.insert loc,rows.lines.push line⟩
    for dep in (g.out loc).hashOrder do
      out ← visit g dep (next ++ "->") out fuel
    return out

def keyText (g : View) (loc : String) : Except Graph.Error String := do
  let rows ← visit g loc "" {} g.tree.nodes.size
  let sorted := rows.lines.toList.mergeSort fun a b => Utf16.units a <= Utf16.units b
  return String.intercalate "," sorted

def token (digest : ByteArray) : String :=
  ((((Binary.base64 digest).replace "+" "-").replace "/" "_").dropEndWhile (· == '=')).toString

def storageKey (g : View) (n : Node) (digest : ByteArray) : String :=
  identifier g n ++ "-" ++ token digest ++
    (if g.opts.patches.byLocation.contains n.location then "+patch" else "")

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
