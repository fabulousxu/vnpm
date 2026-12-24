import Vnpm.Graph.Tree
import Vnpm.Data.Collate
import Vnpm.Archive.PackageOrder

namespace Vnpm.Graph.Listing

structure Options where
  args : List String := []
  all : Bool := false
  depth : Option Int := none
  omitted : List String := []
  links : Bool := false
  linked : Bool := false
  workspaces : Bool := true
  selected : List String := []
  includeRoot : Bool := false
  ranks : Option (Map Archive.PackageOrder.Rank) := none
  deriving Repr

def Options.expands (opts : Options) (depth : Nat) : Bool :=
  match opts.depth with
  | some k => depth ≤ k
  | none => opts.all || !opts.args.isEmpty || depth == 0

def Options.includes (opts : Options) (depth : Nat) (e : Edge) (dest : Option Node) : Bool := Id.run do
  if e.src.isEmpty then
    let ws := dest.any (·.workspace)
    if !opts.workspaces && ws then return false
    if !opts.selected.isEmpty then
      if ws then
        if !dest.any (fun n => opts.selected.contains n.target) then return false
      else if !opts.includeRoot || dest.isNone then return false
  if depth == 0 then
    if opts.links && !dest.any (·.isLink) then return false
    if opts.omitted.contains "dev" && e.kind == .dev then return false
    if opts.omitted.contains "peer" && e.kind.isPeer then return false
    if opts.omitted.contains "optional" && e.kind.isOptional then return false
  return !(opts.linked && depth > 0 && e.kind == .dev)

def satisfies (tree : Tree) (n : Node) (arg : String) : Except Error Bool := do
  let ctx : Package.Spec.Context := ⟨tree.opts.root, tree.opts.home⟩
  let spec ← (Package.Spec.parse ctx arg).mapError fun e => ⟨e.code, e.message⟩
  let dep : Dependency := {name := spec.request.name.getD n.name, spec := spec.request.rawSpec}
  return (dep.validate {ctx} n.candidate).valid

structure Item where
  name : String
  pkgid : String
  node : Option Node := none
  parent : Option Nat := none
  depth : Nat := 0
  deduped : Bool := false
  included : Bool := false
  missingBy : Option String := none
  required : Option String := none
  optional : Bool := false
  invalid : String := ""
  extraneous : Bool := false
  overridden : Option Bool := none
  deriving Repr

def Item.problems (item : Item) : List String := Id.run do
  if let some src := item.missingBy then
    if !item.optional then return ["missing: " ++ item.pkgid ++ ", required by " ++ src]
  let some n := item.node | return []
  let name := item.pkgid ++ " " ++ n.path
  return (if item.invalid.isEmpty then [] else ["invalid: " ++ name]) ++
    (if item.extraneous then ["extraneous: " ++ name] else [])

def Item.expand? (item : Item) (opts : Options) : Option (Node × Nat) :=
  match item.node with
  | none => none
  | some node =>
    let depth := if node.workspace then 0 else item.depth
    if !item.deduped && opts.expands depth then some (node, depth) else none

def overridden (_tree : Tree) (n : Node) : Bool := n.overridden

def present (tree : Tree) (n : Node) : Item :=
  { name := n.name, pkgid := n.pkgid, node := some n
    extraneous := !tree.opts.global && (tree.flagsAt n.location).extraneous
    overridden := if n.isRoot then none else some (overridden tree n) }

def required (e : Edge) : String := if e.spec.isEmpty then "*" else e.spec

def missing (tree : Tree) (e : Edge) : Item :=
  let src := (tree.node? e.src).map Node.pkgid |>.getD ""
  { name := e.name, pkgid := e.name ++ "@" ++ e.spec, missingBy := some src
    required := some (required e), optional := e.kind.isOptional }

open Archive.PackageOrder (Rank indices? decode reorder)

/-- Use one rank for a package ID at every occurrence, including missing
    requests. Collation can order a missing ID against an installed child. -/
def orderInputs (tree : Tree) : List String :=
  tree.all.flatMap fun n =>
    n.pkgid :: (tree.edgesOut n.target).filterMap fun e =>
      if (e.dest.bind tree.node?).isNone then some (missing tree e).pkgid else none

def rankTable (names : List String) (reply : Json) : Option (Map Rank) := do
  let .arr rows := reply | none
  guard (rows.length == names.length)
  let ranks ← rows.mapM fun row => (indices? row).bind (decode .workspace names.length)
  return Std.HashMap.ofList (names.zip ranks)

def childrenInOrder (priority : Option (Map Rank)) (items : List Item) : Option (List Item) := do
  match priority with
  | none => return Collate.sortBy items (·.pkgid)
  | some table =>
    let ranks ← items.mapM fun child => table[child.pkgid]?
    reorder items ranks

def explanation (e : Edge) :=
  Json.quote (required e) ++ " from " ++ if e.src.isEmpty then "the root project" else e.src

structure State where
  pending : Array Item
  seen : Std.HashSet String
  missingSeen : Bool := false
  invalid : Map String := {}
  items : Array Item := #[]
  problems : List String := []

def State.add (state : State) (tree : Tree) (opts : Options)
    (parent depth : Nat) (child : Item) : Except Error State := do
  let included ← if opts.args.isEmpty then pure true else
    match child.node with
    | none => pure false
    | some n => opts.args.anyM (satisfies tree n)
  let item := {child with parent := some parent, depth := depth + 1, included}
  if let some n := child.node then
    let loc := n.location
    let prior := state.seen.contains loc
    let item := if prior then
        { item with deduped := true, extraneous := false, overridden := none
                    invalid := state.invalid[loc]?.getD "" }
      else item
    return {state with pending := state.pending.push item, seen := state.seen.insert loc}
  -- Upstream's seenNodes uses an undefined key for all missing items.
  let item := if state.missingSeen then {item with required := none} else item
  return {state with pending := state.pending.push item, missingSeen := true}

def extras (tree : Tree) : Map (List Node) :=
  tree.all.foldl (fun acc n =>
    match n.parent with
    | none => acc
    | some loc =>
      if (tree.flagsAt n.location).extraneous then acc.alter loc (fun xs => some (n :: xs.getD []))
      else acc) {}

def State.expand (state : State) (tree : Tree) (extra : Map (List Node)) (opts : Options)
    (idx : Nat) (item : Item) : Except Error State := do
  let some (n, depth) := item.expand? opts | return state
  let mut invalid := state.invalid
  let mut seen : Std.HashSet String := {}
  let mut children := #[]
  for e in tree.edgesOut n.target do
    let dest := e.dest.bind tree.node?
    if !opts.workspaces && e.src.isEmpty && dest.isNone then
      throw ⟨"", "Cannot read properties of null (reading 'isWorkspace')"⟩
    if !opts.includes depth e dest then continue
    match dest with
    | none => children := children.push (missing tree e)
    | some child =>
      seen := seen.insert child.location
      if e.problem == some .invalid then
        let text := explanation e
        invalid := invalid.alter child.location fun old =>
          some ((old.map (· ++ ", ")).getD "" ++ text)
      children := children.push (present tree child)
  for child in extra[n.location]?.getD [] do
    if !seen.contains child.location then children := children.push (present tree child)
  let some sorted := childrenInOrder opts.ranks children.toList |
    throw ⟨"", "Incomplete listing ranks"⟩
  sorted.foldlM (fun s c => State.add s tree opts idx depth c) {state with invalid}

def State.visit (state : State) (tree : Tree) (extra : Map (List Node)) (opts : Options)
    (idx : Nat) (item : Item) : Except Error State :=
  let item := if item.deduped then item else match item.node with
    | some n => {item with invalid := state.invalid[n.location]?.getD ""}
    | none => item
  let problems := if item.included then item.problems.reverse ++ state.problems else state.problems
  let state := { state with items := state.items.push item, problems }
  state.expand tree extra opts idx item

def collect (tree : Tree) (opts : Options) : Except Error State := do
  let some root := tree.node? "" | throw ⟨"", "missing graph root"⟩
  let extra := extras tree
  let initial := { present tree root with included := opts.args.isEmpty }
  let mut state : State := { pending := #[initial], seen := .ofList [""] }
  -- Each concrete installation slot expands at most once. Each expansion
  -- contributes at most one item per target edge plus physical extras.
  let budget := tree.all.foldl (fun n node => n + (tree.edgesOut node.target).length + 1) 1
  for i in [:budget] do
    let some item := state.pending[i]? | break
    state ← state.visit tree extra opts i item
  if state.items.size != state.pending.size then throw ⟨"", "listing traversal limit exceeded"⟩
  return {state with problems := state.problems.reverse.eraseDups}

end Vnpm.Graph.Listing
