import Vnpm.Diff.Format
import Vnpm.Patch.Apply
import Std.Data.HashMap

namespace Vnpm.Patch.Create

abbrev Files := Std.HashMap String String

def marker := ".npm-patch-update.json"

def includePath (rel : String) :=
  rel != "package.json" && rel != marker &&
    !(rel.splitOn "/").dropLast.any (fun part => part == ".git" || part == "node_modules")

def paths (a b : Files) :=
  ((a.keys ++ b.keys).eraseDups.filter (fun key => includePath key && a[key]? != b[key]?)).mergeSort
    (fun x y => Utf16.units x <= Utf16.units y)

def render (name : String) (before after : Option String) : Except String String := do
  let old := if before.isNone then "/dev/null" else "a/" ++ name
  let next := if after.isNone then "/dev/null" else "b/" ++ name
  let header := "--- " ++ old ++ "\t\n+++ " ++ next ++ "\t\n"
  let edits ← Diff.script (Diff.lines (before.getD "")) (Diff.lines (after.getD ""))
  return header ++ Diff.hunks {context := 4} edits.toArray true

/-- Reparse the whole serialized patch, rather than just checking each
    edit before rendering. Reject ambiguous headers and lossy conversions. -/
def replay (a b : Files) (name : String) (f : File) : Bool := Id.run do
  let .ok (some t) := target f | return false
  let .ok next := update f t a[name]? | return false
  return t.path.text == name && next == b[name]?

def valid (a b : Files) (text : String) : Bool := Id.run do
  let .ok files := parse text | return false
  let keys := paths a b
  return keys.length == files.size && (keys.zip files.toList).all (fun (key,f) => replay a b key f)

structure Output (a b : Files) where
  diff : String
  verified : valid a b diff = true

def Output.manifestChanged {a b : Files} (_ : Output a b) := a["package.json"]? != b["package.json"]?

def serialize (a b : Files) : Except String String := do
  let mut diff := ""
  for path in paths a b do
    diff := diff ++ (← render path a[path]? b[path]?)
  return diff

def generate (a b : Files) : Except String (Output a b) := do
  let diff ← serialize a b
  if h : valid a b diff then return ⟨diff,h⟩
  throw "Generated patch could not replay the edited files exactly"

end Vnpm.Patch.Create
