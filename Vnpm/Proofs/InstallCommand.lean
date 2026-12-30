import Vnpm.Install.Command
import Vnpm.Runtime.ExecuteInstall

namespace Vnpm.Install
open Config

def projectedValue (cmd : String) (snapshot : Layers) (src : Source) (key : String) (v : Value) : Value :=
  match src with
  | .global | .user | .project | .env => cachedValue cmd key (snapshot.read src key) v
  | .cli | .builtin | .defaults => v

theorem lookup_cached (cmd key : String) (snapshot : Layers) (src : Source) (items : Bindings) :
    (items.map fun (k,v) => (k, cachedValue cmd k (snapshot.read src k) v)).lookup key =
      (items.lookup key).map (cachedValue cmd key (snapshot.read src key)) := by
  induction items with
  | nil => rfl
  | cons a rest ih =>
    obtain ⟨k,v⟩ := a
    by_cases same : key = k
    · subst key
      simp
    · simp [List.lookup, show (key == k) = false from beq_eq_false_iff_ne.mpr same, ih]

theorem read_projected (cmd key : String) (snapshot checked : Layers) (src : Source) :
    (libraryOptions cmd snapshot checked).read src key =
      (checked.read src key).map (projectedValue cmd snapshot src key) := by
  have fromLayer := lookup_cached cmd key snapshot src (checked.atSource src).bindings
  have untouched : checked.read src key = (checked.read src key).map id := by simp
  cases src <;> first | exact fromLayer | exact untouched

theorem select_projected (cmd key : String) (snapshot checked : Layers) (order : List Source) :
    (libraryOptions cmd snapshot checked).selectFrom key order =
      (checked.selectFrom key order).map fun (src,v) => (src, projectedValue cmd snapshot src key v) := by
  induction order with
  | nil => rfl
  | cons src rest ih =>
    cases h : checked.read src key <;> simp [Layers.selectFrom,read_projected,h,ih]

theorem direct_preserved (cmd key : String) (snapshot checked : Layers)
    (direct : cachedSwitch cmd key = false) :
    (libraryOptions cmd snapshot checked).find key = checked.find key := by
  rw [Layers.find, select_projected]
  cases h : checked.find key with
  | none => rw [Layers.find] at h; simp [h]
  | some p =>
    rw [Layers.find] at h
    obtain ⟨s,v⟩ := p
    cases s <;> simp [h,projectedValue,cachedValue,direct]

theorem ci_command_switches (snapshot : Layers) (loaded : Runtime.Loaded) :
    let request := invocation "ci" snapshot loaded
    request.config.flag "dry-run" = loaded.config.flag "dry-run" ∧
      request.ciPreview = snapshot.enabled "dry-run" := by
  have dry := direct_preserved "ci" "dry-run" snapshot loaded.config (by rfl)
  simp [invocation,Layers.flag,Layers.get,dry]

theorem cli_wins (cmd key : String) (snapshot : Layers) (loaded : Runtime.Loaded) (v : Value)
    (specified : loaded.config.read .cli key = some v) :
    (invocation cmd snapshot loaded).config.find key = some (.cli,v) := by
  by_cases find : cmd = "find-dupes"
  · simp [invocation,find,Layers.find,priority,Layers.selectFrom,specified]
  · simp [invocation,find,Layers.find,priority,Layers.selectFrom,read_projected,projectedValue,specified]

theorem root_ignore_scripts (cmd : String) (snapshot checked : Layers) :
    (libraryOptions cmd snapshot checked).flag "ignore-scripts" = checked.flag "ignore-scripts" := by
  have direct : cachedSwitch cmd "ignore-scripts" = false := by rfl
  simp [Layers.flag, Layers.get, direct_preserved cmd _ snapshot checked direct]

/-- The root events use the validated flag, independently of what
    Config.flat captured before command validation. -/
theorem split_scripts (cmd : String) (snapshot checked : Layers) :
    let cfg := libraryOptions cmd snapshot (checked.scriptOptions snapshot cmd)
    cfg.flag "ignore-scripts" = checked.flag "ignore-scripts" ∧
    (cfg.ignorePackageScripts = false ↔
      checked.flag "ignore-scripts" = false ∧
      (cmd = "link" ∨ cmd = "find-dupes" ∨ snapshot.enabled "ignore-scripts" = false)) := by
  dsimp only
  have flag : (checked.scriptOptions snapshot cmd).flag "ignore-scripts" =
      checked.flag "ignore-scripts" := rfl
  have flat : (libraryOptions cmd snapshot (checked.scriptOptions snapshot cmd)).flatIgnoreScripts =
      (checked.scriptOptions snapshot cmd).flatIgnoreScripts := rfl
  simp only [Layers.ignorePackageScripts, root_ignore_scripts, flag, flat,
    Bool.or_eq_false_iff]
  simp [Layers.scriptOptions]
  grind

theorem install_script_effects (snapshot checked : Layers)
    (cached : snapshot.enabled "ignore-scripts")
    (access : Lifecycle.Reify.Access) (payload : List String)
    (dry globalMode changed : Bool) (pkg : Json) :
    let cfg := libraryOptions "install" snapshot (checked.scriptOptions snapshot "install")
    (access.build cfg payload).ignore = true ∧
    (access.options cfg).ignore = true ∧
    access.hooks dry globalMode cfg.ignorePackageScripts changed pkg = [] := by
  dsimp only
  have skip : (libraryOptions "install" snapshot (checked.scriptOptions snapshot "install")).ignorePackageScripts = true := by
    have captured : (libraryOptions "install" snapshot (checked.scriptOptions snapshot "install")).flatIgnoreScripts =
        snapshot.enabled "ignore-scripts" := rfl
    simp [Layers.ignorePackageScripts,captured,cached]
  simp [Lifecycle.Reify.Access.build,Lifecycle.Build.settings,Lifecycle.Reify.Access.options,
    Lifecycle.Reify.Access.hooks,Lifecycle.Reify.root,skip]

theorem update_save (snapshot checked : Layers) :
    save (libraryOptions "update" snapshot checked) "update" = save checked "update" := by
  have direct := direct_preserved "update" "save" snapshot checked (by rfl)
  simp [save,Layers.flag,Layers.get,direct]

theorem install_save (snapshot checked : Layers) (src : Source) (before after : Value)
    (source : src ∈ [Source.global,.user,.project,.env])
    (selected : checked.find "save" = some (src,after))
    (flat : snapshot.read src "save" = some before) :
    save (libraryOptions "install" snapshot checked) "install" = (before != .flag false) := by
  have proj := select_projected "install" "save" snapshot checked priority
  change (libraryOptions "install" snapshot checked).find "save" =
      (checked.find "save").map _ at proj
  rw [selected] at proj
  simp only [save,Layers.flag,Layers.get,proj]
  have flag : ∀ b, (Value.flag b == .flag true) = b := by intro b; cases b <;> rfl
  cases src <;> simp [projectedValue,cachedValue,cachedSwitch,flat,flag] at source ⊢

end Vnpm.Install

namespace Vnpm.Install.Command

open Config CLI

theorem find_dupes_dry (cfg : Layers) : dry cfg "find-dupes" = true := by
  simp [dry]

theorem dry_requested (cfg : Layers) (cmd : String) (enabled : cfg.flag "dry-run" = true) :
    dry cfg cmd = true := by
  simp [dry, enabled]

theorem global_ci_forbidden (cfg : Layers) (doc : CommandDoc) (args : List String)
    (ci : doc.path = "ci") (globalMode : cfg.isGlobal = true) :
    validate cfg doc args = some (commandError cfg "ECIGLOBAL" "`npm ci` does not work for global packages") := by
  simp [validate, ci, globalMode]

theorem early_lock_iff (cfg : Layers) (cmd : String) :
    earlyGlobalLock cfg cmd = true ↔ cfg.isGlobal = true ∧
      cfg.flag "package-lock-only" = true ∧
      (cfg.strictScriptReview = false ∨
        (cmd ≠ "install" ∧ cmd ≠ "ci" ∧ cmd ≠ "update")) := by
  simp [earlyGlobalLock, lockConflict, preflight]
  grind

theorem strict_global_install (cfg : Layers) (doc : CommandDoc) (args : List String)
    (install : doc.path = "install") (globalMode : cfg.isGlobal = true)
    (strict : cfg.flag "strict-allow-scripts" = true) :
    validate cfg doc args = if args.any (·.isEmpty) then some (usageError cfg doc) else none := by
  cases empty : args.any (·.isEmpty) <;>
    simp [validate, install, globalMode, strict, dedupe, Lifecycle.Policy.projectConflict,
      earlyGlobalLock, preflight, Layers.strictScriptReview, empty]

theorem strict_global_update (cfg : Layers) (doc : CommandDoc) (args : List String)
    (update : doc.path = "update") (globalMode : cfg.isGlobal = true)
    (strict : cfg.flag "strict-allow-scripts" = true) :
    validate cfg doc args = none := by
  simp [validate, update, globalMode, strict, dedupe, Lifecycle.Policy.projectConflict,
    earlyGlobalLock, preflight, Layers.strictScriptReview]

theorem no_bin_without_parent (t : Graph.Tree) (n : Graph.Node)
    (top : n.parent = none) : binFiles t n = [] := by
  simp [binFiles, binRoot, top]

end Vnpm.Install.Command

namespace Vnpm.Runtime.Reify

open CLI

private theorem after_check {α β γ : Type} {check : IO α} {v : α}
    {s t : ST.Internal.Void IO.RealWorld} (ok : check s = .ok v t)
    (next : α → IO β) (failure : IO.Error → IO β) (finishOp : β → IO γ) :
    (tryCatch (check >>= next) failure >>= finishOp) s =
      (tryCatch (next v) failure >>= finishOp) t := by
  change EST.bind (EST.tryCatch (EST.bind check next) failure) finishOp s =
    EST.bind (EST.tryCatch (next v) failure) finishOp t
  simp only [EST.bind, EST.tryCatch, ok]

/-- The global preflight returns directly from the missing-root observation,
    without first taking a snapshot or asking the resolver to fetch packages. -/
theorem global_missing_preflight (ctx : Context) (prior : Option Snapshot)
    (s t : ST.Internal.Void IO.RealWorld) (path : String)
    (globalMode : ctx.cfg.isGlobal = true)
    (check : ctx.dry = true ∨
      ctx.access.preflight = true ∧ ctx.cfg.flag "strict-allow-scripts" = true)
    (change : Global.validate ctx.change = .ok ())
    (valid : Resolver.Requests.validate ⟨ctx.config.graph.root,ctx.config.graph.home⟩ ctx.change = .ok ())
    (missing : GlobalLayout.missingComponent ctx.config.graph.root
      (ctx.dry || Install.Command.lockConflict true (ctx.cfg.flag "package-lock-only")) s =
        .ok (some path) t) :
    reify ctx prior s = .ok (.error (attach (PackageError.statMissing ctx.cfg path)
      (Install.Command.initial ctx.cfg ctx.cmd))) t := by
  have inspect : (ctx.access.preflight && ctx.cfg.strictScriptReview || ctx.dry) = true := by
    rcases check with dry | ⟨active,strict⟩
    · simp [dry]
    · simp [active,Config.Layers.strictScriptReview,strict]
  have checked : reifyTree ctx prior s = .ok (.error (attach (PackageError.statMissing ctx.cfg path)
      (Install.Command.initial ctx.cfg ctx.cmd))) t := by
    simp only [reifyTree, globalMode, inspect, change, valid, ite_true]
    rw [after_check missing]
    rfl
  change EST.bind (reifyTree ctx prior) (fun result => pure (concludeSave ctx.cfg result)) s = _
  simp only [EST.bind, checked]
  rfl

end Vnpm.Runtime.Reify
