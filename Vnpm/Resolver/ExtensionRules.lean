import Vnpm.Package.Extensions
import Vnpm.Resolver.Mutation

namespace Vnpm.Resolver.ExtensionRules

open Graph Package.Extensions

def rules (tree : Tree) : Except Graph.Error Table :=
  compile ((tree.node? "").bind (·.pkg.get? "packageExtensions"))

def stale (table : Table) (n : Node) : Bool :=
  !n.isRoot && !n.workspace && !n.isTop &&
    (n.extensionApplied.isSome || table.wouldMatch n.packageName n.version)

def sameHash (locked : Option Json) (hash : Option String) : Bool :=
  match locked, hash with
  | none, none => true
  | some (.str old), some current => old == current
  | _, _ => false

/-- The lock holds effective manifests. A new rule set must never be
    applied a second time to already-extended dependency fields. -/
def refresh (tree : Tree) (table : Table) (lock : Lockfile.State) (hash : Option String) :
    Except Graph.Error Tree := do
  if !lock.loaded || sameHash lock.extensions hash then return tree
  let affected := tree.all.filter (stale table)
  Mutation.remove tree (.ofList (affected.map (·.location)))

def ignored (kind name : String) : String × String :=
  let field := if kind == "npm-extension" then ".npm-extension" else kind
  (kind, s!"\"{field}\" in workspace {name} is ignored; it is only honored at the workspace root")

def matched (name version : String) : String × String :=
  ("packageExtensions", s!"selector matches workspace package {name}@{version}; " ++
    "edit its package.json directly instead of using packageExtensions")

def notes (table : Table) (tree : Tree) : List (String × String) := Id.run do
  if table.raw.isNone then return []
  let mut warnings := []
  for n in tree.all do
    if !n.workspace || n.isLink then continue
    if (n.pkg.get? "packageExtensions").isSome then
      warnings := ignored "packageExtensions" n.name :: warnings
    if table.wouldMatch n.name n.version then
      warnings := matched n.name n.version :: warnings
  return warnings.reverse

end Vnpm.Resolver.ExtensionRules
