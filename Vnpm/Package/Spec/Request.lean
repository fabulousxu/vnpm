import Vnpm.Package.Name

namespace Vnpm.Package.Spec

structure Error where
  code : String := ""
  message : String
  deriving Repr, BEq, DecidableEq

structure Request where
  raw : String
  name : Option String
  rawSpec : String
  deriving Repr, DecidableEq

def Request.scope? (r : Request) : Option String := r.name.bind Name.scope?

def Request.escapedName? (r : Request) : Option String := r.name.map (·.replace "/" "%2f")

def Request.asString (r : Request) (save fetch : Option String) : String :=
  let spec := ([save, fetch].filterMap id |>.find? (!·.isEmpty)).getD r.rawSpec
  let values := ([r.name, some spec].filterMap id).filter (!·.isEmpty)
  if values.isEmpty then r.raw else String.intercalate "@" values

def validateName (name argument : String) : Except Error Unit := do
  let errors := Name.errors name
  if !errors.isEmpty then
    let reason := String.intercalate "; " errors
    throw ⟨"EINVALIDPACKAGENAME", s!"Invalid package name \"{name}\" of package \"{argument}\": {reason}."⟩

def request (name : Option String) (spec : String) (raw : Option String := none) :
    Except Error Request := do
  let name := name.filter (!·.isEmpty)
  let argument := raw.getD ((name.map (· ++ "@")).getD "" ++ spec)
  if let some n := name then validateName n argument
  return ⟨argument, name, spec⟩

def protocol? (text : String) : Option String := do
  let scheme :: _ :: _ := text.splitOn ":" | none
  let name := (scheme.toLower.dropPrefix "git+").toString
  guard (!name.isEmpty && name.toList.all Char.isAlpha)
  return scheme.toLower

def tarball (text : String) : Bool :=
  [".tgz", ".tar.gz", ".tar"].any (text.toLower.endsWith ·)

def fileSpec (text : String) : Bool :=
  text.toLower.startsWith "file:" || text.startsWith "." || text.startsWith "~/" ||
    text.startsWith "/" || (text.toList.head?.any Char.isAlpha && (text.drop 1).startsWith ":")

private def scp (arg : String) : Bool := Id.run do
  let user :: tail := arg.splitOn "@" | return false
  if user.isEmpty || tail.isEmpty then return false
  let host :: rest := (String.intercalate "@" tail).splitOn ":" | return false
  let first :: parts := host.splitOn "." | return false
  return !first.isEmpty && !(String.intercalate "." parts).isEmpty &&
    !(String.intercalate ":" rest).isEmpty

/-- Split the command-line form at the first @ following the leading
    character. A bare version-like package name still means name@*. -/
def parseRequest (arg : String) : Except Error Request := do
  if (protocol? arg).isSome then return ← request none arg (some arg)
  if scp arg then return ← request none ("git+ssh://" ++ arg) (some arg)
  let head := (arg.take 1).toString ++ ((arg.drop 1).takeWhile (· != '@')).toString
  if !head.startsWith "@" && (head.contains '/' || tarball head) then
    return ← request none arg (some arg)
  if head.length < arg.length then
    let spec := (arg.drop (head.length + 1)).toString
    return ← request (some head) (if spec.isEmpty then "*" else spec) (some arg)
  if Name.validOld arg then return ← request (some arg) "*" (some arg)
  request none arg (some arg)

end Vnpm.Package.Spec
