import Vnpm.Api.ArbReifyLink
import Vnpm.Api.ArbReifyContents
import Vnpm.Api.Pack

namespace Vnpm.Api.ArbReifyExtract
open Install ArbReifyPath

/-- Find the node_modules containing the slot, including scoped packages. -/
def container (slot : String) : String :=
  String.intercalate "/" ((slot.splitOn "/").reverse.dropWhile (· != "node_modules")).reverse

def binFile (base path : String) : Bool :=
  match path.dropPrefix? (base ++ "/.bin/") with
  | some name => ArbReifyContents.bin name.copy
  | none => false

def tree (slot path : String) : Bool :=
  match path.dropPrefix? (slot ++ "/") with
  | none => false
  | some sub =>
    let name := sub.copy
    if name == "node_modules" then false
    else match name.dropPrefix? "node_modules/" with
      | some dep => Package.Name.validOld dep.copy
      | none => Archive.safePart name

/-- Only package entries and selected bundled packages may be directories.
    A node_modules file and both sets of bin shims can only be unlinked. -/
def single (slot path : String) : Bool :=
  path == slot ++ "/node_modules" || binFile (container slot) path ||
    binFile (slot ++ "/node_modules") path

def classify (slot path : String) : Except Error Bool :=
  if !entry path then .error outside
  else if tree slot path then .ok true
  else if single slot path then .ok false
  else .error outside

def cleanup (slot : String) (paths : List String) : Except Error (List Bool) :=
  if ArbReifyLink.slot slot then paths.mapM (classify slot) else .error outside

def disjoint (slot tmp : String) : Bool :=
  !inside slot tmp && !inside tmp slot

def cacheParts := ["tmp", "content-v2", "index-v5"]

/-- A project can itself be the cache root. In that case only the
    concrete cache subtrees are reserved. Require the absolute target
    to be exactly the validated package slot below this project. -/
def project (slot dest root cache : String) : Bool :=
  Pack.absolute root && root != "/" && cache == root && ArbReifyLink.slot slot &&
    dest == root ++ "/" ++ slot &&
    cacheParts.all (fun part => disjoint dest (cache ++ "/" ++ part))

def plan : Json → Result
  | .arr [.str "project",.str slot,.str dest,.str root,.str cache] =>
    if project slot dest root cache then .ok .null else .error outside
  | .arr [.str "clean",.str slot,.arr raw] => do
    let some paths := raw.mapM Json.string? | throw invalid
    return .arr ((← cleanup slot paths).map Json.bool)
  | .arr [.str "target",.str slot,.str dest,.str tmp] =>
    if ArbReifyLink.slot slot && disjoint dest tmp then .ok .null else .error outside
  | .arr [.str "children",.arr raw] => do
    let some names := raw.mapM Json.string? | throw invalid
    if !names.all ArbReifyContents.bin then throw outside
    return .null
  | _ => .error invalid

end Vnpm.Api.ArbReifyExtract
