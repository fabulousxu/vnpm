import Vnpm.Install.Save
import Vnpm.Runtime.Reify
import Vnpm.Runtime.SaveLock
import Vnpm.Runtime.PackageOrder
import Vnpm.Runtime.Transaction

namespace Vnpm.Runtime.Reify

open Config CLI Graph Install Package Resolver

structure Snapshot where
  root : System.FilePath
  files : Graph.Map (Option String) := {}

def Snapshot.read (s : Snapshot) (file : String) : IO Snapshot := do
  return {s with files := s.files.insert file (← Transaction.read? s.root file)}

def Snapshot.content (s : Snapshot) (file : String) : Except Graph.Error (Option String) := do
  let some value := s.files[file]? | throw ⟨"EINSTALL", s!"Unobserved install target {file}"⟩
  return value

def Snapshot.check (s : Snapshot) : IO Unit := do
  for (rel, prior) in s.files do
    unless (← Transaction.read? s.root rel) == prior do
      throw (IO.userError s!"File changed since it was read: {s.root / rel}")

open Save (hiddenFile)

/-- Observe every possible project write before resolving packages. Never
    derive a writable manifest path from a third-party dependency. -/
def capture (ctx : Context) : IO Snapshot := do
  let root ← IO.FS.realPath ctx.config.graph.root
  Transaction.requireRoot root
  let mut s : Snapshot := {root}
  if ctx.cfg.isGlobal then return s
  for file in ["package.json", "package-lock.json", "yarn.lock", hiddenFile] do s ← s.read file
  let some raw := (s.files["package.json"]?.join) | return s
  let .ok pkg := ManifestJson.parseFile raw | return s
  let .ok opts ← graphMembers {ctx.config.graph with root := root.toString} pkg | return s
  for (_, path) in opts.workspaces do
    let loc := Path.relative root.toString path
    s ← s.read (Location.join loc "package.json")
  return s

def policy (s : Scheduled) : Save.Policy :=
  let ctx := s.ctx
  { command := ctx.cmd, dry := ctx.preview, globalMode := ctx.cfg.isGlobal
    save := ctx.settings.save, useLock := ctx.config.useLock
    updated := ctx.change.updateAll || !ctx.change.update.isEmpty }

/-- The project save phase is distinct from an unconditional hidden
    metadata refresh, including when there were no changes to write. -/
def saving (p : Save.Policy) := p.project && (p.save || p.updated)

def saveWrites (s : Scheduled) (tx : Transaction.Session) (writes : List Transaction.Write) : IO Unit := do
  if saving (policy s) then s.ctx.observer.start "reify:save"
  tx.write writes
  if saving (policy s) then s.ctx.observer.stop "reify:save"

def nameRanks (node : String) (names : List String) :
    ExceptT Graph.Error IO (Option NameOrder.Table) := ExceptT.mk do
  return (← PackageOrder.tableFor node names).mapError fun reason => ⟨"EINSTALL",reason⟩

def manifestWrite (snap : Snapshot) (node : Node) (order : Option NameOrder.Table) :
    Except Graph.Error (Option Transaction.Write) := do
  let rel := Location.join node.location "package.json"
  let old ← snap.content rel
  let doc ← (Package.decode rel (old.getD "{}")).mapError (fun msg => ⟨"EJSONPARSE", msg⟩)
  let some pkg := Save.checkedManifest order doc.content node.pkg |
    throw ⟨"EINSTALL","Incomplete dependency ordering"⟩
  if old.isNone then return some ⟨rel, none, Layout.render {} pkg⟩
  return (doc.write? pkg).map fun next => ⟨rel,old,next⟩

structure Publication (p : Save.Policy) where
  tree : Tree
  writes : List Transaction.Write
  messages : String
  allowed : ∀ w ∈ writes, p.permits w.rel = true
  /-- Invalid manifest requests cannot accompany any metadata writes. -/
  invalid : Option { _failure : SaveError // p.manifests = true ∧ writes = [] }

def Publication.complete {p : Save.Policy} (job : Publication p) (result : Outcome) : Outcome :=
  match job.invalid with
  | none => result
  | some reason => result.map fun out => {out with saveError := some reason.val}

theorem Publication.no_manifest {p : Save.Policy} (job : Publication p) (result : Outcome)
    (disabled : p.manifests = false) : job.complete result = result := by
  unfold complete
  split
  · rfl
  · rename_i token _
    exact absurd token.property.1 (by simp [disabled])

def lockContents (s : Scheduled) (state : Lockfile.State) (format := Lockfile.Format.inferLayout) :
    ExceptT Graph.Error IO String := ExceptT.mk do
  return (← lockText state format (some s.ctx.loaded.ctx.nodeExe)).mapError fun err => ⟨"EINSTALL", err⟩

def publication (s : Scheduled) (snap : Snapshot) (tree : Tree) (modules : Bool)
    (linkedHidden : Option Lockfile.State := none) :
    ExceptT Graph.Error IO (Publication (policy s)) := do
  let cfg := s.ctx.cfg
  let p := policy s
  if !p.hidden then return ⟨tree, [], "", by simp, none⟩
  let tree := Install.Diff.materialized tree
  let sol := s.solution
  if missing : p.missingAdd tree s.ctx.change.updateAll sol.prepared then
    have enabled : p.manifests = true := by
      simp [Save.Policy.missingAdd] at missing
      exact missing.1
    return ⟨tree, [], "", by simp, some ⟨.missingEdge,enabled,rfl⟩⟩
  let changes ← if p.manifests then
      liftExcept <| Save.adjust tree s.ctx.change sol.prepared.settings.explicit sol.patches (Save.savePrefix cfg)
    else pure {tree}
  if h : p.manifests then
    if let some token := changes.invalidComparator then
      return ⟨tree, [], "", by simp, some ⟨.invalidComparator token,h,rfl⟩⟩
  let order ← nameRanks s.ctx.loaded.ctx.nodeExe changes.names
  let mut files := #[]
  let mut diagnostics := ""
  for loc in changes.edited do
    let some n := changes.tree.node? loc | throw ⟨"EINVALIDTREE", "Missing manifest " ++ loc⟩
    if let some file ← liftExcept (manifestWrite snap n order) then files := files.push file
  let data : Lockfile.Rebuild.Input := {
    tree := metadataTree s.ctx sol changes.tree, patches := sol.patches, extensions := sol.extensionHash, moduleHash := sol.moduleHash
    project := some s.ctx.config.graph.root
    inert := sol.result.inert, omitResolved := cfg.flag "omit-lockfile-registry-resolved" }
  let mut state := Save.layoutFor sol.state (← liftExcept (snap.content "package.json"))
  if p.lock then
    state ← liftExcept (Lockfile.Rebuild.rebuild state data)
    let format := if cfg.flag "format-package-lock" then Lockfile.Format.inferLayout else .compact
    let file := "package-lock.json"
    let rel := Path.relative s.ctx.loaded.ctx.cwd (Path.absolute snap.root.toString file)
    let notes := Lockfile.warnings state rel
    diagnostics := String.join (notes.map (Install.Command.warning cfg "shrinkwrap"))
    files := files.push ⟨file, ← liftExcept (snap.content file), ← lockContents s state format⟩
  let visible ← liftExcept (projected s changes.tree)
  if modules then
    let hidden ← match linkedHidden with
      | some cache => lockContents s cache
      | none => do
        let cache ← liftExcept <| Lockfile.Rebuild.rebuild (Save.hidden state) {data with tree := metadataTree s.ctx sol visible}
        lockContents s cache
    let prior ← if s.cleanup.isEmpty then liftExcept (snap.content hiddenFile) else pure none
    files := files.push ⟨hiddenFile, prior, hidden⟩
  -- Shrinkwrap.save refreshes an auxiliary Yarn lock even when the only
  -- requested save is of the hidden cache (also for ci and --no-save).
  if p.hidden && state.hasYarn && (p.lock || linkedHidden.isNone) then
    if let some text ← yarnText visible s.ctx.loaded.ctx.nodeExe then
      files := files.push ⟨"yarn.lock", ← liftExcept (snap.content "yarn.lock"), text⟩
  if h : files.toList.all (fun w => p.permits w.rel) then
    return ⟨changes.tree, files.toList, diagnostics, List.all_eq_true.mp h, none⟩
  throw ⟨"EINSTALL", "Metadata plan violates install policy"⟩

def clean (tx : Transaction.Session) (roots : List String) : IO Unit := do
  for path in roots.eraseDups do
    let loc := Path.relative tx.root.toString path
    let dir := Location.join loc "node_modules"
    if !(← Transaction.parents tx.root dir) then continue
    match ← Transaction.kind (tx.root / dir) with
    | none => continue
    | some .dir =>
      for entry in ← (tx.root / dir).readDir do
        tx.retire (Location.join dir entry.fileName)
    | _ => throw (IO.userError s!"Unsafe cleanup directory: {dir}")

/-- Writing a new Git resolution into the hidden lock without replacing
    any files can make the next install skip the real checkout. -/
def canRefreshHidden (snap : Snapshot) (tree : Tree) : Bool :=
  let commits := tree.all.filter fun n => n.resolved.contains '#' && tree.opts.gitAddress n.resolved
  if commits.isEmpty then true else
    let recorded := (snap.files[hiddenFile]?.join.bind fun raw => (Json.parseFile raw).toOption)
    let entries := (recorded.getD .null).get "packages"
    commits.all fun n => (entries.get n.location).text "resolved" == n.resolved

def lockOnly (s : Scheduled) (snap : Snapshot) (tree : Tree) : IO Outcome := do
  let modules := (← Transaction.kind (snap.root / "node_modules")) == some .dir && canRefreshHidden snap tree
  let job ← match ← (publication s snap tree modules).run with
    | .error e => return .error (attach (← diagnostic s.ctx e) s.messages)
    | .ok job => pure job
  let updated := {s with messages := s.messages ++ job.messages}
  let outcome := finish updated job.tree
  if let .error _ := outcome then return outcome
  try
    Transaction.withSession snap.root fun tx => do
      snap.check
      clean tx s.cleanup
      saveWrites s tx job.writes
    return job.complete outcome
  catch error => return .error (attach (commandError s.ctx.cfg "EINSTALL" error.toString) updated.messages)

end Vnpm.Runtime.Reify
