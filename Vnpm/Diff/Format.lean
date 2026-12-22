import Vnpm.Diff.Binary
import Vnpm.Diff.Edit

namespace Vnpm.Diff

structure Options where
  context : Int := 3
  ignoreSpace : Bool := false
  color : Bool := false
  nameOnly : Bool := false
  noPrefix : Bool := false
  srcPrefix : String := "a/"
  dstPrefix : String := "b/"
  tagPrefix : String := "v"

structure File where
  content : String
  mode : String
  /-- Opaque JS buffers carry a per-pair identity bit. No bytes are
      compared or decoded in the direct formatDiff interface. -/
  opaqueId : Option Bool
  deriving BEq, Repr, ReflBEq, LawfulBEq

structure Pair where
  name : String
  a : Option File
  b : Option File

/-- POSIX basename ignores trailing separators. The library uses the
    entire remainder of a dotfile instead of its final suffix. -/
def extension (name : String) : String :=
  let base := ((name.splitOn "/").reverse.find? (!·.isEmpty)).getD ""
  if base.startsWith "." then (base.drop 1).toString
  else if base.contains '.' then (base.splitOn ".").getLast?.getD "" else ""

def textFile (name : String) : Bool :=
  !binaryExtensions.contains (extension name)

def paint (code text : String) : String :=
  if code.isEmpty || text.isEmpty then text
  else String.intercalate "\r" <| (text.splitOn "\r").map fun part =>
    if part.isEmpty then "" else "\x1b[" ++ code ++ "m" ++ part ++ "\x1b[39m"

def Edit.render (color : Bool) (e : Edit) (keepTabs := false) : String :=
  let (mark, code, token) := match e with
    | .keep _ line => (" ", "", line)
    | .drop line => ("-", "31", line)
    | .add line => ("+", "32", line)
  let text := if token.endsWith "\n" then (token.dropEnd 1).toString else token
  let text := if !keepTabs && text.endsWith "\t" then (text.dropEnd 1).toString else text
  let line := mark ++ text
  let body := if !color || code.isEmpty then line else
    let run := (line.takeWhile fun c => c != '\r' && c.toNat != 0x2028 && c.toNat != 0x2029).toString
    paint code run ++ (line.drop run.length).toString
  body ++ if token.endsWith "\n" then "\n" else "\n\\ No newline at end of file\n"

/-- Half-open edit intervals. Adjacent windows coalesce even if they only
    touch at an endpoint, including for zero context. -/
def windows (edits : Array Edit) (context : Nat) : List (Nat × Nat) := Id.run do
  let mut found : List (Nat × Nat) := []
  for i in [:edits.size] do
    if let .keep _ _ := edits[i]! then continue
    let start := i - context
    let stop := min (i + 1 + context) edits.size
    match found with
    | (beginAt, endAt) :: rest =>
      if start ≤ endAt then found := (beginAt, stop) :: rest
      else found := (start, stop) :: found
    | [] => found := [(start, stop)]
  return found.reverse

def span (prior : Nat) (count : Int) : String :=
  toString (if count == 0 then prior else prior + 1) ++ "," ++ toString count

def hunks (opts : Options) (edits : Array Edit) (keepTabs := false) : String := Id.run do
  let mut out := ""
  let mut pos := 0
  let mut x := 0
  let mut y := 0
  for (start, stop) in windows edits opts.context.toNat do
    x := x + (start - pos)
    y := y + (start - pos)
    let old := x
    let next := y
    let mut content := ""
    for i in [start:stop] do
      let e := edits[i]!
      if e.old.isSome then x := x + 1
      if e.next.isSome then y := y + 1
      content := content ++ e.render opts.color keepTabs
    -- Negative context reaches jsdiff unchanged. Its count arithmetic
    -- remains signed and its trailing context uses slice(0, context).
    let adjust := min 0 opts.context
    if adjust < 0 then
      let mut last := stop
      for i in [stop:edits.size] do
        if let .keep _ _ := edits[i]! then last := i + 1 else break
      for i in [stop:last - adjust.natAbs] do
        content := content ++ edits[i]!.render opts.color keepTabs
    let head := "@@ -" ++ span old ((x-old : Nat) + adjust) ++
      " +" ++ span next ((y-next : Nat) + adjust) ++ " @@"
    out := out ++ paint (if opts.color then "36" else "") head ++ "\n" ++ content
    pos := stop
  return out

def modes (a b : Option String) : List String × String :=
  match a, b with
  | some x, some y => if x == y then ([], x) else (["old mode " ++ x, "new mode " ++ y], "")
  | some x, none => (["deleted file mode " ++ x], "")
  | none, some y => (["new file mode " ++ y], "")
  | none, none => ([], "")

def Pair.hasBuffer (f : Pair) :=
  (f.a.bind File.opaqueId).isSome || (f.b.bind File.opaqueId).isSome

def bufferError := "value.split is not a function"

def filePatch (opts : Options) (oldVer newVer : String) (file : Pair) : Except String String := do
  if file.a == file.b then return ""
  if opts.nameOnly then return file.name ++ "\n"
  if file.hasBuffer && textFile file.name then throw bufferError
  let fromName := (if opts.noPrefix then "" else if opts.srcPrefix.isEmpty then "a/" else opts.srcPrefix) ++ file.name
  let toName := (if opts.noPrefix then "" else if opts.dstPrefix.isEmpty then "b/" else opts.dstPrefix) ++ file.name
  let (changes, mode) := modes (file.a.map File.mode) (file.b.map File.mode)
  let tag := if opts.tagPrefix.isEmpty then "v" else opts.tagPrefix
  let index := "index " ++ tag ++ oldVer ++ ".." ++ tag ++ newVer ++ " " ++ mode
  let blue := if opts.color then "34" else ""
  let header := ["diff --git " ++ fromName ++ " " ++ toName] ++ changes ++ [index]
  let mut result := String.join <| header.map fun line => paint blue line ++ "\n"
  let text := textFile file.name
  let same := text && fromName == toName
  if same then result := result ++ paint blue ("Index: " ++ fromName) ++ "\n"
  result := result ++ paint blue ("--- " ++ fromName) ++ "\n"
  let dest := "+++ " ++ toName
  result := result ++ paint (if same && opts.color then "32" else blue) dest ++ "\n"
  if text then
    let a := lines ((file.a.map File.content).getD "")
    let b := lines ((file.b.map File.content).getD "")
    result := result ++ hunks opts (← script a b opts.ignoreSpace).toArray
  return result

def format (opts : Options) (oldVer newVer : String) (files : List Pair) : Except String String := do
  let mut out := ""
  for file in files do
    out := out ++ (← filePatch opts oldVer newVer file)
  return SemVer.trim out

end Vnpm.Diff
