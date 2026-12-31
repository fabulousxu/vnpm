import Vnpm.Package.Dependencies
import Vnpm.Resolver.Candidate
import Vnpm.Resolver.WorkspaceLog

namespace Vnpm.Resolver.Requests

open Graph Package

structure Change where
  add : List String := []
  remove : List String := []
  updateAll : Bool := false
  update : List String := []
  saveType : Option Dependencies.SaveType := none
  saveBundle : Bool := false
  targets : List String := [""]
  workspaces : List String := []
  includeRoot : Bool := false
  deriving Repr

def Change.mutates (c : Change) :=
  !c.add.isEmpty || !c.remove.isEmpty || c.updateAll || !c.update.isEmpty

/-- Keep the input graph for the initial scan only when declarations
    are about to change. Named updates use the unmodified project. -/
def Change.beforeEdit (c : Change) (s : Settings) (tree : Tree) : Option Tree :=
  if c.add.isEmpty && c.remove.isEmpty && s.replacements.isEmpty then none else some tree

def Change.select (c : Change) (tree : Tree) : Change × List (String × String) := Id.run do
  if c.workspaces.isEmpty then return (c, [])
  if tree.opts.workspaces.isEmpty then
    let targets := if c.includeRoot then [""] else []
    return ({c with targets}, [(WorkspaceLog.category, WorkspaceLog.empty)])
  let mut targets := []
  let mut notes := []
  for name in c.workspaces do
    let some (_, path) := tree.opts.workspaces.find? (·.1 == name) | do
      notes := (WorkspaceLog.category, WorkspaceLog.absent name) :: notes
      continue
    let loc := Config.Path.relative tree.opts.root path
    if tree.nodes.contains loc then targets := loc :: targets
    else notes := (WorkspaceLog.category, WorkspaceLog.missing name) :: notes
  targets := targets.reverse ++ (if c.includeRoot then [""] else [])
  return ({c with targets}, notes.reverse)

def badName (update : Bool) (parsed : Option String) : Graph.Error :=
  let name := parsed.getD (if update then "undefined" else "<pkg>")
  let kind := if update then "Update" else "Remove"
  let action := if update then "update" else "rm"
  let code := if update then "EUPDATEARGS" else "ERMARGS"
  ⟨code, kind ++ " arguments must only contain package names, eg:\n    npm " ++ action ++ " " ++ name⟩

def checkName (ctx : Spec.Context) (raw : String) (update : Bool) : Except Graph.Error Unit := do
  let arg ← (Spec.parse ctx raw).mapError fun e => ⟨e.code, e.message⟩
  if arg.request.name != some raw then throw (badName update arg.request.name)

def validate (ctx : Spec.Context) (c : Change) : Except Graph.Error Unit := do
  if !c.updateAll then
    for name in c.update do checkName ctx name true
  for name in c.remove do checkName ctx name false

def resolvedSpec (target : Node) (p : Spec.Result) (doc : Json) : Except Graph.Error (String × String) := do
  let name := p.request.name.getD (doc.text "name")
  if name.isEmpty && p.type == "tag" then throw ⟨"", "Package name missing from manifest"⟩
  if p.type == "tag" then
    let version := doc.text "version"
    if version.isEmpty then throw ⟨"EINCOMPLETEMANIFEST", "incomplete manifest for " ++ name ++ ", missing version"⟩
    return (doc.text "name" name, version)
  if let .path localSpec := p.source then
    return (name, "file:" ++ Config.Path.relative target.realpath localSpec.fetch)
  return (name, p.request.rawSpec)

def deferred (arg : Spec.Result) :=
  arg.request.name.isNone || arg.type == "tag" || arg.type == "directory"

def resolveAdd {m : Type → Type} [Monad m] (fetch : Candidate.Fetch m)
    (target : Node) (arg : Spec.Result) : ExceptT Graph.Error m (String × String) := do
  let mut doc := Json.null
  if arg.request.name.isNone || arg.type == "tag" then
    let request := {spec := arg, root := target.isRoot || target.workspace, owner := target.location,
                    link := false, full := false : Candidate.Request}
    doc ← ExceptT.mk (fetch request)
  ExceptT.mk (pure (resolvedSpec target arg doc))

/-- Arborist starts all additions together. Named constraints are appended
    synchronously, before additions that await a manifest or realpath. -/
def resolveAdds {m : Type → Type} [Monad m] (fetch : Candidate.Fetch m) (ctx : Spec.Context)
    (target : Node) (raw : List String) : ExceptT Graph.Error m (List (String × String)) := do
  let args ← ExceptT.mk (pure ((raw.mapM (Spec.parse ctx)).mapError fun e => ⟨e.code, e.message⟩))
  let (later, immediate) := args.partition deferred
  (immediate ++ later).mapM (resolveAdd fetch target)

structure Prepared where
  tree : Tree
  settings : Settings
  warnings : List String := []
  missingName : Bool := false
  resolvedAdd : List EdgeId := []

/-- Only real add requests are dereferenced again by saveIdealTree.
    Forced replacements and existing explicit edges have separate origins. -/
def namedAdds (loc : String) (specs : List (String × String)) : List EdgeId :=
  (specs.filter (!·.1.isEmpty)).map fun r => (loc,r.1)

def edit (tree : Tree) (target : Node) (change : Change) (specs : List (String × String)) :
    Except Graph.Error (Tree × List String) := do
  let pkg := Dependencies.remove target.pkg change.remove
  let result := Dependencies.add pkg specs change.saveType change.saveBundle
  -- Existing link nodes retain the manifest snapshot they were created with.
  let nodes := tree.all.map fun n =>
    if n.location == target.location then {n with pkg := result.pkg} else n
  let next ← Tree.build tree.opts nodes (.obj tree.lock.toList)
  return (next, result.warnings)

/-- An external directory's file: spec is relative to its own requester.
    Reusing a workspace's spelling at a different depth can point outside
    the project at an unrelated package. -/
def external (root : String) (target : Node) (spec : String) : Bool := Id.run do
  if !spec.startsWith "file:" then return false
  let path := Config.Path.absolute target.realpath (spec.drop 5).toString
  let rel := Config.Path.relative root path
  return rel == ".." || rel.startsWith "../"

def additionsFor (root : String) (target : Node) (own shared : List (String × String)) :=
  if own.any (fun pair => external root target pair.2) then own else shared

def memberPath (opts : Graph.Options) (target : Node) (spec : String) : Bool :=
  spec.startsWith "file:" &&
    opts.workspaces.any (fun (_, path) => path == Config.Path.absolute target.realpath (spec.drop 5).toString)

/-- With the concurrent actual-tree scan, known workspace realpaths
    resolve before the next requester's manifest. Its own relative spelling
    is observable, unlike directory additions that finish as a group. -/
def groupSpecs (scan : Bool) (opts : Graph.Options) (target : Node)
    (own shared : List (String × String)) :=
  if scan && own.any (fun p => memberPath opts target p.2) then own
  else additionsFor opts.root target own shared

/-- Apply all requests in memory. A missing workspace or invalid
    argument does not expose a partial tree. -/
def prepare {m : Type → Type} [Monad m] (fetch : Candidate.Fetch m) (tree : Tree)
    (settings : Settings) (ctx : Spec.Context) (change : Change) : ExceptT Graph.Error m Prepared := do
  ExceptT.mk (pure (validate ctx change))
  let mut tree := tree
  let mut warnings := []
  let mut explicit := settings.explicit
  let mut missingName := false
  let mut resolvedAdd := []
  if !change.add.isEmpty || !change.remove.isEmpty then
    -- Arborist resolves additions for all selected workspaces into a
    -- shared list. The final relative specification wins for duplicate
    -- names. Keep ownership separately for the explicit edge set.
    let mut additions := #[]
    for loc in change.targets do
      let some target := tree.node? loc | throw ⟨"EWORKSPACES", "Missing workspace " ++ loc⟩
      let specs ← resolveAdds fetch ctx target change.add
      additions := additions.push (loc, specs)
    -- An absent name becomes the JS property key "undefined" during
    -- resolution. Save still needs the original (absent) edge name.
    let specs := additions.toList.flatMap Prod.snd
    missingName := specs.any (·.1.isEmpty)
    let normalize := fun (pair : String × String) =>
      (if pair.1.isEmpty then "undefined" else pair.1, pair.2)
    let shared := specs.map normalize
    for (loc, specs) in additions do
      let some target := tree.node? loc | throw ⟨"EWORKSPACES", "Missing workspace " ++ loc⟩
      let args := groupSpecs settings.workspacePaths tree.opts target (specs.map normalize) shared
      let (next, notes) ← ExceptT.mk (pure (edit tree target change args))
      tree := next
      warnings := warnings ++ notes
      resolvedAdd := resolvedAdd ++ namedAdds loc specs
    explicit := explicit ++ resolvedAdd
  -- A forced audit fix is specific to one project root or workspace.
  -- It cannot use the shared additions list above.
  for patch in settings.replacements do
    let some target := tree.node? patch.location |
      throw ⟨"EWORKSPACES","Missing project " ++ patch.location⟩
    if !(target.isRoot || target.workspace) || !(tree.edgesOut target.location).any (·.name == patch.name) then
      throw ⟨"EAUDIT","Refusing to change an undeclared project dependency"⟩
    let (next,notes) ← ExceptT.mk (pure (edit tree target {} [(patch.name,patch.version)]))
    tree := next
    warnings := warnings ++ notes
    explicit := explicit ++ [(patch.location,patch.name)]
  let names := if change.updateAll then [] else change.update
  let settings := {settings with
    requested := change.mutates, targets := change.targets, explicit, placement.updateNames := names}
  return ⟨tree, settings, warnings, missingName, resolvedAdd⟩

end Vnpm.Resolver.Requests
