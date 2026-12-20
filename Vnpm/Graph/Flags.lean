import Vnpm.Graph.Tree

namespace Vnpm.Graph.Flags

def initial : Flags := ⟨true, true, true, true, true⟩

def fromLock (data : Json) : Flags :=
  let value := fun k => Package.Update.truthy (data.get k)
  ⟨value "extraneous", value "dev", value "optional",
    value "devOptional" || value "dev" || value "optional", value "peer"⟩

/-- A node keeps a flag only if all known incoming paths allow it.
    An optional peer alone never makes an extraneous package required. -/
def through (src : Flags) (k : Kind) : Flags :=
  let dev := src.dev || k == .dev
  let optional := src.optional || k.isOptional
  { extraneous := src.extraneous || (k.isPeer && k.isOptional)
    dev, optional, devOptional := src.devOptional || dev || optional, peer := src.peer || k.isPeer }

def meet (prev limit : Flags) : Flags :=
  ⟨prev.extraneous && limit.extraneous,
   prev.dev && limit.dev, prev.optional && limit.optional,
   prev.devOptional && limit.devOptional, prev.peer && limit.peer⟩

def trim (f : Flags) : Flags :=
  { f with devOptional := f.devOptional && !f.dev && !f.optional }

structure Work where
  pending : List String
  seen : Std.HashSet String
  values : Map Flags

def Work.atLoc (w : Work) (loc : String) := w.values[loc]?.getD initial

def Work.limit (w : Work) (dest : String) (mask : Flags) (link := false) : Work :=
  let old := w.atLoc dest
  let next := old.meet mask
  if old != next || (link && !w.seen.contains dest) then
    { w with pending := dest :: w.pending, values := w.values.insert dest next }
  else w

def Work.parents (w : Work) (ancestors : List String) : Work := Id.run do
  let mut next := w
  for loc in ancestors do
    let parent := next.atLoc loc
    if !parent.extraneous then break
    next := { next with values := next.values.insert loc {parent with extraneous := false} }
  return next

def Work.visit (w : Work) (tree : Tree) (node : Node) : Work := Id.run do
  let src := w.atLoc node.location
  let mut next := { w with seen := w.seen.insert node.location }
  if !src.extraneous then next := next.parents node.search.tail
  if let some target := node.link then return next.limit target src true
  for edge in tree.edgesOut node.location do
    if let some dest := edge.dest then next := next.limit dest (src.through edge.kind)
  return next

def Work.walk (tree : Tree) (w : Work) : Nat → Except Error Work
  | 0 => if w.pending.isEmpty then .ok w else .error ⟨"", "dependency flag work limit exceeded"⟩
  | fuel + 1 => do
    let loc :: rest := w.pending | return w
    let some n := tree.node? loc | throw ⟨"", "unknown graph location: " ++ loc⟩
    let step := { w with pending := rest }
    walk tree (step.visit tree n) fuel

/-- Each change removes at least one of five bits. A link can also request a first
    visit without a bit change. It pushes just that target, which is popped next. -/
def fromStart (tree : Tree) (values : Map Flags) : Except Error Tree := do
  let start : Work := { pending := [""], seen := {}, values := values.insert "" {} }
  let final ← start.walk tree (1 + 6 * tree.nodes.size)
  let flags := final.values.map fun loc f =>
    if !loc.isEmpty && final.seen.contains loc then f.trim else f
  return {tree with flags}

def calculate (tree : Tree) : Except Error Tree :=
  fromStart tree (tree.nodes.map fun _ n => if n.dummy then {extraneous := true} else initial)

def restart (tree : Tree) : Except Error Tree :=
  fromStart tree (tree.flags.map fun _ f => { f with extraneous := true })

end Vnpm.Graph.Flags
