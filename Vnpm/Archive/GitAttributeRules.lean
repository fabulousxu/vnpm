import Vnpm.Archive.GitTree

namespace Vnpm.Archive.GitAttributeRules

open GitTree

/-- Only ordinary attribute files below the selected tree can be copied to
    the disposable repository. No symlink is represented by a Blob. -/
def isRules (name : String) : Bool :=
  (name == ".gitattributes" || name.endsWith "/.gitattributes") && contained name

/-- When only the manifest or a subtree is requested, unrelated rule
    files must not consume its object budget. -/
def ancestors (paths : Array String) : Std.HashSet String := Id.run do
  let mut names : Std.HashSet String := {}
  for name in paths do
    names := names.insert ".gitattributes"
    let mut dir := ""
    for part in (name.splitOn "/").dropLast do
      dir := dir ++ part ++ "/"
      names := names.insert (dir ++ ".gitattributes")
  return names

def applicable (allFiles : Array Blob) (paths : Array String) : Array Blob :=
  let rules := allFiles.filter (fun b => isRules b.name)
  if rules.isEmpty || paths.size == allFiles.size then rules
  else
    let names := ancestors paths
    rules.filter (fun b => names.contains b.name)

/-- An entry can be renamed by a subdirectory or submodule projection.
    Reuse bytes by the projected name but resolve attributes at the original path. -/
def existing (selected : Array (String × Blob)) (files : Files) : Files :=
  selected.foldl (fun acc (original,entry) =>
    if isRules original then
      match files[entry.name]? with
      | some raw => acc.insert original raw
      | none => acc
    else acc) {}

inductive Cursor where
  | start | comment | pattern | quoted | escaped | fields
  deriving Repr, BEq, DecidableEq, ReflBEq, LawfulBEq

def blank (b : UInt8) : Bool :=
  b == 32 || b == 9 || b == 13 || b == 10

/-- The first field can be a C-quoted pattern, including spaces, tabs
    and escaped quotes. Never interpret it or a comment as an assignment. -/
def advance (c : Cursor) (b : UInt8) : Cursor :=
  if b == 10 then .start else
  match c with
  | .start =>
    if blank b then .start else if b == 35 then .comment
    else if b == 34 then .quoted else .pattern
  | .pattern => if blank b then .fields else .pattern
  | .quoted => if b == 92 then .escaped else if b == 34 then .pattern else .quoted
  | .escaped => .quoted
  | .comment => .comment
  | .fields => .fields

def keyBefore (raw : ByteArray) (i : Nat) (key : ByteArray) : Bool :=
  key.size < i && (raw[i - key.size - 1]?.any blank) && raw.extract (i - key.size) i == key

def wordAt (raw : ByteArray) (i : Nat) (word : ByteArray) : Bool :=
  let stop := i + word.size
  (stop == raw.size || raw[stop]?.any (fun b => b == 0 || blank b)) &&
    raw.extract i stop == word

/-- check-attr prints the same "set" or "unset" for a boolean and a
    literal of that spelling. A literal is an unknown text/crlf setting
    or a disabled ident. Change its case only in the rule query, keeping
    the number of bytes (including Git's line length limits) unchanged. -/
def distinguish (raw : ByteArray) (c : Cursor) (i : Nat) (b : UInt8) : UInt8 :=
  if c == .fields && (b == 115 || b == 117) &&
      (keyBefore raw i "text=".toUTF8 || keyBefore raw i "crlf=".toUTF8 ||
       keyBefore raw i "ident=".toUTF8) &&
      (wordAt raw i "set".toUTF8 || wordAt raw i "unset".toUTF8) then
    b - 32
  else b

abbrev State := Cursor × ByteArray

/-- A string encoding named "set", "unset" or "unspecified" is an
    unknown codec, distinct from a true, false or absent attribute. -/
def queryByte (raw : ByteArray) (c : Cursor) (i : Nat) (b : UInt8) : UInt8 :=
  if c == .fields && (b == 115 || b == 117) && keyBefore raw i "working-tree-encoding=".toUTF8 &&
      (wordAt raw i "set".toUTF8 || wordAt raw i "unset".toUTF8 || wordAt raw i "unspecified".toUTF8)
  then b - 32
  else distinguish raw c i b

def step (raw : ByteArray) (s : State) (b : UInt8) : State :=
  (advance s.1 b, s.2.push (queryByte raw s.1 s.2.size b))

def query (raw : ByteArray) : ByteArray :=
  if raw.data.contains 61 then
    (raw.data.foldl (step raw) (.start,ByteArray.emptyWithCapacity raw.size)).2
  else raw

end Vnpm.Archive.GitAttributeRules
