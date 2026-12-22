import Vnpm.Diff.Format
import Vnpm.Archive.Tar
import Vnpm.Data.FilePattern
import Vnpm.Data.Utf8

namespace Vnpm.Diff

open Archive

def normalize (input : String) : String := Id.run do
  let mut out := ""
  let mut backslash := false
  for c in input.toList do
    if c == '\\' then
      if !backslash then out := out.push '/'
      backslash := true
    else
      backslash := false
      out := out.push c
  return if out.startsWith "./" then (out.drop 2).toString
    else if out.startsWith "." then (out.drop 1).toString else out

structure Filter where
  text : String
  patterns : List FilePattern.Pattern

def filterFor (arg : String) : Filter :=
  let pattern := normalize arg
  let base := pattern.startsWith "*"
  ⟨pattern, FilePattern.compile ("package/" ++ pattern) false false base ++
    FilePattern.compile pattern false false base⟩

def Filter.accept (rule : Filter) (name : String) : Bool :=
  name.startsWith rule.text || name.startsWith ("package/" ++ rule.text) ||
    FilePattern.test rule.patterns name

def matchesName (rules : List Filter) (name : String) : Bool :=
  rules.isEmpty || rules.any (·.accept (normalize name))

def selected (rules : List Filter) (entry : Entry) : Bool :=
  !entry.directory && entry.regular && matchesName rules entry.originalName

def select (rules : List Filter) (entries : List Entry) : List Entry :=
  entries.filter (selected rules)

structure Index where
  order : Array String := #[]
  refs : Std.HashMap String File := {}

def Index.put (idx : Index) (key : String) (file : File) : Index :=
  let order := if idx.refs.contains key then idx.order else idx.order.push key
  ⟨order,idx.refs.insert key file⟩

def contents (bytes : ByteArray) (mode : Nat) : File :=
  ⟨Utf8.decode bytes, "100" ++ String.ofList (Nat.toDigits 8 mode), none⟩

def index (entries : List Entry) (rules : List Filter) : Index := Id.run do
  let mut result : Index := {}
  for entry in select rules entries do
    let key := entry.path.text
    result := result.put key (contents entry.bytes entry.mode)
  return result

def pairs (a b : Index) : List Pair :=
  let keys := a.order ++ b.order.filter (fun name => !a.refs.contains name)
  keys.toList.map fun name => ⟨name, a.refs[name]?, b.refs[name]?⟩

def compareFiles (opts : Options) (oldVer newVer : String) (a b : Array Entry)
    (paths : List String) : Except String String :=
  let rules := paths.map filterFor
  format opts oldVer newVer (pairs (index a.toList rules) (index b.toList rules))

end Vnpm.Diff
