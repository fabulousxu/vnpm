import Vnpm.Graph.Dependency
import Vnpm.Lockfile.Load
import Vnpm.SemVer.StrictRange
import Vnpm.Data.JsonEq

namespace Vnpm.Graph.OverrideSet

open Package

abbrev Error := Lockfile.Error
/-- Keys are stored nearest first. [] is the root context. -/
abbrev Path := List String

local instance : DecidableEq Json := Json.decideEq

structure Rule where
  parent : Path
  key : String
  name : String
  selector : String
  value : Json
  deriving Repr, DecidableEq

def Rule.path (r : Rule) := r.key :: r.parent

structure Table where
  ctx : Spec.Context
  rules : List Rule
  deriving Repr

/-- Object.keys guards loading the table. A string table itself has
    only the "." selector after construction. Arrays use numeric keys. -/
def hasKeys : Json → Bool
  | .arr xs => !xs.isEmpty
  | .obj xs => !xs.isEmpty
  | .str s => !s.isEmpty
  | _ => false

def entries : Json → Json.Fields
  | .arr xs => Update.entries (.arr xs)
  | j => j.fields

theorem entry_smaller (j : Json) (key : String) (v : Json) (member : (key, v) ∈ entries j) :
    sizeOf v < sizeOf j := by
  cases j <;> simp [entries, Json.fields, Update.entries] at member
  · rename_i xs
    obtain ⟨item, i, found, _, rfl⟩ := member
    obtain ⟨_, _, atIndex⟩ := List.mem_zipIdx found
    have present : item ∈ xs := by rw [atIndex]; exact List.getElem_mem _
    have lt := List.sizeOf_lt_of_mem present
    simp only [Json.arr.sizeOf_spec]
    omega
  · have lt := List.sizeOf_lt_of_mem member
    simp at lt ⊢
    omega

/-- OverrideSet coerces only the empty string to a wildcard. A truthy
    non-string must survive until a matching edge reads its spec. -/
def selectedValue (selector : String) (input : Json) : Json :=
  let raw := if input.string?.isSome then input else input.get "."
  if raw = .str "" then .str "*"
  else if Update.truthy raw then raw else .str selector

def make (ctx : Spec.Context) (parent : Path) (key : String) (value : Json) :
    Except Error Rule := do
  if value == .null then throw ⟨"", "Cannot read properties of null (reading '.')"⟩
  let parsed ← (Spec.parse ctx key).mapError fun e => ⟨e.code, e.message⟩
  let some name := parsed.request.name | throw ⟨"", "Override without name: " ++ key⟩
  let selector := {parsed.request with name := none}.asString parsed.save? parsed.fetch?
  return {parent, key, name, selector, value := selectedValue selector value}

def collect (ctx : Spec.Context) (parent : Path) (j : Json) : Except Error (List Rule) := do
  let groups ← (entries j).attach.mapM fun ⟨(key, value), _⟩ => do
    if key == "." then return []
    let r ← make ctx parent key value
    return r :: (← collect ctx r.path value)
  return groups.flatten
termination_by sizeOf j
decreasing_by exact entry_smaller _ _ _ (by assumption)

def compile (ctx : Spec.Context) (j : Json) : Except Error Table :=
  return ⟨ctx, ← collect ctx [] j⟩

def Table.get? (t : Table) (path : Path) : Option Rule :=
  t.rules.find? (fun r => r.path == path)

def ancestry : Path → List Path
  | [] => [[]]
  | key :: parent => (key :: parent) :: ancestry parent

/-- Probe and insertion keys agree for the package graph. The live
    Arborist map can observe a different key on the second getter read. -/
def nearest {α β : Type} [BEq β] [Hashable β] (probe write : α → β)
    (seen : Std.HashSet β) : List α → List α
  | [] => []
  | x :: xs =>
    if seen.contains (probe x) then nearest probe write seen xs
    else x :: nearest probe write (seen.insert (write x)) xs

def Table.visible (t : Table) (path : Path) : List Rule :=
  let candidates := (ancestry path).flatMap fun p =>
    t.rules.filter (·.parent == p) ++ (t.get? p).toList
  -- The closest occurrence of each full key wins, preserving declaration order.
  nearest Rule.key Rule.key {} candidates

def matchesVersion (version spec : String) : Bool :=
  (SemVer.Range.parse spec).any (·.satisfies version)

def Table.nodeRule (t : Table) (path : Path) (name version : String) : Option Rule :=
  (t.visible path).find? fun r =>
    r.name == name && (matchesVersion version r.selector || r.value.string?.any (matchesVersion version))

def overlaps (requested selector : String) : Except Error Bool :=
  (SemVer.Range.checkedIntersection requested selector).mapError fun token =>
    ⟨"", "Invalid comparator: " ++ token⟩

def Rule.accepts (r : Rule) (ctx : Spec.Context) (name spec : String) : Except Error Bool := do
  if r.name != name then return false
  if r.selector == "*" then return true
  -- getEdgeRule parses a whole name@spec. With a colon after a dotted
  -- host this can be a Git shorthand even when spec alone looks local.
  let p ← (Spec.parse ctx (name ++ "@" ++ spec)).mapError fun e => ⟨e.code, e.message⟩
  match p.source with
  | .git g =>
    let some range := g.attrs.range | return false
    -- npm-package-arg preserves an explicit empty "#semver:". A falsy
    -- gitRange fails before semver can interpret it as a wildcard.
    if range.isEmpty then return false
    overlaps range r.selector
  | .registry c | .alias _ c =>
    if c.type == "tag" then return true
    let some (req, _) := p.registryTarget? | throw ⟨"", "missing registry target"⟩
    overlaps (SemVer.trim req.rawSpec) r.selector
  | _ => return true

def Table.edgeRule (t : Table) (path : Path) (d : Dependency) : Except Error Path := do
  -- An already overridden edge may have an explicit empty original.
  let requested := if d.rawSpec.isEmpty then d.spec else d.rawSpec
  for r in t.visible path do
    if ← r.accepts t.ctx d.name requested then return r.path
  return path

def ordinary? (ctx : Spec.Context) (r : Rule) : Option SemVer.Range := do
  let value ← r.value.string?
  guard (!value.startsWith "$")
  let p ← (Spec.resolve ctx r.name value).toOption
  let .registry c := p.source | none
  guard (c.type != "tag")
  SemVer.Range.parse (SemVer.trim p.request.rawSpec)

def disjoint (ctx : Spec.Context) (a b : Rule) : Bool :=
  match ordinary? ctx a, ordinary? ctx b with
  | some x, some y => !x.intersects y
  | _, _ => false

def Table.conflictingRules (t : Table) (a b : Path) : Bool :=
  let right := t.visible b
  (t.visible a).any fun r =>
    (right.find? (·.key == r.key)).any fun s => r.path != s.path && disjoint t.ctx r s

def related (a b : Path) := (ancestry a).contains b || (ancestry b).contains a

def Table.conflict (t : Table) (a b : Path) : Bool :=
  !related a b && t.conflictingRules a b

def common (a b : Path) : Path :=
  ((ancestry b).find? (fun p => (ancestry a).contains p)).getD []

/-- More specific contexts dominate their ancestors. Compatible siblings
    share a common ancestor. A semantic conflict cannot be merged. -/
inductive Selection where
  | first | second | incompatible | ancestor
  deriving Repr, DecidableEq

def select (withinSecond withinFirst : Bool) (conflicts : Unit → Bool) : Selection :=
  if withinSecond then .second
  else if withinFirst then .first
  else if conflicts () then .incompatible
  else .ancestor

def Table.specific (t : Table) (a b : Path) : Option Path :=
  match select ((ancestry b).contains a) ((ancestry a).contains b) (fun _ => t.conflictingRules a b) with
  | .second => some b
  | .first => some a
  | .incompatible => none
  | .ancestor => some (common a b)

end Vnpm.Graph.OverrideSet
