import Vnpm.Api.ArbReifyExtract
import Vnpm.Install.Isolated.Sweep

namespace Vnpm.Api.ArbReifySweep
open Install Install.Isolated ArbDecision

def mode : Tree String String :=
  requireAll ["write","install"]
    (.ask "linked" (.leaf "linked")
      (requireAll ["full","enabled"] (.leaf "stale") (.leaf "skip"))) (.leaf "skip")

def role : Tree String String :=
  .ask "store" (.leaf "key")
    (requireAll ["link","implicit"] (.leaf "ignore") (.leaf "entry"))

def rules : Json := .obj [
  ("mode",mode.encode id Json.str), ("role",role.encode id Json.str),
  ("modules",.str (modules "")), ("store",.str ".store"), ("bin",.str ".bin"),
  ("manifest",.str "package.json"),
  ("stale",.str "removing stale .store from a previous linked install"),
  ("staleFailure",.str "Failed to remove stale .store directory"),
  ("keys",.str "cleaning orphaned store entries"),
  ("keysFailure",.str "Failed to remove orphaned store entry "),
  ("entries",.str "cleaning orphaned top-level entries"),
  ("entriesFailure",.str "Failed to remove orphaned entry "),
  ("bins",.str "cleaning stale bin links"), ("binsFailure",.str "Failed to remove stale bin link ")]

def scopedName : List String → Option String
  | first :: rest =>
    if first.startsWith "@" then rest.head?.map (first ++ "/" ++ ·) else some first
  | _ => none

def key (location : String) : Option String := do
  let "node_modules" :: ".store" :: rest := (location.replace "\\" "/").splitOn "/" | none
  scopedName rest

def member (location : String) : Option (String × String) := do
  let path := location.replace "\\" "/"
  guard (!path.contains "/.store/" && path.contains "node_modules/")
  let parent := ArbReifyExtract.container path
  let name ← scopedName ((path.splitOn "/").reverse.takeWhile (· != "node_modules")).reverse
  return (parent,name)

/-- Preserve the order of the entries already present in the ideal
    tree. An empty workspace still needs a visit after the last unlink. -/
def directories (filtered : Bool) (entries requested : List String) : List String :=
  let allowed := Std.HashSet.ofList requested
  ((entries.filter fun dir => !filtered || allowed.contains dir) ++ requested).eraseDups

def part (name : String) : Bool :=
  BinLinks.safe name && match name.splitOn "/" with
  | [_] => true
  | [scope,_] => scope.startsWith "@"
  | _ => false

abbrev Observation := String × Existing

def observation : Json → Option Observation
  | .arr [.str name,.bool manifest] => some (name,.directory manifest)
  | .arr [.str name,.str link] => some (name,.link link)
  | .arr [.str name,.null] => some (name,.other)
  | _ => none

def entries (root dir : String) (valid : Graph.Locations) (rows : List Observation) :=
  (rows.filter fun (name,file) => part name &&
    orphan root (root ++ "/" ++ dir ++ "/" ++ name) valid name file).map Prod.fst

def keys (valid : Graph.Locations) (names : List String) :=
  names.filter fun name => part name && !valid.contains name

def bins (valid : Graph.Locations) (rows : List (String × Bool)) :=
  (rows.filter fun (name,present) =>
    ArbReifyContents.bin name && staleBin {bins := valid} name present).map Prod.fst

def strings (names : List String) : Json := .arr (names.map Json.str)

def observed (raw : Json) : Except Error Graph.Locations := do
  let some names := ArbReifyContents.strings raw | throw invalid
  return .ofList names

/-- Linked projects keep file: targets in fsChildren even when their
    real package directory is outside the project. A target reached by
    walking up from the root never owns a directory for this sweep. -/
def owner (location : String) : Result :=
  if location == ".." || location.startsWith "../" then .ok .null
  else
    let dir := Install.Isolated.modules location
    if ArbReifyLink.modules dir then .ok (.str dir) else .error ArbReifyPath.outside

def plan : Json → Result
  | .arr [.str "owner",.str path] => owner path
  | .null => .ok rules
  | .arr [.str "key",.str loc] => do
    let some name := key loc | throw ArbReifyPath.outside
    if !part name then throw ArbReifyPath.outside
    return .str name
  | .arr [.str "entry",.str loc] => do
    let some (dir,name) := member loc | return .null
    if !ArbReifyLink.modules dir || !part name then throw ArbReifyPath.outside
    return strings [dir,name]
  | .arr [.str "dirs",.bool filtered,known,extra] => do
    let some a := ArbReifyContents.strings known | throw invalid
    let some b := ArbReifyContents.strings extra | throw invalid
    let dirs := directories filtered a b
    if !dirs.all ArbReifyLink.modules then throw ArbReifyPath.outside
    return strings dirs
  | .arr [.str "entries",.str root,.str dir,keep,.arr raw] => do
    if !ArbReifyLink.modules dir then throw ArbReifyPath.outside
    let some rows := raw.mapM observation | throw invalid
    return strings (entries root dir (← observed keep) rows)
  | .arr [.str "keys",keep,raw] => do
    let some names := ArbReifyContents.strings raw | throw invalid
    return strings (keys (← observed keep) names)
  | .arr [.str "bins",keep,.arr raw] => do
    let some rows := raw.mapM ArbReifyContents.entry | throw invalid
    return strings (bins (← observed keep) rows)
  | _ => .error invalid

end Vnpm.Api.ArbReifySweep
