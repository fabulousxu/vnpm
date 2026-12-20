import Vnpm.Data.Utf8
import Vnpm.Registry.Publish
import Vnpm.Config.Display
import Vnpm.Config.Auth
import Vnpm.Registry.Credentials
import Vnpm.Archive.PackPlan

namespace Vnpm.Registry.ReleaseCheck

open Package Config

def prereleaseError := "You must specify a tag using --tag when publishing a prerelease version."

def prerelease (version : String) (implicitTag force : Bool) : Except String Unit :=
  if force then .ok () else
  match SemVer.parse version with
  | none => .error "Cannot read properties of null (reading 'prerelease')"
  | some v => if implicitTag && !v.pre.isEmpty then .error prereleaseError else .ok ()

def duplicate (version : String) :=
  "You cannot publish over the previously published versions: " ++ version ++ "."

def older (top version : String) :=
  "Cannot implicitly apply the \"latest\" tag because previously published version " ++
  top ++ " is higher than the new version " ++ version ++ ". You must specify a tag using --tag."

/-- npm treats a failed packument lookup, including any malformed version,
    as no usable version history. The server remains authoritative. -/
def candidate (entry : String × Json) : Option (Option SemVer.Version) := do
  let v ← SemVer.parse entry.1
  if !v.pre.isEmpty then return none
  guard (entry.2 != .null)
  return if Update.truthy (entry.2.get "deprecated") then none else some v

def history (data : Json) : List SemVer.Version :=
  (((Update.entries (data.get "versions")).mapM candidate).getD []).filterMap id

def conflicts (v : SemVer.Version) (published : List SemVer.Version) :=
  published.filter fun existing => SemVer.cmp existing v != .lt

def highest : List SemVer.Version → Option SemVer.Version
  | [] => none
  | v :: vs => some (vs.foldl (fun a b => if SemVer.cmp a b == .lt then b else a) v)

def check (version : String) (implicitTag : Bool) (published : List SemVer.Version) : Except String Unit :=
  if (published.map SemVer.Version.format).contains version then .error (duplicate version)
  else if implicitTag then
    match SemVer.parse version with
    | none => .error "Cannot read properties of null (reading 'prerelease')"
    | some v =>
      match highest (conflicts v published) with
      | none => .ok ()
      | some top => .error (older top.format version)
  else .ok ()

def implicitTag (cfg : Layers) (pkg : Json) :=
  !((cfg.find "tag").any (·.1 != .defaults)) && !Update.truthy ((pkg.get "publishConfig").get "tag")

def fields (cfg : Layers) (pkg : Json) :=
  (Update.entries (pkg.get "publishConfig")).filter fun (key,_) => (cfg.read .cli key).isNone

/-- A publishConfig may change the target and package metadata. It cannot
    provide credentials, turn on scripts, disable transport checks, clear
    offline mode, or authorize the transition from preview to a write. -/
def destination (key : String) := key == "registry" || (key.toList.head? == some '@' && key.endsWith ":registry")

def setting (cfg : Layers) (field : String × Json) : Layers :=
  let (key,v) := field
  if destination key || key == "tag" || key == "access" || key == "provenance-file" then
    match v with
    | .str s => Archive.PackPlan.setFlag cfg key (.text s)
    | .null => Archive.PackPlan.setFlag cfg key .null
    | _ => cfg
  else if key == "provenance" && v == .bool true then
    Archive.PackPlan.setFlag cfg key (.flag true)
  else cfg

def overlay (original current : Layers) (pkg : Json) :=
  (fields original pkg).foldl setting current

def hasAuth (cfg : Layers) (base : String) : Bool := Id.run do
  let some scope := Auth.scope? base | return false
  if (Credentials.certificate cfg scope).isSome then return true
  let val := fun key => cfg.string (scope ++ ":" ++ key)
  if !(val "_authToken").isEmpty || (!(val "username").isEmpty && !(val "_password").isEmpty) then
    return true
  let decoded := Utf8.decode (Binary.displayBase64 (val "_auth"))
  return !((decoded.splitOn ":").headD "").isEmpty

end Vnpm.Registry.ReleaseCheck
