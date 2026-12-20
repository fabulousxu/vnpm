import Vnpm.Patch.Selection

namespace Vnpm.Patch.Registration

open Config Package Resolver.Patches Selection

def filename (root patchesDir : String) (r : Release) : Except Graph.Error String := do
  let name := (patchesDir ++ "/" ++ r.key ++ ".patch").replace "\\" "/"
  let some rel := Catalog.relative root name |
    throw ⟨"EPATCHUNSAFE","patches-dir \"" ++ patchesDir ++ "\" resolves outside the project root."⟩
  return rel

def insert (rules : List Selector) (r : Release) (path : String) :=
  let next := selector r.key (.str path)
  if rules.any (·.key == r.key) then rules.map fun s => if s.key == r.key then next else s
  else rules ++ [next]

def markerFor (marker : Json) (r : Release) :=
  marker.get? "name" == some (.str r.name)

/-- A marker is editable by the caller. It cannot retire the newly
    written key, or an entry for a different package. -/
def retireOnCommit (marker : Json) (r : Release) (s : Selector) :=
  markerFor marker r && (marker.get "removeKey").string? == some s.key &&
    s.key != r.key && s.name == r.name

def split (rules : List Selector) (retire : Selector → Bool) : Catalog.Change :=
  ⟨rules.filter retire,rules.filter (!retire ·)⟩

def commit (rules : List Selector) (r : Release) (path : String) (marker : Json) :=
  split (insert rules r path) (retireOnCommit marker r)

def exact (s : Selector) := s.spec.any (fun raw => (SemVer.valid raw).isSome)

/-- If a virtual inventory is unavailable or overlapping ranges are
    ambiguous, the older range must remain registered. -/
def unused (rules : List Selector) (s : Selector) (versions : Option (List String)) :=
  exact s || versions.any fun all => all.all fun version =>
    match choose rules s.name version with
    | .error _ => false
    | .ok winner => !winner.any (·.key == s.key)

def rebase (rules : List Selector) (r : Release) (path : String) (s : Selector)
    (versions : Option (List String)) :=
  let next := insert rules r path
  let drop := s.key != r.key && unused next s versions
  split next (fun rule => drop && rule.key == s.key)

def marker (s : Selector) :=
  Json.obj [("name",.str s.name),("removeKey",if exact s then .str s.key else .null)]

end Vnpm.Patch.Registration
