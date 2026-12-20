import Vnpm.Registry.Submit
import Vnpm.Package.Update
import Vnpm.Package.Spec
import Vnpm.Data.Inspect

namespace Vnpm.Registry.DistTag

inductive Action where
  | list | add | remove
  deriving DecidableEq, Repr

structure Command where
  action : Action
  package : String
  tag : Option String

def parse (args : List String) : Option Command :=
  let first := args.headD ""
  let pkg := args[1]?.getD ""
  let tag := args[2]?
  if ["add","a","set","s"].contains first then some ⟨.add,pkg,tag⟩
  else if ["rm","r","del","d","remove"].contains first then some ⟨.remove,pkg,tag⟩
  else if ["ls","l","sl","list"].contains first then some ⟨.list,pkg,none⟩
  else if pkg.isEmpty then some ⟨.list,first,none⟩ else none

def members (c : Command) : Bool :=
  c.action == .list && (c.package.isEmpty || c.package == "." || c.package.startsWith ".@")

def extract (name : String) (data : Json) : Except String Json.Fields :=
  let tags := (Package.Update.entries data).filter (·.1 != "_etag")
  if tags.isEmpty then .error ("No dist-tags found for " ++ name) else .ok tags

def lines (tags : Json.Fields) : List String :=
  (tags.map (fun p => p.1 ++ ": " ++ Inspect.asString p.2)).mergeSort fun a b =>
    Utf16.units a ≤ Utf16.units b

def path (p : Package.Spec.Result) : String :=
  "-/package/" ++ p.request.escapedName?.getD "undefined" ++ "/dist-tags"

def component (tag : String) := Uri.escape tag "\"#$%&+,/:;<=>?@[\\]^`{|}"

def checkTag (raw : String) : Except String String :=
  let tag := SemVer.trim raw
  if (SemVer.Range.parse tag).isSome then
    .error ("Tag name must not be a valid SemVer range: " ++ tag)
  else .ok tag

inductive Edit where
  | put (version : String)
  | delete (version : String)
  deriving DecidableEq, Repr

def add (tags : Json.Fields) (tag version : String) : Option Edit :=
  if (tags.lookup tag).bind Json.string? = some version then none else some (.put version)

def remove (tags : Json.Fields) (name tag : String) : Except String Edit :=
  let old := (tags.lookup tag).getD .null
  if Package.Update.truthy old then .ok (.delete (Inspect.asString old))
  else .error (tag ++ " is not a dist-tag on " ++ name)

def Edit.text (name tag : String) : Edit → String
  | .put v => "+" ++ tag ++ ": " ++ name ++ "@" ++ v
  | .delete v => "-" ++ tag ++ ": " ++ name ++ "@" ++ v

def Edit.change : Edit → Submit.Change
  | .put v => Submit.json .put (.str v)
  | .delete _ => {method := .delete}

/-- encodeURIComponent preserves "." and "..". A URL parser would silently
    rewrite those names to the collection or to its parent. -/
def writePath (root tag : String) : Except String String :=
  if tag.isEmpty || tag == "." || tag == ".." then .error "Invalid dist-tag path component"
  else .ok (root ++ "/" ++ component tag)

end Vnpm.Registry.DistTag
