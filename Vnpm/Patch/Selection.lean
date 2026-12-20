import Vnpm.Patch.Catalog

namespace Vnpm.Patch.Selection

open Graph Package Resolver.Patches

structure Release where
  name : String
  version : String
  deriving BEq, Repr

def Release.key (r : Release) := r.name ++ "@" ++ r.version

def nonRegistry (label : String) : Graph.Error :=
  ⟨"EPATCHNONREGISTRY","Cannot patch non-registry dependency \"" ++ label ++ "\". " ++
    "Only registry dependencies can be patched; edit the source directly."⟩

def installed (t : Tree) (name : String) :=
  t.all.filter fun n => n.name == name && !n.isRoot && !n.version.isEmpty

def ambiguous (t : Tree) (name : String) (versions : List String) : Graph.Error :=
  let lines := versions.map fun v =>
    let fromWhere : Option String := do
      let n ← (installed t name).find? (·.version == v)
      let e ← (t.edgesIn n.location).head?
      guard (!e.src.isEmpty)
      return e.src
    "  " ++ name ++ "@" ++ v ++ "  (via " ++ fromWhere.getD "(root)" ++ ")"
  ⟨"EPATCHAMBIGUOUS", "Multiple versions of \"" ++ name ++ "\" are installed:\n" ++
    String.intercalate "\n" lines ++ "\nRe-run with an exact selector, e.g. \"npm patch add " ++
    name ++ "@" ++ versions.headD "" ++ "\"."⟩

/-- The same version may be installed at more than one location. A
    non-registry edge to any copy excludes that version. -/
def allRegistry (t : Tree) (r : Release) : Except Graph.Error Bool := do
  let versions := (installed t r.name).filter (·.version == r.version)
  let edges := versions.flatMap (fun n => t.edgesIn n.location)
  return (← edges.mapM (registryEdge t.opts)).all id

def checked (t : Tree) (r : Release) : Except Graph.Error Release := do
  if !(← allRegistry t r) then throw (nonRegistry r.key)
  return r

/-- None requests registry resolution of an explicit unmatched range. -/
def add (t : Tree) (spec : Spec.Result) : Except Graph.Error (Option Release) := do
  let name := spec.request.name.getD "undefined"
  let versions := ((installed t name).map (·.version)).eraseDups
  let explicit := !["","*","latest"].contains spec.request.rawSpec
  let mut choices := versions
  if explicit then
    let raw := spec.fetch?.getD ""
    if let some exact := SemVer.valid raw then return some (← checked t ⟨name,exact⟩)
    let range := SemVer.Range.parse raw
    choices := versions.filter fun v => range.any (·.satisfies v)
    if choices.isEmpty then return none
  match choices with
  | [] => throw ⟨"EPATCHNOTINSTALLED", s!"No installed version of \"{name}\" found. " ++
      "Run \"npm install\" first, or pass an explicit version."⟩
  | [v] => return some (← checked t ⟨name,v⟩)
  | _ => throw (ambiguous t name choices)

def update (rules : List Selector) (spec : Spec.Result) : Except Graph.Error Selector := do
  let name := spec.request.name.getD "undefined"
  if let some old := Catalog.requested spec then
    let key := name ++ "@" ++ old
    let some rule := rules.find? (fun r => r.key == key && Update.truthy r.path) |
      throw ⟨"EPATCHNOTFOUND","no patch registered for " ++ key⟩
    return rule
  let options := rules.filter (·.name == name)
  match options with
  | [] => throw ⟨"EPATCHNOTFOUND",s!"no patch to update for \"{name}\""⟩
  | [s] => return s
  | first :: _ =>
    let lines := String.join (options.map fun s => "  " ++ s.key ++ "\n")
    throw ⟨"EPATCHAMBIGUOUS", "multiple patches match \"" ++ name ++ "\":\n" ++ lines ++
      "Re-run with an explicit selector, e.g. \"npm patch update " ++ first.key ++ "\"."⟩

def baseline (path : String) : Option String := do
  let file := (path.splitOn "/").getLast?.getD ""
  let s := selector (file.dropSuffix ".patch").toString .null
  SemVer.valid (← s.spec)

def candidates (t : Tree) (name : String) :=
  (((installed t name).filter (fun n => !n.workspace && !n.isLink)).map (·.version)).eraseDups

def accepts (s : Selector) (version : String) : Bool :=
  match s.spec with
  | none => true
  | some raw =>
    if let some v := SemVer.valid raw then SemVer.valid version == some v
    else raw.isEmpty || (SemVer.Range.parse raw).any (·.satisfies version)

def highest (s : Selector) (versions : List String) :=
  ((versions.filter (accepts s)).mergeSort (fun a b =>
    match SemVer.parse a,SemVer.parse b with
    | some x,some y => SemVer.cmp x y != .lt
    | some _,none => true
    | _,_ => false)).head?

def onto (s : Selector) (versions : Option (List String)) (to : String) : Except Graph.Error String := do
  if !to.isEmpty then
    let some v := SemVer.valid to | throw ⟨"EPATCHBADTO",s!"--to \"{to}\" is not a valid version"⟩
    return v
  let some installed := versions |
    throw ⟨"EPATCHSTALE",s!"could not read the lockfile for \"{s.name}\"; " ++
      "run \"npm install\" first or pass --to <new-version>"⟩
  let some v := highest s installed |
    throw ⟨"EPATCHSTALE",s!"no installed version matches the patch selector \"{s.key}\"; " ++
      "pass --to <new-version> to rebase onto a specific version"⟩
  return v

end Vnpm.Patch.Selection
