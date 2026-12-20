import Vnpm.Registry.Submit
import Vnpm.Package.Update
import Vnpm.Package.Spec
import Vnpm.SemVer.Order

namespace Vnpm.Registry.Unpublish

open Package

def rangeError := "Can only unpublish a single version, or the entire project.\nTags and ranges are not supported."
def wholeError := "Refusing to delete entire project.\nRun with --force to do this."
def lastError := "Refusing to delete the last version of the package. It will block from republishing a " ++
    "new version for 24 hours.\nRun with --force to do this."
def noVersions (name version : String) :=
  "Refusing to delete " ++ name ++ "@" ++ version ++ ": the registry returned no versions for " ++ name ++ "."

def argument (p : Spec.Result) (force : Bool) : Except String Unit :=
  if p.type != "version" && p.request.rawSpec != "*" then .error rangeError
  else if p.request.rawSpec == "*" && !force then .error wholeError
  else .ok ()

def keys (pkg : Json) := (Update.entries (pkg.get "versions")).map Prod.fst

def check (name : String) (version : Option String) (force : Bool) (available : List String) :
    Except String Unit :=
  match version with
  | none => if force then .ok () else .error wholeError
  | some v =>
    if available.isEmpty then .error (noVersions name v)
    else if available == [v] && !force then .error lastError
    else .ok ()

def label (name : String) (version : Option String) (available : List String) : String :=
  "- " ++ name ++ (if available.length == 1 then "" else (version.map ("@" ++ ·)).getD "")

inductive Action where
  | skip | removeAll | revise (version : String)
  deriving DecidableEq, Repr

/-- Check force against the second, authoritative read as well. The first
    read can be stale or omit versions that are absent in the abbreviated
    representation. Never turn a missing specific version into a delete. -/
def plan (name : String) (version : Option String) (force dry : Bool) (pkg : Json) :
    Except String Action := do
  let available := keys pkg
  check name version force available
  if dry then return .skip
  let some v := version | return .removeAll
  if !Update.truthy ((pkg.get "versions").get v) then return .skip
  if available == [v] then return .removeAll
  return .revise v

abbrev Entry := String × SemVer.Version

def choose (a b : Entry) := if (SemVer.cmp a.2 b.2).isLE then b else a

def latest (remaining : List String) : Except String String := do
  let [only] := remaining | do
    let versions ← remaining.mapM fun s => do
      let some v := SemVer.parse s true | throw ("Invalid Version: " ++ s)
      pure (s,v)
    let head :: rest := versions | throw "Missing remaining versions"
    return (rest.foldl choose head).1
  return only

def prune (v : String) (tags : Json) : Json :=
  .obj (tags.fields.filter fun (_,value) => value.string? != some v)

def replace (pkg : Json) (version : String) (tags : Json) : Json :=
  let versions := (pkg.get "versions").erase version
  let data := (pkg.set "versions" versions).set "dist-tags" tags
  (data.erase "_revisions").erase "_attachments"

def rewrite (pkg : Json) (v : String) : Except String Json := do
  let some tags := pkg.get? "dist-tags" | throw "Cannot read properties of undefined (reading 'latest')"
  if tags == .null then throw "Cannot read properties of null (reading 'latest')"
  let pruned := prune v tags
  if tags.get "latest" == .str v then
    let top ← latest ((keys pkg).filter (· != v))
    return replace pkg v (pruned.set "latest" (.str top))
  return replace pkg v pruned

def unsafeRevision := "Refusing to unpublish without a safe registry revision"
def unsafeTarball := "Refusing to remove an unrelated tarball"
def changed := "Registry no longer confirms the requested unpublish operation"

def safeRevision (rev : String) : Bool :=
  !["",".",".."].contains rev && rev.toList.all (fun c => c.isAlphanum || "-._~".contains c)

def revision (name : String) (pkg : Json) : Except String String :=
  let rev := pkg.text "_rev"
  if (pkg.get? "name").any (· != .str name) then .error changed
  else if safeRevision rev then .ok rev else .error unsafeRevision

def suffix (base rev : String) := base ++ "/-rev/" ++ rev

/-- Only accept the conventional tarball for this package and version
    below the chosen registry path. The actual request always uses the
    registry origin, even when dist.tarball names a CDN. -/
def conventional (name version : String) : List String :=
  let short := (name.splitOn "/").getLast?.getD name
  let roots := [name,name.replace "/" "%2f",name.replace "/" "%2F"]
  roots.flatMap fun root => [short,name].map fun leaf =>
    root ++ "/-/" ++ leaf ++ "-" ++ version ++ ".tgz"

def tarball (base name version : String) (pkg : Json) : Except String String := do
  let url := (((pkg.get "versions").get version).get "dist").text "tarball"
  let some registry := Address.parse base | throw unsafeTarball
  let some source := Address.parse url | throw unsafeTarball
  let root := (registry.path.dropSuffix "/").toString ++ "/"
  let some path := (conventional name version).find? (fun p => root ++ p == source.path)
    | throw unsafeTarball
  return path

def confirmation (name version : String) (pkg : Json) : Except String String := do
  let rev ← revision name pkg
  let .obj vs := pkg.get "versions" | throw changed
  if vs.isEmpty || (vs.lookup version).isSome then throw changed
  return rev

end Vnpm.Registry.Unpublish
