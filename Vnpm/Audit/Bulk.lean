import Vnpm.Graph.Selection
import Vnpm.Resolver.Requirements
import Vnpm.Config.Dependencies
import Vnpm.Registry.Submit
import Vnpm.Audit.Report

namespace Vnpm.Audit.Bulk

open Config Graph Registry Http

def endpoint := "/-/npm/v1/security/advisories/bulk"

structure Scope where
  tree : Tree
  links : Locations
  allowed : Locations
  omitted : List String
  priorNames : List String := []

def filterSet (tree : Tree) (members : List String) (cfg : Layers) : Except Graph.Error Locations :=
  if cfg.get "workspaces" == some (.flag false) then Selection.withoutWorkspaces tree
  else if members.isEmpty then pure {}
  else Selection.workspaces tree members (cfg.flag "include-workspace-root")

def scope (tree : Tree) (members : List String) (cfg : Layers) : Except Graph.Error Scope := do
  let allowed ← filterSet tree members cfg
  let links := Std.HashSet.ofList (tree.all.filterMap (·.link))
  let omitted := (Dependencies.resolve cfg).omitTypes.map Value.render
  return {tree, links, allowed, omitted}

def Scope.accepts (s : Scope) (n : Node) : Bool :=
  !n.version.isEmpty && !n.isRoot && !n.isLink && !s.links.contains n.location &&
    (s.allowed.isEmpty || s.allowed.contains n.location) && !Resolver.shouldOmit s.tree n s.omitted

/-- Stable first occurrence, including names whose first version is omitted. -/
def distinct (seen : Locations) : List String → List String
  | [] => []
  | x :: xs =>
    if seen.contains x then distinct seen xs else x :: distinct (seen.insert x) xs

abbrev Groups := Map (List Node)

def add (n : Node) (groups : Groups) : Groups :=
  groups.insert n.packageName (n :: groups[n.packageName]?.getD [])

def index (s : Scope) : Groups :=
  (s.tree.all.filter s.accepts).foldr add {}

def versions (groups : Groups) (name : String) :=
  distinct {} ((groups[name]?.getD []).map (·.version))

def fields (s : Scope) (groups : Groups) : Json.Fields :=
  -- Dedupe can hoist a dependency before deleting its last nested
  -- copy. Arborist keeps that packageName bucket in insertion order.
  -- Only the current, filtered inventory contributes any versions.
  let names := distinct {} (s.priorNames ++ s.tree.all.map (·.packageName))
  names.filterMap fun name =>
    let values := versions groups name
    if values.isEmpty then none else some (name,Json.arr (values.map Json.str))

def payload (s : Scope) : Json := Json.object (fields s (index s))

def request (base : String) : Request :=
  {url := joinUrl base endpoint,headers := [("content-encoding","gzip")],cache := false}

/-- An audit is a query, including in preview mode. It cannot be used to
    dispatch an arbitrary write. Only the fixed endpoint receives the body. -/
def query {m : Type → Type} [Monad m] {α : Type} (enabled offline : Bool)
    (base : String) (s : Scope) (send : Request → ByteArray → m α) : m (Option α) := do
  if !enabled || offline || s.tree.nodes.size ≤ 1 then return none
  let body := payload s
  if body.fields.isEmpty then return none
  return some (← send (request base) body.render.toUTF8)

def advisories (data : Json) : Except String (List (String × Json)) := do
  let mut out := #[]
  for (name,items) in Package.Update.entries data do
    let .arr values := items | throw "advisories is not iterable"
    for advisory in values do
      if advisory == .null then throw "Cannot read properties of null (reading 'id')"
      out := out.push (name,advisory)
  return out.toList

end Vnpm.Audit.Bulk
