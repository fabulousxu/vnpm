import Vnpm.Install.Command
import Vnpm.Runtime.ExecuteInstall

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
      (cfg.flag "strict-allow-scripts" = false ∨
        (cmd ≠ "install" ∧ cmd ≠ "ci" ∧ cmd ≠ "update")) := by
  simp [earlyGlobalLock, lockConflict, preflight]
  grind

theorem strict_global_install (cfg : Layers) (doc : CommandDoc) (args : List String)
    (install : doc.path = "install") (globalMode : cfg.isGlobal = true)
    (strict : cfg.flag "strict-allow-scripts" = true) :
    validate cfg doc args = if args.any (·.isEmpty) then some (usageError cfg doc) else none := by
  cases empty : args.any (·.isEmpty) <;>
    simp [validate, install, globalMode, strict, dedupe, Lifecycle.Policy.projectConflict,
      earlyGlobalLock, preflight, empty]

theorem strict_global_update (cfg : Layers) (doc : CommandDoc) (args : List String)
    (update : doc.path = "update") (globalMode : cfg.isGlobal = true)
    (strict : cfg.flag "strict-allow-scripts" = true) :
    validate cfg doc args = none := by
  simp [validate, update, globalMode, strict, dedupe, Lifecycle.Policy.projectConflict,
    earlyGlobalLock, preflight]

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
  have inspect : (ctx.access.preflight && ctx.cfg.flag "strict-allow-scripts" || ctx.dry) = true := by
    simpa [or_comm] using check
  have checked : reifyTree ctx prior s = .ok (.error (attach (PackageError.statMissing ctx.cfg path)
      (Install.Command.initial ctx.cfg ctx.cmd))) t := by
    simp only [reifyTree, globalMode, inspect, change, valid, ite_true]
    rw [after_check missing]
    rfl
  change EST.bind (reifyTree ctx prior) (fun result => pure (concludeSave ctx.cfg result)) s = _
  simp only [EST.bind, checked]
  rfl

end Vnpm.Runtime.Reify
