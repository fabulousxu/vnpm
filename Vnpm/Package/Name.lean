import Vnpm.Package.NameData
import Vnpm.Data.Lower
import Vnpm.SemVer.Version

namespace Vnpm.Package.Name

/-- Character set left unescaped by JS encodeURIComponent. -/
def urlSafe (name : String) : Bool :=
  name.toList.all fun c => c.isAlphanum || "-_.!~*'()".contains c

def scope? (name : String) : Option String := do
  let [scope, _] := name.splitOn "/" | none
  guard (scope.startsWith "@" && scope.length > 1)
  return scope

private def urlParts? (name : String) : Option (String × String) := do
  match name.splitOn "/" with
  | [scope, pkg] =>
    guard (scope.startsWith "@" && scope.length > 1 && !pkg.isEmpty)
    return ((scope.drop 1).toString, pkg)
  | [pkg] => return ("", pkg)
  | _ => none

def errors (name : String) : List String := Id.run do
  let mut issues := #[]
  if name.isEmpty then issues := issues.push "name length must be greater than zero"
  if name.startsWith "." then issues := issues.push "name cannot start with a period"
  if name.startsWith "-" then issues := issues.push "name cannot start with a hyphen"
  if name.startsWith "_" then issues := issues.push "name cannot start with an underscore"
  if SemVer.trim name != name then issues := issues.push "name cannot contain leading or trailing spaces"
  let lower := JS.lower name
  if ["node_modules", "favicon.ico"].contains lower then
    issues := issues.push (lower ++ " is not a valid package name")
  if !urlSafe name then
    if let some (scope, pkg) := urlParts? name then
      if pkg.startsWith "." then issues := issues.push "name cannot start with a period"
      if urlSafe scope && urlSafe pkg then return issues.toList
    issues := issues.push "name can only contain URL-friendly characters"
  return issues.toList

def warnings (name : String) : List String := Id.run do
  let mut notes := #[]
  let lower := JS.lower name
  if builtins.contains lower then notes := notes.push (name ++ " is a core module name")
  if Utf16.length name > 214 then notes := notes.push "name can no longer contain more than 214 characters"
  if lower != name then notes := notes.push "name can no longer contain capital letters"
  let base := (name.splitOn "/").getLast?.getD ""
  if base.toList.any ("~'!()*".contains ·) then
    notes := notes.push "name can no longer contain special characters (\"~'!()*\")"
  return notes.toList

def validOld (name : String) : Bool := (errors name).isEmpty

def validNew (name : String) : Bool := validOld name && (warnings name).isEmpty

end Vnpm.Package.Name
