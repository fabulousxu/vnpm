import Vnpm.Graph.Validity
import Vnpm.Graph.OverrideSet
import Vnpm.Graph.Extension
import Vnpm.Graph.Location
import Vnpm.Config.Workspaces
import Vnpm.Lockfile.Load
import Std.Data.HashMap

namespace Vnpm.Graph

open Config

abbrev Map (α : Type) := Std.HashMap String α
abbrev Error := Lockfile.Error

structure Options where
  root : String
  home : String
  installLinks : Bool := false
  legacyPeerDeps : Bool := false
  global : Bool := false
  workspaces : List (String × String) := []
  extension : Extension.Settings := {}
  extensionHost : Option Extension.Host := none
  linked : Bool := false
  deriving Repr

structure Node where
  location : String
  name : String
  path : String
  realpath : String
  pkg : Json
  link : Option String := none
  linkVersion : Option String := none
  resolved : String := ""
  integrity : String := ""
  inStore : Bool := false
  dummy : Bool := false
  error : Option Error := none
  /-- The requester of a failed fetch. Hoisting can place a failed node
      above its requester, so its parent is not sufficient evidence. -/
  requiredBy : Option String := none
  parent : Option String := none
  fsParent : Option String := none
  globalTop : Bool := false
  search : List String := []
  workspace : Bool := false
  synthesized : Bool := false
  deps : List Dependency := []
  overridePath : Option OverrideSet.Path := none
  overridden : Bool := false
  extensionApplied : Option Json := none
  moduleApplied : Option Json := none
  deriving Repr

namespace Node

def isRoot (n : Node) := n.location.isEmpty
def isLink (n : Node) := n.link.isSome
def target (n : Node) := n.link.getD n.location
def isTop (n : Node) := n.parent.isNone || n.globalTop
def resolveParent (n : Node) := n.parent <|> n.fsParent
def version (n : Node) := n.linkVersion.getD (n.pkg.text "version")
def packageName (n : Node) := n.pkg.text "name"

def pkgid (n : Node) : String :=
  let display := if n.isRoot && !n.packageName.isEmpty then n.packageName else n.name
  let alias := if !n.isRoot && !n.packageName.isEmpty && n.name != n.packageName then
      "npm:" ++ n.packageName ++ "@"
    else ""
  display ++ "@" ++ alias ++ n.pkg.text "version"

def candidate (n : Node) : Candidate :=
  { name := n.name, version := n.version, realpath := n.realpath, resolved := n.resolved
    isLink := n.isLink, workspace := n.workspace, saved := ((n.pkg.get "_requested").get "saveSpec").string? }

def origin (n : Node) (opts : Options) (lock : Map Json) : Origin :=
  { ctx := ⟨n.realpath, opts.home⟩, installLinks := opts.installLinks, resolved := n.resolved
    locked := lock[n.location]?.getD .null }

def create (root location : String) (pkg : Json) (target : Option String := none) : Node :=
  let path := Path.absolute root location
  let realpath := target.map (Path.absolute root) |>.getD path
  let resolved := if target.isSome then "file:" ++ Path.relative (Path.parent path) realpath else ""
  { location, name := Workspaces.folderName path, path, realpath, pkg, link := target, resolved }

/-- An ancestor can enclose a package without installing it directly.
    Only a direct node_modules slot produces a parent/child relation. -/
def withAncestors (n : Node) (opts : Options) (ancestors : List String) : Node :=
  let nearest := ancestors.head?
  let parent := nearest.filter (fun loc => Location.dependency loc n.name == n.location)
  { n with parent, fsParent := if parent.isSome then none else nearest
           globalTop := opts.global && parent == some "", search := n.location :: ancestors }

def nonLink? (nodes : Map Node) (loc : String) : Option String := do
  let ancestor ← nodes[loc]?
  guard (!ancestor.isLink)
  return loc

def place (n : Node) (opts : Options) (nodes : Map Node) : Node :=
  n.withAncestors opts (if n.isRoot then [] else
    (Path.ancestors n.path).tail.filterMap fun path =>
      nonLink? nodes (Path.relative opts.root path))

/-- Only lexical directories can be reused. Whether they contain a package
    or a link must be checked against the current inventory on every move. -/
def directories (key : String × String) :=
  (Path.ancestors key.2).tail.map (Path.relative key.1)

abbrev DirectoryCache :=
  Std.DHashMap (String × String) fun key => {dirs : List String // dirs = directories key}

def placeCached (n : Node) (opts : Options) (nodes : Map Node)
    (previous fresh : DirectoryCache) : Node × DirectoryCache :=
  if n.isRoot then (n.withAncestors opts [], fresh)
  else
    let key := (opts.root, n.path)
    let dirs := match previous.get? key with
      | some hit => hit
      | none => ⟨directories key, rfl⟩
    (n.withAncestors opts (dirs.val.filterMap (nonLink? nodes)), fresh.insert key dirs)

def declare (n : Node) (opts : Options) : Except Error Node := do
  if n.isLink then return { n with deps := [] }
  let scope : Scope := {
    top := n.isTop, globalTop := n.globalTop, inStore := n.inStore
    legacyPeerDeps := opts.legacyPeerDeps, workspaces := if n.isRoot then opts.workspaces else [] }
  match Dependency.collect n.pkg scope with
  | .error msg => throw ⟨"", msg⟩
  | .ok deps => return { n with deps }

end Node

structure Edge extends Dependency where
  src : String
  dest : Option String
  problem : Option Problem
  errors : List (String × Package.Spec.Error) := []
  overridePath : Option OverrideSet.Path := none
  selector : Option String := none
  deriving Repr, BEq

structure Index where
  opts : Options
  order : List String
  nodes : Map Node
  slots : Std.HashMap (String × String) String
  lock : Map Json := {}
  directories : Node.DirectoryCache := {}

namespace Index

def build (opts : Options) (records : List Node) (locked : Json := .null)
    (previous : Node.DirectoryCache := {}) : Except Error Index := do
  let raw := Std.HashMap.ofList (records.map fun n => (n.location, n))
  let mut nodes : Map Node := {}
  let mut slots := ∅
  let mut directories : Node.DirectoryCache := {}
  for record in records do
    let (placed, updated) := record.placeCached opts raw previous directories
    directories := updated
    let n ← placed.declare opts
    nodes := nodes.insert n.location n
    if let some parent := n.parent then
      slots := Std.HashMap.insert slots (parent, n.name.toLower) n.location
  let mut members : Std.HashSet String := {}
  for (name, _) in opts.workspaces do
    if let some slot := slots[("", name.toLower)]? then
      if let some child := nodes[slot]? then
        if name.toLower == child.packageName.toLower then
          members := members.insert slot
        if let some dest := nodes[child.target]? then
          if name.toLower == dest.packageName.toLower then members := members.insert child.target
  let targets := nodes
  nodes := nodes.map fun loc n =>
    let linkVersion := n.link.bind fun target => targets[target]?.map Node.version
    { n with workspace := !n.isRoot && members.contains loc, linkVersion }
  return { opts, nodes, slots, directories, order := records.map (·.location), lock := Std.HashMap.ofList locked.fields }

def candidates (idx : Index) (src : Node) (d : Dependency) :=
  src.search.filterMap fun parent => idx.slots[(parent, d.key)]?

def resolve (idx : Index) (src : Node) (d : Dependency) : Option (String × Node) :=
  Location.first? (fun loc => idx.nodes[loc]?) (idx.candidates src d)

def bind (idx : Index) (src : Node) (d : Dependency) : Edge :=
  match idx.resolve src d with
  | none => { d with src := src.location, dest := none, problem := d.problem src.isTop false none }
  | some (loc, child) =>
    let o := src.origin idx.opts idx.lock
    let o := if d.original.isSome then { o with ctx.base := idx.opts.root, resolved := "" } else o
    let v := d.validate o child.candidate
    let localChild := child.parent == some src.location
    { d with src := src.location, dest := some loc, problem := d.problem src.isTop localChild (some v)
             errors := v.errors }

end Index

structure Flags where
  extraneous : Bool := false
  dev : Bool := false
  optional : Bool := false
  devOptional : Bool := false
  peer : Bool := false
  deriving DecidableEq, Repr, Inhabited

structure Tree extends Index where
  outgoing : Map (List Edge)
  incoming : Map (List Edge)
  flags : Map Flags := {}

namespace Tree

def reverseEdges (idx : Index) (outgoing : Map (List Edge)) : Map (List Edge) := Id.run do
  let mut incoming : Map (List Edge) := {}
  for loc in idx.order do
    for edge in outgoing[loc]?.getD [] do
      if let some dest := edge.dest then
        incoming := incoming.alter dest (fun xs => some (edge :: xs.getD []))
  return incoming.map fun _ edges => edges.reverse

def connect (idx : Index) : Tree :=
  let outgoing := idx.nodes.map fun _ n => n.deps.map (idx.bind n)
  { idx with outgoing, incoming := reverseEdges idx outgoing }

def build (opts : Options) (records : List Node) (locked : Json := .null)
    (previous : Node.DirectoryCache := {}) : Except Error Tree :=
  connect <$> Index.build opts records locked previous

def node? (t : Tree) (loc : String) := t.nodes[loc]?
def edgesOut (t : Tree) (loc : String) := t.outgoing[loc]?.getD []
def edgesIn (t : Tree) (loc : String) := t.incoming[loc]?.getD []
def flagsAt (t : Tree) (loc : String) := t.flags[loc]?.getD {}
def all (t : Tree) := t.order.filterMap t.node?

end Tree

end Vnpm.Graph
