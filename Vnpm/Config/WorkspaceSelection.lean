import Vnpm.Config.Workspaces

namespace Vnpm.Workspaces

open Config

structure Selection where
  root : String
  cwd : String
  filters : List String
  includeRoot : Bool := false
  deriving Repr

/-- A repeated CLI flag or environment list has a slot even for an empty
    string. A file section has no array length unless it declares one. -/
def hasFilters (cfg : Layers) : Bool :=
  match cfg.get "workspace" with
  | some (.record _ xs) => (xs.lookup "length").any fun j => (Value.ofJson j).truthy
  | some (.sequence xs) => !xs.isEmpty
  | some (.indexed xs) => !xs.isEmpty
  | some (.text _) => true
  | _ => false

def requested (cfg : Layers) (ignoreImplicit := false) : Bool :=
  let implicitWs := (cfg.read .defaults "workspace").any (· != .emptyList)
  (cfg.flag "workspaces" || hasFilters cfg) && !(implicitWs && ignoreImplicit)

def selection (cfg : Layers) (root cwd : String) (arborist := false) : Selection :=
  ⟨root, cwd, (cfg.values "workspace").map Value.render, !arborist && cfg.flag "include-workspace-root"⟩

def Selection.relativeFrom (s : Selection) : String :=
  if (Path.relative s.root s.cwd).startsWith ".." then s.root else s.cwd

/-- npm turns backslashes into separators for the two parent patterns.
    Exact path resolution still uses the original argument. -/
def parentRule (raw : String) : String → Bool :=
  Pattern.test (raw.replace "\\" "/" ++ "/*")

def Selection.relativeName (s : Selection) (filter : String) (m : Member) : String :=
  let rel := Path.relative s.relativeFrom m.path
  if filter.startsWith "./" then "./" ++ rel else rel

def Selection.accepts (s : Selection) (filter : String) : Member → Bool :=
  let resolved := Path.absolute s.relativeFrom filter
  let relativeParent := parentRule (Path.relative s.root (Path.absolute s.cwd filter))
  let directParent := parentRule filter
  fun m =>
    let rel := s.relativeName filter m
    Key.text filter == m.name || resolved == m.path || relativeParent rel || directParent rel

/-- Filter order determines output order. Repeated selections preserve the
    first position. Members have already passed the unique-name check. -/
def Selection.matching (s : Selection) (members : List Member) : List Member :=
  if s.filters.isEmpty then members else
    (s.filters.flatMap (fun f => members.filter (s.accepts f))).eraseDups

def Selection.apply (s : Selection) (name : Key) (members : List Member) : List Member :=
  let chosen := s.matching members
  if s.includeRoot then
    let head := (chosen.find? (·.name == name)).getD ⟨name, s.root⟩
    head :: chosen.filter (·.name != name)
  else chosen

def Selection.error (s : Selection) : String :=
  if s.filters.isEmpty then "No workspaces found!"
  else "No workspaces found:\n " ++ String.join (s.filters.map (" --workspace=" ++ ·))

def Selection.select (s : Selection) (name : Key) (members : List Member) :
    Except String (List Member) :=
  let result := s.apply name members
  if result.isEmpty then .error s.error else .ok result

end Vnpm.Workspaces
