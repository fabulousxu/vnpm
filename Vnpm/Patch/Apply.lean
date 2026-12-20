import Vnpm.Patch.Parse

namespace Vnpm.Patch

def marker (line : String) := line.startsWith "\\"

def continued (h : Hunk) (i : Nat) := h.rows[i+1]?.any marker

def endings (source : String) (hunks : Array Hunk) : Array Hunk := Id.run do
  let windows := source.contains "\r\n"
  if windows && !(source.replace "\r\n" "").contains '\n' &&
      hunks.all (fun h => h.rows.all (fun line => marker line || !line.endsWith "\r")) then
    return hunks.map fun h =>
      let rows := h.rows.mapIdx fun i line =>
        if marker line || continued h i || line.endsWith "\r" then line else line ++ "\r"
      {h with rows}
  if !windows && source.contains '\n' && hunks.any (fun h => h.rows.any (·.endsWith "\r")) &&
      hunks.all (fun h => (h.rows.mapIdx fun i line =>
        marker line || line.endsWith "\r" || continued h i).all id) then
    return hunks.map fun h => {h with rows := h.rows.map (fun line => (line.dropSuffix "\r").toString)}
  return hunks

def eof (source : Array String) (h : Hunk) : Option (Array String) := do
  let mut add := false
  let mut remove := false
  let mut prev := ""
  for line in h.rows do
    if marker line then
      if prev.startsWith "+" then remove := true
      if prev.startsWith "-" then add := true
    prev := line
  let present := source.back? == some ""
  if add then
    guard (!present)
    return if remove then source else source.push ""
  if remove then
    guard present
    return source.pop
  return source

structure Block where
  old : Array String := #[]
  new : Array String := #[]
  trailing : Nat := 0
  deriving Repr, Inhabited

def block (h : Hunk) : Block := Id.run do
  let mut b : Block := {}
  for row in h.rows do
    if marker row then continue
    let line := (row.drop 1).toString
    if row.startsWith "+" then b := {b with new := b.new.push line, trailing := 0}
    else if row.startsWith "-" then b := {b with old := b.old.push line, trailing := 0}
    else b := ⟨b.old.push line,b.new.push line,b.trailing+1⟩
  return b

def fits (source : Array String) (b : Block) (lo pos : Nat) : Bool :=
  lo ≤ pos && pos + b.old.size ≤ source.size &&
  (b.old.isEmpty || source[pos]? == b.old[0]?) &&
  source.extract pos (pos + b.old.size) == b.old

structure Hit (source : Array String) (b : Block) (lo : Nat) where
  pos : Nat
  matched : fits source b lo pos = true

def attempt (source : Array String) (b : Block) (lo pos : Nat) : Option (Hit source b lo) :=
  if ok : fits source b lo pos then some ⟨pos,ok⟩ else none

/-- Look outward from the adjusted header position, preferring positive
    offsets on ties. Clamping bounds the work even for huge line numbers. -/
def locate (source : Array String) (b : Block) (lo : Nat) (guess : Int) : Option (Hit source b lo) := do
  guard (lo + b.old.size ≤ source.size)
  let hi := source.size - b.old.size
  let start := min hi (max lo guess.toNat)
  for distance in [:max (hi-start) (start-lo) + 1] do
    if start + distance ≤ hi then
      if let some p := attempt source b lo (start+distance) then return p
    if distance != 0 && lo + distance ≤ start then
      if let some p := attempt source b lo (start-distance) then return p
  none

structure State where
  out : Array String := #[]
  lo : Nat := 0
  offset : Int := 0

/-- Keep trailing context available for the following hunk. It is matched
    against the source but not consumed until the next copy. -/
def commit (source : Array String) (b : Block) (s : State) (start : Nat)
    (hit : Hit source b s.lo) : State :=
  {out := s.out ++ source.extract s.lo hit.pos ++ b.new.extract 0 (b.new.size - b.trailing)
   lo := hit.pos + (b.old.size - b.trailing)
   offset := (hit.pos : Int) - start}

def run (source : Array String) (hunks : Array Hunk) : Option (Array String) := do
  let mut s : State := {}
  for h in hunks do
    let b := block h
    let hit ← locate source b s.lo (h.start + s.offset)
    s := commit source b s h.start hit
  return s.out ++ source.extract s.lo source.size

def apply (source : String) (file : File) : Option String := do
  let hunks := endings source file.hunks
  let some last := hunks.back? | return source
  let lines ← eof (source.splitOn "\n").toArray last
  let patched ← run lines hunks
  return String.intercalate "\n" patched.toList

def update (file : File) (target : Target) (prior : Option String) : Except String (Option String) := do
  let path := target.label
  let old ← match target.kind, prior with
    | .create, some _ => throw ("patch adds a file that already exists: " ++ path)
    | .create, none => pure ""
    | .delete, none => throw ("patch target to delete is missing: " ++ path)
    | .modify, none => throw ("patch target is missing: " ++ path)
    | _, some source => pure source
  let some result := apply old file | throw ("patch could not be applied to " ++ path)
  return if target.kind == .delete then none else some result

end Vnpm.Patch
