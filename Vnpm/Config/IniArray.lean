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

def arrayLength? : Json → Option Nat
  | .null | .bool false => some 0
  | .bool true => some 1
  | .str raw => do
    let .number n ← Numeric.parse? raw | none
    n.render.toNat?
  | .num n => n.render.toNat?
  | _ => none

def setProperty (s : Sparse) (path : List String) (xs : List Json) (key : String) (value : Json) :
    List Json × Sparse :=
  if key == "length" then
    match arrayLength? value with
    | some n => resize s path xs n
    | none => (xs, { s with error := some "Invalid array length" })
  else match Json.index? key with
    | some i => setIndex s path xs i value
    | none => (xs, s)

def getProperty? (s : Sparse) (path : List String) (xs : List Json) (key : String) : Option Json := do
  let i ← Json.index? key
  guard (!s.missing path i)
  xs[i]?

/-- During the dotted-name pass, prefix components may refer to arrays.
    Ordinary named properties on an array are not enumerated by either
    JSON.stringify or ini.stringify. -/
def insertAt (s : Sparse) (path : List String) (current value : Json) :
    List String → Json × Sparse
  | [] => (value,s)
  | key :: rest =>
    match current with
    | .arr xs =>
      let old := (getProperty? s path xs key).getD (.obj [])
      let (child, next) := insertAt s (key :: path) old value rest
      let (ys, result) := setProperty next path xs key child
      (.arr ys, result)
    | _ =>
      let old := (current.get? key).getD (.obj [])
      let (child, next) := insertAt s (key :: path) old value rest
      (Json.object (Json.put key child current.fields), next)

end Vnpm.Config.Ini
