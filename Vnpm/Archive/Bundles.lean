import Vnpm.Archive.Packlist
import Vnpm.Graph.Walk

namespace Vnpm.Archive.Bundles

open Graph

/-- Caller-provided bundle targets carry their own packlist rules.
    Workspaces are an observation of the caller's Map, which may differ
    from the on-disk package's workspace patterns. -/
structure Supplied where
  workspaces : Bool
  members : List (Node × Bool)

/-- npm-packlist starts at the explicit bundle list. A bundled package
    contributes its production and optional dependencies, even if hoisted. -/
def names (src : Node) : List String :=
  if src.isRoot then (src.pkg.get "bundleDependencies").items.filterMap Json.string?
  else ["dependencies", "optionalDependencies"].flatMap fun key =>
    (src.pkg.get key).fields.map Prod.fst

def eligible (t : Tree) (e : Edge) : Bool :=
  !e.kind.isPeer && e.kind != .dev &&
    (t.node? e.src).any (fun src => (names src).any (slotKey · == e.indexKey))

/-- Link targets participate in reachability but do not contribute files at
    their source location solely by being linked. Files use the installed slot. -/
def selected (t : Tree) (seen : Locations) (n : Node) : Bool :=
  !n.isRoot && (t.edgesIn n.location).any fun e =>
    e.dest == some n.location && seen.contains e.src && eligible t e

def plan (t : Tree) : Except Graph.Error (List Node) := do
  let seen ← Walk.reachable t [""] (eligible t)
  return t.all.filter (selected t seen)

def allowed (loc : String) : Bool :=
  let parts := loc.splitOn "/"
  safePath parts && !parts.any (fun s => [".git", ".npmrc"].contains s.toLower)

/-- Authorize both the published name and the physical package root.
    An external link is never a license to archive an arbitrary directory. -/
def directory (n : Node) : Except String String :=
  if allowed n.location && allowed n.target then .ok n.target
  else .error ("unsafe bundled package path: " ++ n.location)

def path (slot file : String) : Except String String :=
  let name := Location.join slot file
  if allowed slot && Packlist.safeName file && allowed name then .ok name
  else .error ("invalid bundled member: " ++ name)

end Vnpm.Archive.Bundles
