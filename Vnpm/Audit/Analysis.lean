import Vnpm.Audit.Bulk
import Vnpm.Audit.Remedy

namespace Vnpm.Audit

open Graph Registry

structure Evidence where
  name : String
  pack : Json
  versions : List String
  reasons : List Advisory := []
  nodes : List Node := []
  tops : List String := []
  fix : Fix := .normal
  blocked : Option Json := none
  via : List String := []
  effects : List String := []

namespace Evidence

def range (e : Evidence) := String.intercalate " || " (e.reasons.map Advisory.range)

def severity (e : Evidence) := e.reasons.foldl (fun s a => s.highest a.severity) Severity.info

def relevant (nodes : List Node) (a : Advisory) := nodes.any (fun n => a.test n.version)

def trim (e : Evidence) := {e with reasons := e.reasons.filter (relevant e.nodes)}

def causeKey (j : Json) :=
  if let .str s := j then s else
    let src := j.get "source"
    if Package.Update.truthy src then src.string?.getD src.render else "[object Object]"

def isDirect (t : Tree) (n : Node) : Bool :=
  (t.edgesIn n.location).any fun edge => (t.node? edge.src).any (fun p => p.isRoot || p.workspace)

def finding (t : Tree) (e : Evidence) : Finding :=
  { name := e.name, severity := e.severity, direct := e.nodes.any (isDirect t)
    via := Collate.sortBy (e.reasons.map Advisory.via) causeKey
    effects := Collate.sortBy e.effects id, range := Ranges.simplify e.versions e.range
    nodes := Collate.sortBy (e.nodes.map Node.location) id, fix := e.fix, blocked := e.blocked }

def top (e : Evidence) (opts : Pick.Options) (edge : Edge) :=
  let (fix,blocked) := Remedy.choose opts e.pack e.versions edge.spec e.range
  if fix == Fix.normal then {e with fix,blocked}
  else {e with fix,tops := edge.src :: e.tops}

def affected (e : Evidence) (a : Advisory) (n : Node) : Bool :=
  a.test n.version && !e.nodes.any (·.location == n.location)

end Evidence

structure Parent where
  node : Node
  spec : String

structure Analysis where
  entries : Map Evidence := {}
  order : Array String := #[]
  seen : Std.HashSet (String × Option String) := {}

namespace Analysis

def put (s : Analysis) (e : Evidence) :=
  let fresh := !s.entries.contains e.name
  {s with entries := s.entries.insert e.name e,order := if fresh then s.order.push e.name else s.order}

def items (s : Analysis) := s.order.toList.filterMap (s.entries[·]?)

/-- Every node is expanded at most once. Different advisories with the
    same range are still retained as distinct explanations. -/
def scan (s : Analysis) (tree : Tree) (groups : Bulk.Groups) (opts : Pick.Options)
    (a : Advisory) (pack : Json) : Analysis × Array Parent := Id.run do
  let key := (a.name,a.range?)
  let existing := s.entries[a.name]?.getD {name := a.name,pack,versions := a.versions}
  let mut e := {existing with reasons := existing.reasons ++ [a]}
  let mut next := #[]
  if !s.seen.contains key then
    for n in groups[a.name]?.getD [] do
      if !e.affected a n then continue
      e := {e with nodes := n :: e.nodes}
      for edge in tree.edgesIn n.location do
        let some p := tree.node? edge.src | continue
        if p.isTop && !e.tops.contains p.location then
          e := e.top opts edge
        else next := next.push {node := p,spec := edge.spec}
  let state := {s with seen := s.seen.insert key}
  return (if e.nodes.isEmpty then state else state.put e.trim,next)

def insertOnce (xs : List String) (x : String) := if xs.contains x then xs else xs ++ [x]

def link (s : Analysis) (name dep : String) : Analysis := Id.run do
  let some parent := s.entries[name]? | return s
  let some child := s.entries[dep]? | return s
  if name == dep then return s
  let s := s.put {parent with via := insertOnce parent.via dep}
  return s.put {child with effects := insertOnce child.effects name}

/-- All traversals below carry a single proposed fix. Once a node accepts
    that value it will never accept it again during this traversal. -/
def cascade (fix : Fix) : Nat → Analysis → List String → Analysis
  | 0, s, _ => s
  | _+1, s, [] => s
  | n+1, s, names => Id.run do
    let mut out := s
    let mut next := #[]
    for name in names do
      let some e := out.entries[name]? | continue
      if Remedy.replace fix e.fix then
        out := out.put {e with fix}
        next := next ++ e.via.toArray
    return cascade fix n out next.toList

def connect (s : Analysis) : Analysis := Id.run do
  let mut out := s
  for e in s.items do
    for a in e.reasons do
      if !a.indirect then continue
      out := out.link e.name a.dependency
      let some current := out.entries[e.name]? | continue
      out := cascade current.fix s.order.size out current.via
  return out

def report (t : Tree) (s : Analysis) := Report.fromTree t (s.items.map (Evidence.finding t))

def vulnerable (s : Analysis) (n : Node) : Bool :=
  s.entries[n.packageName]?.any fun e =>
    e.nodes.any (fun old => old.location == n.location && old.version == n.version) ||
      (!n.version.isEmpty && e.reasons.any (fun a => a.test n.version))

end Analysis

end Vnpm.Audit
