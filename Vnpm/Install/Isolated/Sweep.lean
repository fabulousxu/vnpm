import Vnpm.Install.Isolated.Plan

namespace Vnpm.Install.Isolated

open Graph Config

structure Kept where
  names : Locations := {}
  bins : Locations := {}

structure Sweep where
  keys : Locations := {}
  directories : Graph.Map Kept := {}

def modules (owner : String) := Location.join owner "node_modules"

/-- Directory names are computed separately from the keep sets. A workspace
    that lost its last dependency still needs its old entries removed. -/
def sweep (l : Layout) (f : Filter) : Sweep := Id.run do
  let mut dirs : Graph.Map Kept := {}
  let mut keys : Locations := {}
  if f.names.isEmpty || f.includeRoot then dirs := dirs.insert (modules "") {}
  for loc in l.view.members do
    let some n := l.view.tree.node? loc | continue
    if f.allows n.packageName || f.allows (package n) then dirs := dirs.insert (modules loc) {}
  for e in l.all do
    if e.kind == .store then
      if let some key := l.keys[e.origin]? then keys := keys.insert key
      continue
    if e.kind == .undeclared then continue
    let some n := l.view.tree.node? e.origin | continue
    let some (owner,name) := slot l e | continue
    if owner.startsWith "node_modules/.store/" then continue
    let dir := modules owner
    if !f.names.isEmpty && !dirs.contains dir then continue
    let kept := dirs[dir]?.getD {}
    let bins := (Package.bins n.pkg).foldl (fun acc b => acc.insert b.1) kept.bins
    dirs := dirs.insert dir ⟨kept.names.insert name,bins⟩
  return ⟨keys,dirs⟩

inductive Existing where
  | directory (packageJson : Bool)
  | link (target : String)
  | other

/-- Follow no links during removal. Only the lexical target of a link
    participates in ownership, just as for the linked npm sweep. -/
def orphan (root path : String) (valid : Locations) (name : String) (existing : Existing) : Bool :=
  !valid.contains name && !name.startsWith "." && BinLinks.safe name &&
    match existing with
    | .directory present => present
    | .link target => (Path.absolute (Path.parent path) target).startsWith (root ++ "/")
    | .other => false

def binBase (name : String) :=
  if name.endsWith ".cmd" || name.endsWith ".ps1" then (name.dropEnd 4).toString else name

def staleBin (kept : Kept) (name : String) (present : Bool) :=
  !kept.bins.contains (binBase name) || !present

end Vnpm.Install.Isolated
