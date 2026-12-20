import Vnpm.Resolver.Patches
import Vnpm.Data.Object
import Vnpm.Archive.Tar

namespace Vnpm.Patch.Catalog

open Graph Package Resolver.Patches Config

structure Counts where
  nodes : Graph.Map Nat := {}
  ambiguous : Locations := {}

/-- Count only the winning selector. Conflicts are local to the ranges
    matching an installed version, so unrelated keys stay reportable. -/
def count (rules : List Selector) (nodes : List Node) : Counts := Id.run do
  let mut state : Counts := {}
  for n in nodes do
    if n.isRoot || n.isLink || n.version.isEmpty then continue
    match choose rules n.name n.version with
    | .ok none => continue
    | .ok (some s) =>
      state := {state with nodes := state.nodes.insert s.key (state.nodes.getD s.key 0 + 1)}
    | .error _ =>
      for s in rules do
        if s.name != n.name then continue
        let some raw := s.spec | continue
        if (SemVer.valid raw).isNone && (SemVer.Range.parse raw).any (·.satisfies n.version) then
          state := {state with ambiguous := state.ambiguous.insert s.key}
  return state

def listing (rules : List Selector) (nodes : List Node) : String :=
  let c := count rules nodes
  String.join (rules.map fun s =>
    let num := c.nodes.getD s.key 0
    let label := if c.ambiguous.contains s.key then "error: ambiguous selectors"
      else toString num ++ (if num == 1 then " node" else " nodes")
    Inspect.asString s.path ++ "\t" ++ s.key ++ "\t(" ++ label ++ ")\n")

def requested (spec : Spec.Result) : Option String :=
  if ["", "*"].contains spec.request.rawSpec then none else spec.fetch?.filter (!·.isEmpty)

def selected (spec : Spec.Result) (s : Selector) : Bool :=
  spec.request.name == some s.name && (requested spec).all (fun v => s.spec == some v)

structure Change where
  removed : List Selector
  keep : List Selector

def remove (rules : List Selector) (spec : Spec.Result) : Change :=
  ⟨rules.filter (selected spec),rules.filter (!selected spec ·)⟩

def Change.orphaned (c : Change) : List Selector :=
  c.removed.filter fun s => c.keep.all (fun other => other.path.string? != s.path.string?)

def Change.report (c : Change) :=
  let noun := if c.removed.length == 1 then "patch" else "patches"
  "Removed " ++ noun ++ ": " ++ String.intercalate ", " (c.removed.map (·.key))

def replace (pkg : Json) (rules : List Selector) : Json :=
  if rules.isEmpty then pkg.erase "patchedDependencies"
  else pkg.set "patchedDependencies" (.obj (rules.map fun s => (s.key,s.path)))

def permitted (rel : String) : Bool :=
  !rel.startsWith ".." && Archive.safePath (rel.splitOn "/") &&
  !(rel.splitOn "/").any (fun part => [".git",".npmrc","node_modules"].contains part.toLower) &&
  !["package.json","package-lock.json","npm-shrinkwrap.json","yarn.lock"].contains rel.toLower

def relative (root path : String) : Option String := do
  let rel := Path.relative root (Path.absolute root path)
  if !permitted rel then none
  return rel

def deletions (root : String) (c : Change) : Except Graph.Error (List String) := do
  let mut files := #[]
  for s in c.orphaned do
    let some path := s.path.string? | throw ⟨"ERR_INVALID_ARG_TYPE","Expected a string patch path"⟩
    let some rel := relative root path |
      throw ⟨"EPATCHUNSAFE", "Refusing to delete patch outside the project root: " ++ path⟩
    -- Aliased spellings of a path must not orphan a still-referenced file.
    if c.keep.any (fun other => (other.path.string?.bind (relative root)) == some rel) then continue
    files := files.push rel
  return files.toList.eraseDups

end Vnpm.Patch.Catalog
