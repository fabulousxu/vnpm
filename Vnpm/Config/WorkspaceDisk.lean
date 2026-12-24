import Vnpm.Config.WorkspacePattern
import Vnpm.Data.Collate

namespace Vnpm.Workspaces.Pattern

/-- Glob's ignore list tests directories both with and without a slash
    and enables dot matching even when positive traversal does not. -/
def ignoresPart (name : String) : Part → Bool
  | .recursive => name != "." && name != ".."
  | .literal s => s == name
  | .tokens items => name != "." && name != ".." && !name.isEmpty &&
    Registry.NameSegment.matchesTokens items name
  | .group expr => name != "." && name != ".." &&
    (if name.isEmpty then nullable expr else ExtGlob.accepts expr name)

def ignoreStep (states : List State) (name : String) : List State :=
  (states.flatMap (advanceWith ignoresPart name)).eraseDups

def ignores (states : List State) (path : String) : Bool :=
  let ending := (split path).foldl ignoreStep states
  ending.contains [] || (ignoreStep ending "").contains []

def walk (s : String) : List State :=
  let rules := FilePattern.alternatives (s.replace "\\" "/")
  rules.map fun raw =>
    ((normalize raw).filter (fun name => name != "" && name != ".")).map parsePart

def acceptsDirectory (states : List State) : Bool :=
  states.contains [] || states.contains [.recursive]

def directory (initial : List State) (path : String) : Bool :=
  let parts := if path == "." then [] else split path
  acceptsDirectory (parts.foldl step initial)

/-- A head truncated by the filename is a prefix match. For the sections
    between globstars the caller already knows the full section fits. -/
def agrees : State → List String → Bool
  | [], _ | _, [] => true
  | part :: parts, name :: names => part.accepts name && agrees parts names

/-- After the first globstar a partial match can stop before finding a
    later literal. A hidden name blocks that search. Tabulate the outcome
    for each start position instead of retrying the same suffix. -/
def sectionRow (names : List String) (body : State) (needed : Nat)
    (later : Array Bool) : Array Bool := Id.run do
  let total := names.length
  let mut row := Array.replicate (total+1) true
  let mut answer := true
  for k in [:total+1] do
    let i := total-k
    if i + needed > total then continue
    let rest := names.drop i
    let matched := agrees body rest && later[i + body.length]?.getD false
    answer := matched || (answer && (rest.head?.all visible))
    row := row.set! i answer
  return row

def partialTail (names : List String) (tail : State) : Bool := Id.run do
  if names.all visible then return true
  if tail.isEmpty then return false
  let blocks := tail.splitOn .recursive
  let offsets := (blocks.map List.length).scanl (· + ·) 0
  let mut later := ((List.range (names.length+1)).map fun i =>
    decide (i < names.length) && (names.drop i).all visible).toArray
  for block in blocks.reverse, offset in offsets do
    later := sectionRow names block (offset + block.length) later
  return later[0]?.getD false

def prefixMatch (names : List String) (state : State) : Bool :=
  let head := state.takeWhile (· != .recursive)
  if !agrees head names then false
  else if head.length == state.length then names.length ≤ head.length
  else partialTail (names.drop head.length) (state.drop (head.length+1))

def orderStates (s : String) : List State :=
  if s.startsWith "#" || s.isEmpty then [] else compile (s.replace "\\" "/")

def orderedBy (states : List State) (path : String) : Bool :=
  states.any (prefixMatch (split path))

end Vnpm.Workspaces.Pattern
