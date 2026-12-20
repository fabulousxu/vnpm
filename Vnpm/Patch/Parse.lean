import Vnpm.Archive.Tar
import Vnpm.SemVer.Version

namespace Vnpm.Patch

structure Hunk where
  start : Nat
  rows : Array String
  deriving Repr, BEq, Inhabited

structure File where
  prior : String := ""
  next : String := ""
  hunks : Array Hunk := #[]
  deriving Repr, BEq, Inhabited

def heading (s key : String) : Bool :=
  s.startsWith key && ((s.drop key.length).toString.toList.head?).any SemVer.whitespace

def header (line : String) (f : File) : Option File := do
  let old := heading line "---"
  guard (old || heading line "+++")
  let name := ((SemVer.trim (line.drop 3).toString).splitOn "\t").headD ""
  let name := name.replace "\\\\" "\\"
  let name := if name.startsWith "\"" && name.endsWith "\"" then
    ((name.drop 1).dropEnd 1).toString else name
  return if old then {f with prior := name} else {f with next := name}

def count (s : String) : Option (Nat × Nat) := do
  match s.splitOn "," with
  | [start] => return (← start.toNat?, 1)
  | [start, length] => return (← start.toNat?, ← length.toNat?)
  | _ => none

def range (text : String) : Option (Nat × Nat × Nat) := do
  let some body := text.dropPrefix? "@@ -" | none
  let first := (body.toString.splitOn " @@").headD ""
  guard (first != body.toString)
  let [left, right] := first.splitOn " +" | none
  let (start, before) ← count left
  let (_, after) ← count right
  return (if before == 0 then start else start-1, before, after)

def hunk (lines : Array String) (i : Nat) : Except String (Hunk × Nat) := do
  let some (start,before,after) := range lines[i]! | throw s!"Invalid hunk header at line {i+1}"
  let mut removed := 0
  let mut added := 0
  let mut rows := #[]
  let mut endAt := i+1
  for j in [i+1:lines.size] do
    let line := lines[j]!
    if removed >= before && added >= after && !line.startsWith "\\" then break
    if line.startsWith "+" then added := added+1
    else if line.startsWith "-" then removed := removed+1
    else if line.startsWith " " || (line.isEmpty && j+1 < lines.size) then
      added := added+1
      removed := removed+1
    else if !line.startsWith "\\" then
      throw s!"Hunk at line {i+1} contained invalid line {line}"
    rows := rows.push line
    endAt := j+1
  if added != after && !(added == 0 && after == 1) then
    throw s!"Added line count did not match for hunk at line {i+1}"
  if removed != before && !(removed == 0 && before == 1) then
    throw s!"Removed line count did not match for hunk at line {i+1}"
  return (⟨start,rows⟩,endAt)

/-- Parse headers and hunks before any file operation. The outer loop
    consumes a header/metadata line or a whole hunk on each iteration. -/
def parse (text : String) : Except String (Array File) := do
  let lines := (text.splitOn "\n").toArray
  let mut i := 0
  let mut out := #[]
  let mut current : Option File := none
  for _ in [:lines.size] do
    if i == lines.size then break
    let line := lines[i]!
    if (header line {}).isSome || (current.isNone && heading line "@@") then
      if let some f := current then out := out.push f
      let mut file := File.mk "" "" #[]
      for _ in [:2] do
        let some next := lines[i]? >>= (header · file) | break
        file := next
        i := i+1
      current := some file
      if i == lines.size || !(lines[i]!.startsWith "@@") then continue
    if let some f := current then
      if lines[i]!.startsWith "@@" then
        let (h, stop) ← hunk lines i
        current := some {f with hunks := f.hunks.push h}
        i := stop
        continue
      if heading line "Index:" || heading line "diff" || line.startsWith (String.ofList (List.replicate 67 '=')) then
        out := out.push f
        current := none
      else if !line.isEmpty then throw s!"Unknown line {i+1} {Json.quote line}"
    i := i+1
  if i != lines.size then throw "Incomplete patch"
  if let some f := current then out := out.push f
  return out

def devNull (path : String) :=
  path.isEmpty || path == "/dev/null" || path == ".dev/null" || path.endsWith "/.dev/null"

inductive Kind where
  | create | modify | delete
  deriving Repr, DecidableEq

structure Target where
  kind : Kind
  label : String
  path : Archive.Path
  deriving Repr

def label (f : File) : String :=
  let raw := if devNull f.next then f.prior else f.next
  if raw.startsWith "a/" || raw.startsWith "b/" then (raw.drop 2).toString else raw

def target (f : File) : Except String (Option Target) := do
  let add := devNull f.prior
  let remove := devNull f.next
  if add && remove && f.hunks.isEmpty then return none
  let mode := if remove then Kind.delete else if add then Kind.create else Kind.modify
  let name := label f
  let parts := name.splitOn "/"
  if h : Archive.safePath parts then
    if !name.startsWith ".." && !(parts.any (·.toLower == ".git")) then return some ⟨mode,name,⟨parts,h⟩⟩
  throw ("patch path escapes the package directory: " ++ name)

end Vnpm.Patch
