import Vnpm.Resolver.Ideal
import Vnpm.SemVer.Relations

namespace Vnpm.Resolver.Patches

open Graph Package Config

structure Selector where
  key : String
  name : String
  spec : Option String
  path : Json
  deriving Repr, BEq

def selector (key : String) (path : Json) : Selector :=
  let split := (key.drop 1).toString.splitOn "@"
  let name := (key.take 1).toString ++ split.headD ""
  let spec := if split.length == 1 then none else some (String.intercalate "@" split.tail)
  ⟨key, name, spec, path⟩

def selectors (pkg : Json) :=
  (Update.entries (pkg.get "patchedDependencies")).map (fun (key, path) => selector key path)

def Selector.exact (s : Selector) (name version : String) :=
  s.name == name && s.spec.any fun raw =>
    (SemVer.valid raw).any (fun v => SemVer.valid version true == some v)

def Selector.range? (s : Selector) (name version : String) : Option (Selector × SemVer.Range) := do
  guard (s.name == name)
  let spec ← s.spec
  guard (!spec.isEmpty && (SemVer.valid spec).isNone)
  let range ← SemVer.Range.parse spec true
  guard (range.satisfies version)
  return (s, range)

def ambiguous (name version prior next : String) : Graph.Error :=
  ⟨"EPATCHAMBIGUOUS", s!"Ambiguous patch selectors for {name}@{version}: " ++
    s!"\"{prior}\" and \"{next}\" overlap but neither " ++
    s!"is a subset. Add an exact \"{name}@{version}\" entry to disambiguate."⟩

/-- Compare candidates in declaration order, retaining the later member
    of an equivalent pair. Incomparable ranges fail before examining the tail. -/
def pick (name version : String) (best : Selector × SemVer.Range) :
    List (Selector × SemVer.Range) → Except Graph.Error Selector
  | [] => .ok best.1
  | candidate :: rest =>
    if candidate.2.subset best.2 then pick name version candidate rest
    else if best.2.subset candidate.2 then pick name version best rest
    else .error (ambiguous name version best.1.key candidate.1.key)

def choose (rules : List Selector) (name version : String) : Except Graph.Error (Option Selector) := do
  if let some exact := rules.find? (·.exact name version) then return some exact
  let ranges := rules.filterMap (·.range? name version)
  if let first :: rest := ranges then return some (← pick name version first rest)
  return rules.find? (fun s => s.name == name && s.spec.isNone)

def escapeError (path : String) : Graph.Error :=
  ⟨"EPATCHUNSAFE", "patch path escapes the project: " ++ path⟩

def missing (path : String) : Graph.Error :=
  ⟨"EPATCHNOTFOUND", "patch file not found: " ++ path⟩

def internal (root path : String) : Bool :=
  let rel := Path.relative root path
  !rel.isEmpty && !rel.startsWith ".." && !rel.startsWith "/" && !path.contains '\x00'

def validate (root path : String) : Except Graph.Error String :=
  let abs := Path.absolute root path
  if internal root abs then .ok abs else .error (escapeError path)

structure Patch where
  path : String
  integrity : String
  content : ByteArray

def Patch.json (p : Patch) : Json :=
  .obj [("path", .str p.path), ("integrity", .str p.integrity)]

structure Plan where
  byLocation : Graph.Map Patch := {}
  byPath : Graph.Map Patch := {}
  removed : Locations := {}
  dropped : List Selector := []

def dropRecords (table : Graph.Map Patch) (ignored : List String) : Graph.Map Patch :=
  ignored.foldl (fun acc loc => acc.erase loc) table

def Plan.applyRoot (p : Plan) (pkg : Json) : Json :=
  if p.dropped.isEmpty then pkg
  else
    let updated := p.dropped.foldl (fun a s => a.erase s.key) (pkg.get "patchedDependencies")
    if updated.fields.isEmpty then pkg.erase "patchedDependencies" else pkg.set "patchedDependencies" updated

def removalNotice (s : Selector) : String :=
  s!"Removing patch entry \"{s.key}\" for uninstalled {s.name}; left {Inspect.asString s.path} in place."

def registryEdge (opts : Graph.Options) (edge : Edge) : Except Graph.Error Bool := do
  if edge.spec.isEmpty then return true
  let spec ← (Spec.parse ⟨opts.root, opts.home⟩ edge.spec).mapError fun e => ⟨e.code, e.message⟩
  return spec.registry

def nonRegistry (name version key : String) : Graph.Error :=
  ⟨"EPATCHNONREGISTRY", s!"Cannot patch non-registry dependency {name}@{version} " ++
    s!"(selector \"{key}\"). Only registry dependencies can be patched."⟩

def workspaceError (name : String) : Graph.Error :=
  ⟨"EPATCHWORKSPACE", "patchedDependencies is only supported in the root package.json, " ++
    s!"but was found in workspace \"{name}\". Move the entry to the root."⟩

def validateTarget (t : Tree) (n : Node) (s : Selector) : Except Graph.Error Unit := do
  for e in t.edgesIn n.location do
    if !(← registryEdge t.opts e) then
      throw (nonRegistry n.name n.version s.key)

def unusedError (rules : List Selector) : Graph.Error :=
  let lines := rules.map (fun s => "  " ++ s.key ++ " -> " ++ Inspect.asString s.path)
  ⟨"EPATCHUNUSED", "The following patches were registered but matched no installed package:\n" ++
    String.intercalate "\n" lines ++ "\nUse --allow-unused-patches to install anyway."⟩

def finish (plan : Plan) (unused : List Selector) (rm : List String) (allow : Bool) :
    Except Graph.Error Plan :=
  let (dropped, remaining) := unused.partition (fun s => rm.contains s.name)
  if !allow && !remaining.isEmpty then .error (unusedError remaining)
  else .ok {plan with dropped}

abbrev Read (m : Type → Type) := String → String → m (Except Graph.Error Patch)

def resolve {m : Type → Type} [Monad m] (t : Tree) (read : Read m) (rm : List String)
    (allow := false) (onDrop : List Selector → m Unit := fun _ => pure ()) :
    ExceptT Graph.Error m Plan := do
  let some root := t.node? "" | throw ⟨"", "missing root for patches"⟩
  let rules := selectors root.pkg
  let mut plan : Plan := {}
  let mut used : Locations := {}
  for n in t.all do
    if n.workspace then
      if !(selectors n.pkg).isEmpty then
        throw (workspaceError n.name)
      continue
    if n.isRoot then continue
    let some s ← ExceptT.mk (pure (choose rules n.name n.version)) | do
      if t.lock[n.location]?.any (fun doc => Update.truthy (doc.get "patched")) then
        plan := {plan with removed := plan.removed.insert n.location}
      continue
    ExceptT.mk (pure (validateTarget t n s))
    let some path := s.path.string? | throw ⟨"ERR_INVALID_ARG_TYPE", "Expected a string patch path"⟩
    let absolute ← ExceptT.mk (pure (validate t.opts.root path))
    let patch ← match plan.byPath[path]? with
      | some p => pure p
      | none => ExceptT.mk (read path absolute)
    plan := {plan with
      byLocation := plan.byLocation.insert n.location patch,
      byPath := plan.byPath.insert path patch}
    used := used.insert s.key
  let unused := rules.filter (fun s => !used.contains s.key)
  liftM (onDrop (unused.filter (fun s => rm.contains s.name)))
  ExceptT.mk (pure (finish plan unused rm allow))

end Vnpm.Resolver.Patches
