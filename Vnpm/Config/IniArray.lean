import Vnpm.Config.Numeric

namespace Vnpm.Config.Ini

/-- JSON prints a hole as null, while ini writes the literal "undefined".
    Track intervals [start,stop) separately from the JSON tree. Paths are
    reversed, so a descent only needs a cons. -/
structure Gap where
  path : List String
  start : Nat
  stop : Nat
  deriving Repr, BEq

def Gap.contains (g : Gap) (path : List String) (i : Nat) : Bool :=
  g.path == path && g.start <= i && i < g.stop

def Gap.fill (path : List String) (i : Nat) (g : Gap) : List Gap :=
  if !g.contains path i then [g]
  else
    (if g.start < i then [{g with stop := i}] else []) ++
    (if i+1 < g.stop then [{g with start := i+1}] else [])

structure Sparse where
  gaps : List Gap := []
  expanded : Nat := 0
  error : Option String := none
  deriving Repr, BEq

def Sparse.missing (s : Sparse) (path : List String) (i : Nat) : Bool :=
  s.gaps.any (Gap.contains · path i)

def Sparse.fill (s : Sparse) (path : List String) (i : Nat) : Sparse :=
  { s with gaps := s.gaps.flatMap (Gap.fill path i) }

/-- Limit the extra allocation caused by indices, independently of how
    many elements were present in the file. A rejected expansion aborts
    configuration loading before a command can make any changes. -/
def maxExpansion := 100000

def Sparse.grow (s : Sparse) (path : List String) (start stop : Nat) : Sparse :=
  if stop ≤ start then s
  else if s.expanded + (stop - start) > maxExpansion then
    { s with error := some "npmrc array expansion exceeds the supported size" }
  else { s with expanded := s.expanded + (stop - start), gaps := ⟨path,start,stop⟩ :: s.gaps }

def resize (s : Sparse) (path : List String) (xs : List Json) (n : Nat) : List Json × Sparse :=
  if n < xs.length then
    let gaps := s.gaps.filterMap fun g =>
      if g.path != path then some g
      else if g.start < n then some {g with stop := min g.stop n} else none
    (xs.take n, {s with gaps})
  else
    let next := s.grow path xs.length n
    if next.error.isSome then (xs, next)
    else (xs ++ List.replicate (n - xs.length) .null, next)

def setIndex (s : Sparse) (path : List String) (xs : List Json) (i : Nat) (value : Json) :
    List Json × Sparse :=
  if i < xs.length then (xs.set i value, s.fill path i)
  else
    let (padded, next) := resize s path xs i
    if next.error.isSome then (xs,next) else (padded ++ [value], next)

/-- The length setter converts arrays through join before numeric coercion.
    Apply the JS range check before the separate allocation limit. -/
def lengthNumber? : Json → Option Nat
  | .null | .bool false => some 0
  | .bool true => some 1
  | .num n => n.render.toNat?
  | v => do
    let .number n ← Numeric.parse? (Inspect.asString v) | none
    n.render.toNat?

def arrayLength? (value : Json) : Option Nat := do
  let n ← lengthNumber? value
  guard (n < 2^32)
  return n

def setProperty (s : Sparse) (path : List String) (xs : List Json) (key : String) (value : Json)
    (sectionObject := false) : List Json × Sparse :=
  if key == "length" then
    if sectionObject || badStringInput value then
      (xs, {s with error := some "Cannot convert object to primitive value"})
    else match arrayLength? value with
    | some n => resize s path xs n
    | none => (xs, { s with error := some "Invalid array length" })
  else match Json.index? key with
    | some i => setIndex s path xs i value
    | none => (xs, s)

def getProperty? (s : Sparse) (path : List String) (xs : List Json) (key : String) : Option Json := do
  let i ← Json.index? key
  guard (!s.missing path i)
  xs[i]?

/-- Under ini's typeof test, an explicit null remains a parent. Setting
    its last property and looking for another child fail differently. -/
def nullParentError (key : String) (rest : List String) : String :=
  if rest.isEmpty then s!"Cannot set properties of null (setting '{key}')"
  else "Cannot convert undefined or null to object"

/-- During the dotted-name pass, prefix components may refer to arrays.
    Ordinary named properties on an array are not enumerated by either
    JSON.stringify or ini.stringify. -/
def insertAt (s : Sparse) (path : List String) (current value : Json) (keys : List String)
    (sectionLeaf := false) : Json × Sparse :=
  match keys with
  | [] => (value,s)
  | key :: rest =>
    if s.error.isSome then (current, s) else
    match current with
    | .null => (.null, {s with error := some (nullParentError key rest)})
    | .arr xs =>
      let old := (getProperty? s path xs key).getD (.obj [])
      let (child, next) := insertAt s (key :: path) old value rest sectionLeaf
      if next.error.isSome then (current, next) else
      let (ys, result) := setProperty next path xs key child (sectionLeaf || !rest.isEmpty)
      (.arr ys, result)
    | _ =>
      let old := (current.get? key).getD (.obj [])
      let (child, next) := insertAt s (key :: path) old value rest sectionLeaf
      if next.error.isSome then (current, next) else
      (Json.object (Json.put key child current.fields), next)

end Vnpm.Config.Ini
