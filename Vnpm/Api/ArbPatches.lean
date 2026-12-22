import Vnpm.Api.Protocol
import Vnpm.Resolver.Patches

namespace Vnpm.Api.ArbPatches
open Resolver.Patches

def failure (e : Graph.Error) (details : Json.Fields := []) : Error :=
  {code := e.code, message := e.message, details}

def pathError (e : Graph.Error) (path : String) : Error :=
  failure e [("path",.str path)]

def versionError (kind version : String) : Error := Id.run do
  let typeError := fun msg => ({name := "TypeError", message := msg} : Error)
  if kind != "string" then
    return typeError s!"Invalid version. Must be a string. Got type \"{kind}\"."
  if Utf16.length version > 256 then
    return typeError "version is longer than 256 characters"
  let body := ((SemVer.trim version).dropWhile fun c =>
    c == 'v' || c == '=' || SemVer.whitespace c).toString
  for part in body.splitOn ".", label in ["major","minor","patch"] do
    if ((part.takeWhile Char.isDigit).toString.toNat?).any (· > SemVer.maxSafe) then
      return typeError ("Invalid " ++ label ++ " version")
  return typeError ("Invalid Version: " ++ version)

def exact (spec kind version : String) : Result := do
  if kind != "string" || (SemVer.parse version true).isNone then throw (versionError kind version)
  let s : Selector := ⟨spec,"",some spec,.null⟩
  return .bool (s.exact "" version)

/-- Carry a selector's position as its payload so that a successful choice
    can return the exact object that was supplied by the caller. -/
def indexed (name : String) (specs : List String) : List Selector :=
  specs.zipIdx.map fun (spec,i) => ⟨name ++ "@" ++ spec,name,some spec,.num i⟩

def winner (rules : List Selector) (name version : String) : Result := do
  let choice ← (choose rules name version).mapError (failure ·)
  return (choice.map (·.path)).getD .null

def applicable (rules : List Selector) (name version : String) : Json :=
  .arr ((rules.filterMap (·.range? name version)).map (·.1.path))

def subset (left right : String) : Result := do
  let parse (spec : String) : Except Error SemVer.Range := do
    let some r := SemVer.Range.parse spec true |
      throw {name := "TypeError", message := "Invalid SemVer Range: " ++ spec}
    return r
  return .bool ((← parse left).subset (← parse right))

def parseKey (key : String) : Json :=
  let s := selector key .null
  .obj [("name",.str s.name),("spec",(s.spec.map Json.str).getD .null)]

def item : Json → Except Error Selector
  | .arr [.str key,.str path] => .ok (selector key (.str path))
  | _ => .error invalid

def unused (rules : List Selector) (rm : List String) (allow : Bool) : Result :=
  match finish {} rules rm allow with
  | .ok _ => .ok .null
  | .error e =>
    let remaining := rules.filter fun s => !rm.contains s.name
    .error (failure e [("unused",.arr (remaining.map fun s => .str s.key))])

def notices (rules : List Selector) (rm : List String) : Result := do
  let plan ← (finish {} rules rm true).mapError (failure ·)
  return .arr (plan.dropped.map fun s => .arr [.str s.key,.str (removalNotice s)])

def toStringE : Json → Except Error String
  | .str s => .ok s
  | _ => .error invalid

def plan : Json → Result
  | .arr [.str "parse",.str key] => .ok (parseKey key)
  | .arr [.str "valid",.str spec] => .ok (.bool (SemVer.valid spec).isSome)
  | .arr [.str "exact",.str spec,.str kind,.str version] => exact spec kind version
  | .arr [.str "choose",.str name,.str version,.arr specs] => do
    winner (indexed name (← specs.mapM toStringE)) name version
  | .arr [.str "applicable",.str name,.str version,.arr specs] => do
    return applicable (indexed name (← specs.mapM toStringE)) name version
  | .arr [.str "subset",.str left,.str right] => subset left right
  | .arr [.str "ambiguous",.str name,.str version,.str prior,.str next] =>
    .error (failure (ambiguous name version (name ++ "@" ++ prior) (name ++ "@" ++ next)))
  | .arr [.str "unused",.arr rows,.arr removed,.bool allow] => do
    unused (← rows.mapM item) (← removed.mapM toStringE) allow
  | .arr [.str "notices",.arr rows,.arr removed] => do
    notices (← rows.mapM item) (← removed.mapM toStringE)
  | .arr [.str "workspace",.str name] =>
    .error (failure (workspaceError name) [("workspace",.str name)])
  | .arr [.str "target",.str name,.str version,.str key] =>
    .error (failure (nonRegistry name version key) [("node",.str name)])
  | .arr [.str "path",.str root,.str path] =>
    ((validate root path).map Json.str).mapError (pathError · path)
  | .arr [.str "missing",.str path] => .error (pathError (missing path) path)
  | .arr [.str "unsafe",.str path] => .error (pathError (escapeError path) path)
  | _ => .error invalid

end Vnpm.Api.ArbPatches
