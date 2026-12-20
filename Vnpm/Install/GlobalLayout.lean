import Vnpm.Install.BinLinks

namespace Vnpm.Install.GlobalLayout

open Config Graph BinLinks

def selfRequest (args : List String) :=
  args.find? (fun a => a == "npm" || a.startsWith "npm@")

/-- A global update of npm checks npm's new version against its own
    requirement. Ordinary dependency checks use the running version. -/
def selfAllowed (pkg : Json) (node : String) (force : Bool) :=
  force || Package.Platform.engineOk pkg (pkg.text "version") node

/-- A global executable points to the slot under lib/node_modules,
    including when the package in that slot is itself a link. -/
def owns (slot destination current : String) :=
  let actual := Path.absolute (Path.parent destination) current
  actual == slot || actual.startsWith (slot ++ "/")

def mayWrite (slot destination : String) (occupied : Bool) (link : Option String) (force : Bool) :=
  force || !occupied || link.any (owns slot destination)

def isBin (rel : String) :=
  match rel.splitOn "/" with
  | ["bin",name] => Archive.safePart name && name.toLower != ".git"
  | _ => false

/-- New installations never create man links. bin-links/get-paths still
    includes legacy paths when every element has a numeric section. -/
def manualPage (raw : Json) : Option (String × String) := do
  let path ← raw.string?
  let name ← (path.splitOn "/").getLast?
  let stem := if name.endsWith ".gz" then (name.dropEnd 3).toString else name
  let parts := stem.splitOn "."
  let sect ← parts.getLast?
  if !Archive.safePart name || (String.intercalate "." parts.dropLast).isEmpty ||
      sect.isEmpty || !sect.toList.all Char.isDigit then none
  return (sect,name)

def manualPages (pkg : Json) : List (String × String) :=
  ((pkg.get "man").items.mapM manualPage).getD []

def top (root : String) (t : Tree) (n : Node) :=
  t.opts.global && n.globalTop && n.parent == some "" &&
    n.location == Location.dependency "" n.name && Materialize.writable n &&
    n.path == Path.absolute root ("lib/" ++ n.location)

def external (root : String) (t : Tree) (n : Node) (allowed : List String) :=
  top root t n && n.isLink && allowed.contains n.realpath

def relativeScript (origin source : String) : Option String := do
  let rel := Path.relative origin source
  if !safe rel then none
  return rel

def directories (ctx : Package.Spec.Context) (args : List String) : List String :=
  args.filterMap fun arg => do
    let .ok spec := Package.Spec.parse ctx arg | none
    let .path file := spec.source | none
    guard (!file.archive)
    return file.fetch

end Vnpm.Install.GlobalLayout
