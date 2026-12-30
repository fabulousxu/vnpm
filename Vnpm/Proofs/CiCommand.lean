import Vnpm.Commands.Install
import Vnpm.Proofs.CiWrites

/-!
The checked entry point is InstallCommand.run with doc.path = "ci".
The command wrappers preserve the exact IO states between calls. Inside
the reifier we reuse CiWrites' and CiLinked's CanReturn guarantees, which
supply existence of observations without asserting filesystem semantics.
-/

namespace Vnpm

open MonadAttach CLI Vnpm.Runtime Vnpm.Runtime.IOResult

namespace InstallCommand

/-- CI rejects an explicit CLI setting even when its value is false.
    Both flag checks precede the project script-policy check. -/
def ciRefusal (cfg : Config.Layers) : Option (String × String) :=
  if cfg.isGlobal then some ("ECIGLOBAL", "`npm ci` does not work for global packages")
  else if (cfg.read .cli "allow-unused-patches").isSome then
    some ("ECIPATCHFLAG", "The --allow-unused-patches flag is not allowed with `npm ci`.")
  else if (cfg.read .cli "ignore-patch-failures").isSome then
    some ("ECIPATCHFLAG", "The --ignore-patch-failures flag is not allowed with `npm ci`.")
  else if Lifecycle.Policy.projectConflict cfg then
    some ("EALLOWSCRIPTS", Lifecycle.Policy.projectMessage)
  else none

theorem ci_validate (cfg : Config.Layers) (doc : CommandDoc) (args : List String)
    (ci : doc.path = "ci") :
    Install.Command.validate cfg doc args =
      (ciRefusal cfg).map fun issue => commandError cfg issue.1 issue.2 := by
  cases global : cfg.isGlobal
  · cases first : (cfg.read .cli "allow-unused-patches").isSome <;>
      cases second : (cfg.read .cli "ignore-patch-failures").isSome <;>
      simp [Install.Command.validate, ci, ciRefusal, global, first, second,
        Install.Command.dedupe, Install.Command.earlyGlobalLock, Install.Command.lockConflict,
        List.forIn_cons, List.forIn_nil]
    split <;> rfl
  · simp [Install.Command.validate, ci, ciRefusal, global]

theorem ci_allowed_iff (cfg : Config.Layers) :
    ciRefusal cfg = none ↔ cfg.isGlobal = false ∧
      cfg.read .cli "allow-unused-patches" = none ∧
      cfg.read .cli "ignore-patch-failures" = none ∧
      Lifecycle.Policy.projectConflict cfg = false := by
  cases global : cfg.isGlobal
  · cases first : cfg.read .cli "allow-unused-patches" <;>
      cases second : cfg.read .cli "ignore-patch-failures" <;>
      simp [ciRefusal, global, first, second]
  · simp [ciRefusal, global]

/-- Keep the initial audit warning. The remainder of run is the rejection
    itself, including the exit status, JSON stream and internal identity. -/
theorem ci_rejected (loaded : Loaded) (doc : CommandDoc) (args : List String)
    (outer : Option Script.Session) (code message : String) (ci : doc.path = "ci")
    (denied : ciRefusal loaded.config = some (code, message)) :
    run loaded doc args outer = (do
      Script.diagnostic (Install.QuickAudit.warning loaded.config)
      pure (commandError loaded.config code message)) ∧
    ∀ result, CanReturn (run loaded doc args outer) result →
      result = commandError loaded.config code message ∧ result.exitCode = 1 ∧
      result.errorCode = code ∧ result.stdout =
        (if loaded.config.flag "json" then jsonError code message else "") := by
  have stop : run loaded doc args outer = (do
      Script.diagnostic (Install.QuickAudit.warning loaded.config)
      pure (commandError loaded.config code message)) := by
    simp only [run, ci_validate _ _ _ ci, denied, Option.map_some]
  refine ⟨stop, ?_⟩
  intro result returned
  rw [stop] at returned
  obtain ⟨_, _, done⟩ := bind_return returned
  cases pure_return done
  exact ⟨rfl, rfl, rfl, rfl⟩

end InstallCommand

namespace Runtime.Reify

/-- Successful context creation preserves the caller's inputs across
    client selection, platform observations and session initialization. -/
theorem context_origin (loaded : Loaded) (doc : CommandDoc) (change : Resolver.Requests.Change)
    (config : IdealInput.Options) (start : Nat) (invalid : Option String) (save : Bool)
    (ctx : Context)
    (ok : CanReturn (context loaded doc change config start invalid save) (.ok ctx)) :
    ctx.loaded = loaded ∧ ctx.doc = doc ∧ ctx.change = change ∧ ctx.config = config ∧
    ctx.settings.save = save ∧ ctx.dry = Install.Command.dry loaded.config doc.path ∧
    ctx.invalidRemoval = invalid ∧ ctx.ideal = none ∧ ctx.display = loaded.config := by
  unfold context at ok
  obtain ⟨client, _, ok⟩ := bind_return ok
  cases client with
  | error => cases pure_return ok
  | ok client =>
    obtain ⟨_, _, ok⟩ := bind_return ok
    obtain ⟨_, _, ok⟩ := bind_return ok
    obtain ⟨_, _, ok⟩ := bind_return ok
    obtain ⟨_, _, ok⟩ := bind_return ok
    obtain ⟨_, _, ok⟩ := bind_return ok
    cases pure_return ok
    exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

/-- Project and command identity, dry-run, disabled saves and the request
    obtained from workspace selection all survive the command wrappers. -/
def CiRequest (loaded : Loaded) (doc : CommandDoc) (args : List String) (ctx : Context) : Prop :=
  ctx.loaded = loaded ∧ ctx.doc = doc ∧ ctx.dry = loaded.config.flag "dry-run" ∧
  ctx.config = Install.input loaded "ci" ∧ ctx.settings.save = false ∧
  ctx.invalidRemoval = none ∧ ctx.ideal = none ∧ ctx.display = loaded.config ∧
  ∃ selected, CanReturn (targets loaded false true) (.ok selected) ∧
    ctx.change = Install.arguments loaded "ci" args (selected.filterMap (·.workspace))

theorem prepare_ci (loaded : Loaded) (doc : CommandDoc) (args : List String) (ctx : Context)
    (ci : doc.path = "ci") (ok : CanReturn (prepare loaded doc args) (.ok ctx)) :
    InstallCommand.ciRefusal loaded.config = none ∧ CiRequest loaded doc args ctx := by
  unfold prepare at ok
  obtain ⟨start, _, ok⟩ := bind_return ok
  simp -zeta only [InstallCommand.ci_validate _ _ _ ci] at ok
  cases h : InstallCommand.ciRefusal loaded.config with
  | some issue =>
    simp only [h, Option.map_some] at ok
    cases pure_return ok
  | none =>
    simp only [h, Option.map_none, ci, Install.Command.dedupe, Install.save,
      show ("ci" == "uninstall") = false from by decide,
      show ("ci" == "dedupe") = false from by decide,
      show ("ci" == "find-dupes") = false from by decide,
      bne_self_eq_false, Bool.false_and, Bool.false_or, Bool.not_false, Bool.and_false,
      Bool.false_eq_true, ite_false] at ok
    obtain ⟨_, same, ok⟩ := bind_return ok
    cases pure_return same
    obtain ⟨selection, selected, ok⟩ := bind_return ok
    cases selection with
    | error => cases pure_return ok
    | ok members =>
      obtain ⟨_, same, ok⟩ := bind_return ok
      cases pure_return same
      obtain ⟨_, same, ok⟩ := bind_return ok
      cases pure_return same
      obtain ⟨result, made, ok⟩ := bind_return ok
      cases result with
      | error => cases pure_return ok
      | ok prepared =>
        cases pure_return ok
        obtain ⟨origin, command, request, config, save, dry, invalid, ideal, display⟩ :=
          context_origin _ _ _ _ _ _ _ _ made
        refine ⟨rfl, origin, command, ?_, config, save, invalid, ideal, display,
          members, selected, request⟩
        simpa [Install.Command.dry, ci] using dry

theorem ci_request_limits (loaded : Loaded) (doc : CommandDoc) (args : List String) (ctx : Context)
    (ci : doc.path = "ci") (request : CiRequest loaded doc args ctx) :
    ctx.cmd = "ci" ∧ ctx.cfg = loaded.config ∧
    ctx.config.useLock = true ∧ ctx.config.graph.extension.ignore = true ∧
    ctx.change.add = [] ∧ ctx.change.remove = [] ∧
    ctx.change.update = [] ∧ ctx.change.updateAll = false := by
  obtain ⟨origin, command, _, config, _, _, _, _, _, _, change⟩ := request
  unfold Context.cfg Context.cmd
  rw [origin, command, ci, config, change]
  exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

/-- CI performs its preinstall check after lock validation. Running the
    before-resolve stage does not even load a package for a script. -/
theorem ci_before_resolve (ctx : Context) (ci : ctx.cmd = "ci") :
    RootScripts.run ctx .beforeResolve = pure (.ok false) := by
  unfold RootScripts.run
  have events : RootScripts.events ctx .beforeResolve = [] := by
    simp [RootScripts.events, Lifecycle.Install.events, ci]
  simp only [events, List.forIn_nil]
  rfl

theorem configure_ci (ctx next : Context) (ci : ctx.cmd = "ci")
    (ok : CanReturn (configure ctx) (.ok next)) :
    ∃ policy, CanReturn (Review.configure ctx.loaded) (.ok policy) ∧
      next = {ctx with access := Lifecycle.Reify.explicit "ci" policy} := by
  unfold configure at ok
  simp only [ci, show Lifecycle.Reify.regular "ci" = true from by decide, Bool.not_true,
    Bool.false_eq_true, ite_false] at ok
  obtain ⟨review, checked, ok⟩ := bind_return ok
  cases review with
  | error => cases pure_return ok
  | ok policy =>
    obtain ⟨_, same, ok⟩ := bind_return ok
    cases pure_return same
    obtain ⟨_, _, ok⟩ := bind_return ok
    cases pure_return ok
    exact ⟨policy, checked, rfl⟩

-- A state-indexed decomposition is needed here. Separate CanReturn
-- witnesses would lose the identity of the first failure and its state.
private theorem bind_state {α β : Type} {act : IO α} {next : α → IO β}
    {start stop : ST.Internal.Void IO.RealWorld} {val : β}
    (ok : (act >>= next : IO β) start = .ok val stop) :
    ∃ x middle, act start = .ok x middle ∧ next x middle = .ok val stop := by
  change EST.bind act next start = .ok val stop at ok
  unfold EST.bind at ok
  cases h : act start with
  | error => simp [h] at ok
  | ok x middle => exact ⟨x, middle, rfl, by simpa only [h] using ok⟩

private theorem pure_state {α : Type} {x y : α} {start stop : ST.Internal.Void IO.RealWorld}
    (ok : (pure x : IO α) start = .ok y stop) : x = y ∧ start = stop :=
  EST.Out.ok.inj ok

/-- After reification, a change hook or a root lifecycle event can be
    the source of the user-visible failure. Only a run that clears both
    stages can reach the final report, with diagnostics already emitted. -/
def AfterReify (ctx : Context) (out : Completed) (result : Result)
    (installed stop : ST.Internal.Void IO.RealWorld) : Prop :=
  ∃ printed, Script.diagnostic out.messages installed = .ok () printed ∧
    (onChanges ctx out printed = .ok (some result) stop ∨
      ∃ changed, onChanges ctx out printed = .ok none changed ∧
        (RootScripts.run ctx .afterInstall (pure ()) changed = .ok (.error result) stop ∨
          ∃ started ended,
            RootScripts.run ctx .afterInstall (pure ()) changed = .ok (.ok started) ended ∧
            report ctx {out with messages := ""} ended = .ok result stop))

private theorem continue_after {α β : Type} {act : IO α} (next : α → IO β)
    {start middle : ST.Internal.Void IO.RealWorld} {x : α}
    (ok : act start = .ok x middle) :
    ((act >>= next : IO β) start) = next x middle := by
  change EST.bind act next start = _
  simp only [EST.bind, ok]

/-- Keep the full IO state and Result at a failure boundary. In particular
    the caller cannot replace an error's output with an install summary. -/
def CiExecution (ctx : Context) (prior : Option Snapshot) (result : Result)
    (start stop : ST.Internal.Void IO.RealWorld) : Prop :=
    configure ctx start = .ok (.error result) stop ∨
    ∃ next configured,
      configure ctx start = .ok (.ok next) configured ∧
      (∃ policy, CanReturn (Review.configure ctx.loaded) (.ok policy) ∧
        next = {ctx with access := Lifecycle.Reify.explicit "ci" policy}) ∧
      (reify next prior configured = .ok (.error result) stop ∨
        ∃ out installed, reify next prior configured = .ok (.ok out) installed ∧
          AfterReify next out result installed stop)

theorem execute_ci_iff (ctx : Context) (prior : Option Snapshot) (result : Result)
    (start stop : ST.Internal.Void IO.RealWorld) (ci : ctx.cmd = "ci") :
    execute ctx prior start = .ok result stop ↔ CiExecution ctx prior result start stop := by
  constructor
  · intro ok
    unfold execute at ok
    obtain ⟨setup, configured, first, ok⟩ := bind_state ok
    cases setup with
    | error =>
      obtain ⟨rfl, rfl⟩ := pure_state ok
      exact .inl first
    | ok next =>
      obtain ⟨_, _, same, ok⟩ := bind_state ok
      obtain ⟨rfl, rfl⟩ := pure_state same
      obtain ⟨policy, reviewed, rfl⟩ := configure_ci ctx next ci ⟨start, configured, first⟩
      let next := {ctx with access := Lifecycle.Reify.explicit "ci" policy}
      refine .inr ⟨next, configured, first, ⟨policy, reviewed, rfl⟩, ?_⟩
      rw [ci_before_resolve next ci] at ok
      obtain ⟨_, _, unchanged, ok⟩ := bind_state ok
      obtain ⟨rfl, rfl⟩ := pure_state unchanged
      obtain ⟨execution, installed, reified, ok⟩ := bind_state ok
      cases execution with
      | error =>
        obtain ⟨rfl, rfl⟩ := pure_state ok
        exact .inl reified
      | ok out =>
        obtain ⟨_, printed, notices, ok⟩ := bind_state ok
        refine .inr ⟨out, installed, reified, printed, notices, ?_⟩
        obtain ⟨change, changed, changes, ok⟩ := bind_state ok
        cases change with
        | some =>
          obtain ⟨rfl, rfl⟩ := pure_state ok
          exact .inl changes
        | none =>
          refine .inr ⟨changed, changes, ?_⟩
          obtain ⟨post, ended, lifecycle, ok⟩ := bind_state ok
          cases post with
          | error =>
            obtain ⟨rfl, rfl⟩ := pure_state ok
            exact .inl lifecycle
          | ok started => exact .inr ⟨started, ended, lifecycle, ok⟩
  · intro route
    unfold execute
    rcases route with failure | ⟨next, configured, setup, ⟨policy, _, rfl⟩, route⟩
    · rw [continue_after _ failure]
      rfl
    rw [continue_after _ setup]
    let next := {ctx with access := Lifecycle.Reify.explicit "ci" policy}
    have same : (pure next : IO Context) configured = .ok next configured := rfl
    have empty : RootScripts.run next .beforeResolve (pure ()) configured =
        .ok (.ok false) configured := by rw [ci_before_resolve next ci]; rfl
    dsimp only
    rw [continue_after _ same]
    rw [continue_after _ empty]
    dsimp only
    rcases route with failed | ⟨out, installed, reified, printed, notices, response⟩
    · rw [continue_after _ failed]
      rfl
    rw [continue_after _ reified]
    dsimp only
    rw [continue_after _ notices]
    rcases response with failed | ⟨changed, changes, response⟩
    · rw [continue_after _ failed]
      rfl
    rw [continue_after _ changes]
    dsimp only
    rcases response with failed | ⟨started, ended, post, report⟩
    · rw [continue_after _ failed]
      rfl
    rw [continue_after _ post]
    exact report

end Runtime.Reify

namespace InstallCommand

theorem ci_check_self (ctx : Reify.Context) (args : List String) (ci : ctx.cmd = "ci") :
    checkSelf ctx args = pure (.ok ()) := by
  simp [checkSelf, ci]

/-- The exact alternatives for a normally returning ci invocation. A
    failed validation or preparation retains its original result and IO
    state. Successful preparation enters the caller's script session. -/
def CiReturn (loaded : Loaded) (doc : CommandDoc) (args : List String)
    (outer : Option Script.Session) (result : Result)
    (start stop : ST.Internal.Void IO.RealWorld) : Prop :=
  ∃ warned, Script.diagnostic (Install.QuickAudit.warning loaded.config) start = .ok () warned ∧
    match ciRefusal loaded.config with
    | some (code, message) => result = commandError loaded.config code message ∧ stop = warned
    | none =>
      Reify.prepare loaded doc args warned = .ok (.error result) stop ∨
      ∃ ctx ready, Reify.prepare loaded doc args warned = .ok (.ok ctx) ready ∧
        Reify.CiRequest loaded doc args ctx ∧
        Reify.CiExecution {ctx with scripts := outer.getD ctx.scripts} none result ready stop

theorem run_ci_iff (loaded : Loaded) (doc : CommandDoc) (args : List String)
    (outer : Option Script.Session) (result : Result) (start stop : ST.Internal.Void IO.RealWorld)
    (ci : doc.path = "ci") :
    run loaded doc args outer start = .ok result stop ↔
      CiReturn loaded doc args outer result start stop := by
  unfold run CiReturn
  simp only [ci_validate _ _ _ ci]
  constructor
  · intro ok
    obtain ⟨_, warned, printed, ok⟩ := Reify.bind_state ok
    refine ⟨warned, printed, ?_⟩
    cases h : ciRefusal loaded.config with
    | some issue =>
      rcases issue with ⟨code, message⟩
      rw [h] at ok
      obtain ⟨rfl, rfl⟩ := Reify.pure_state ok
      exact ⟨rfl, rfl⟩
    | none =>
      rw [h] at ok
      obtain ⟨prepared, ready, built, ok⟩ := Reify.bind_state ok
      cases prepared with
      | error =>
        obtain ⟨rfl, rfl⟩ := Reify.pure_state ok
        exact .inl built
      | ok ctx =>
        have request := (Reify.prepare_ci loaded doc args ctx ci ⟨warned, ready, built⟩).2
        have cmd := (Reify.ci_request_limits loaded doc args ctx ci request).1
        let active := {ctx with scripts := outer.getD ctx.scripts}
        obtain ⟨_, _, validated, ok⟩ := Reify.bind_state ok
        rw [ci_check_self active args cmd] at validated
        obtain ⟨rfl, rfl⟩ := Reify.pure_state validated
        exact .inr ⟨ctx, ready, built, request,
          (Reify.execute_ci_iff active none result ready stop cmd).mp ok⟩
  · rintro ⟨warned, printed, route⟩
    rw [Reify.continue_after _ printed]
    cases h : ciRefusal loaded.config with
    | some issue =>
      rcases issue with ⟨code, message⟩
      rw [h] at route
      obtain ⟨rfl, rfl⟩ := route
      rfl
    | none =>
      rw [h] at route
      simp only [Option.map_none]
      rcases route with failure | ⟨ctx, ready, prepared, request, executed⟩
      · rw [Reify.continue_after _ failure]
        rfl
      rw [Reify.continue_after _ prepared]
      dsimp only
      have cmd := (Reify.ci_request_limits loaded doc args ctx ci request).1
      let active := {ctx with scripts := outer.getD ctx.scripts}
      have skipped : checkSelf active args ready = .ok (.ok ()) ready := by
        rw [ci_check_self active args cmd]
        rfl
      rw [Reify.continue_after _ skipped]
      exact (Reify.execute_ci_iff active none result ready stop cmd).mpr executed

end InstallCommand

namespace Runtime.Reify

/-- Quick audit in ci never requests the repair exit policy. Only a
    failure rendering the human-readable detail can fail output itself. -/
private theorem quick_status (cfg : Config.Layers) (audit : Option Audit.Report)
    (pending : List Json) (plan : Install.Diff.Plan) (summary : Install.Output.Summary)
    (elapsed : Nat) (dry : Bool) :
    match Install.QuickAudit.output cfg false audit pending plan summary elapsed dry with
    | .ok result => result.exitCode = 0
    | .error result =>
      cfg.string "loglevel" ≠ "silent" ∧ cfg.flag "json" = false ∧
      ∃ reason, Install.QuickAudit.detail cfg false audit = .error reason ∧
        result = {commandError cfg "" reason with
          stdout := Install.Output.display cfg plan summary elapsed dry} := by
  unfold Install.QuickAudit.output
  by_cases silent : cfg.string "loglevel" = "silent"
  · simp only [silent, beq_self_eq_true, ite_true]
    rfl
  have loud : (cfg.string "loglevel" == "silent") = false := by simpa using silent
  cases json : cfg.flag "json" with
  | true =>
    simp only [loud, Bool.false_eq_true, ite_false, ite_true]
    rfl
  | false =>
    cases detail : Install.QuickAudit.detail cfg false audit with
    | ok text =>
      simp only [loud, Bool.false_eq_true, ite_false]
      rfl
    | error reason =>
      simp only [loud, Bool.false_eq_true, ite_false]
      exact ⟨silent, trivial, reason, rfl, rfl⟩

private theorem no_levels (report : Audit.Report) :
    ((Audit.Severity.all.drop 1).filter (report.count · > 0)).head? = none ↔
      ∀ finding ∈ report.findings, finding.severity = .info := by
  rw [List.head?_eq_none_iff, List.filter_eq_nil_iff]
  constructor
  · intro empty finding present
    apply Classical.byContradiction
    intro other
    have listed : finding.severity ∈ Audit.Severity.all.drop 1 := by
      cases level : finding.severity <;> simp [Audit.Severity.all, level] at other ⊢
    apply empty finding.severity listed
    simp only [decide_eq_true_eq, Audit.Report.count, gt_iff_lt, List.countP_pos_iff]
    refine ⟨finding, present, ?_⟩
    cases finding.severity <;> rfl
  · intro all level listed counted
    simp only [decide_eq_true_eq, Audit.Report.count, gt_iff_lt, List.countP_pos_iff] at counted
    obtain ⟨finding, present, hit⟩ := counted
    rw [all finding present] at hit
    cases level <;> simp [Audit.Severity.all] at listed <;> cases hit

private theorem summary_error (color : Bool) (report : Audit.Report) (reason : String) :
    AuditReport.summary color report = .error reason ↔
    report.findings ≠ [] ∧ (∀ finding ∈ report.findings, finding.severity = .info) ∧
      reason = "undefined is not iterable (cannot read property Symbol(Symbol.iterator))" := by
  unfold AuditReport.summary
  extract_lets total levels detail fixes forced never finish review forceSuffix force which
  split
  · rename_i none
    have noItems : report.findings = [] := by simpa [total] using none
    rw [noItems]
    simp
    intro h
    cases h
  rename_i some
  have hasItems : report.findings ≠ [] := by simpa [total] using some
  split
  · rename_i first found
    have counted : ¬(∀ finding ∈ report.findings, finding.severity = .info) := by
      rw [← no_levels]
      change levels.head? ≠ none
      rw [found]
      nofun
    simp only [counted, false_and, and_false, iff_false]
    intro h
    -- Fix advice changes text only. Every continuation returns success.
    unfold force forceSuffix review finish at h
    repeat' (split at h)
    all_goals cases h
  · rename_i empty
    have absent : levels.head? = none := by
      cases e : levels.head? with
      | none => rfl
      | some level => exact False.elim (empty level e)
    have only := (no_levels report).mp absent
    constructor
    · intro h
      exact ⟨hasItems, only, (Except.error.inj h).symm⟩
    · rintro ⟨_, _, rfl⟩
      rfl

/-- The human-readable ci summary fails exactly when a nonempty report
    contains only informational findings. -/
theorem ci_detail_error (cfg : Config.Layers) (audit : Option Audit.Report) (reason : String) :
    Install.QuickAudit.detail cfg false audit = .error reason ↔
    ∃ report, audit = some report ∧ report.findings ≠ [] ∧
      (∀ finding ∈ report.findings, finding.severity = .info) ∧
      reason = "undefined is not iterable (cannot read property Symbol(Symbol.iterator))" := by
  cases audit with
  | none =>
    constructor
    · intro h
      cases h
    · rintro ⟨_, h, _⟩
      cases h
  | some report =>
    simp only [Option.some.injEq, exists_eq_left']
    rw [← summary_error cfg.stdoutColor]
    simp only [Install.QuickAudit.detail, Bool.false_eq_true, ite_false, AuditReport.render,
      AuditReport.install]
    cases h : AuditReport.summary cfg.stdoutColor report <;> simp [bind, Except.bind, pure,
      Except.pure]

/-- Nonzero status from the final reporter has a concrete cause. The
    built-in preservation check is guarded by the tree's own global bit.
    A failed renderer retains the base install summary on stdout. -/
def ReportFailure (ctx : Context) (out : Completed) (result : Result) : Prop :=
  let cfg := ctx.display
  let env := ctx.loaded.ctx
  let allowed := Install.GlobalLayout.directories ⟨env.cwd, env.home⟩ ctx.change.add
  let members := String.join (out.tree.all.map (InstallScriptsLog.workspace cfg))
  let audit := (out.checked.bind Except.toOption).map (Install.QuickAudit.inventory out.tree)
  let summary := Install.QuickAudit.count out.summary out.tree audit
  (out.tree.opts.global = true ∧
    CanReturn (Builtin.preserve cfg out.tree out.plan allowed) (some result)) ∨
  out.checked = some (.error result) ∨
  (cfg.string "loglevel" ≠ "silent" ∧ cfg.flag "json" = false ∧
    ∃ reason now, CanReturn IO.monoMsNow.toIO now ∧
      Install.QuickAudit.detail cfg false audit = .error reason ∧
      (∃ raw, out.checked = some (.ok raw) ∧ raw.findings ≠ [] ∧
        (∀ finding ∈ raw.findings, finding.severity = .info) ∧
        reason = "undefined is not iterable (cannot read property Symbol(Symbol.iterator))") ∧
      result = attach {commandError cfg "" reason with
        stdout := Install.Output.display cfg out.plan summary (now - ctx.start) ctx.dry} members ∧
      result.exitCode = 1)

theorem report_ci_nonzero (ctx : Context) (out : Completed) (result : Result)
    (ci : ctx.cmd = "ci") (bad : result.exitCode ≠ 0)
    (ok : CanReturn (report ctx {out with messages := ""}) result) :
    ReportFailure ctx out result := by
  unfold report at ok
  split at ok
  · cases pure_return ok
    exact False.elim (bad rfl)
  extract_lets -underBinder cfg tree gotPreserve at ok
  have rest : ReportFailure ctx out result ∨ CanReturn (gotPreserve ()) result := by
    split at ok
    · rename_i global
      obtain ⟨preserved, check, ok⟩ := bind_return ok
      cases preserved with
      | some err =>
        cases pure_return ok
        left
        exact .inl ⟨global, by simpa [attach] using check⟩
      | none => exact .inr ok
    · exact .inr ok
  rcases rest with failure | rest
  · exact failure
  unfold gotPreserve at rest
  obtain ⟨pending, _, rest⟩ := bind_return rest
  obtain ⟨now, clock, rest⟩ := bind_return rest
  split at rest
  · rename_i err checked
    cases pure_return rest
    exact .inr (.inl (by simpa [attach] using checked))
  have plain : (ctx.cmd == "audit") = false := by simp [ci]
  simp -zeta only [plain, Bool.false_eq_true, ite_false] at rest
  extract_lets -underBinder elapsed audit summary output at rest
  have status := quick_status cfg audit (pending.map InstallScriptsLog.entry)
    out.plan summary elapsed ctx.dry
  unfold output at rest
  split at rest
  · rename_i err denied
    cases pure_return rest
    rw [denied] at status
    obtain ⟨loud, human, reason, detail, identity⟩ := status
    right
    right
    refine ⟨loud, human, reason, now, clock, detail, ?_, ?_, ?_⟩
    · obtain ⟨report, got, facts⟩ := (ci_detail_error _ _ _).mp detail
      change (out.checked.bind Except.toOption).map (Install.QuickAudit.inventory out.tree)
        = some report at got
      cases checked : out.checked with
      | none =>
        rw [checked] at got
        cases got
      | some answer =>
        cases answer with
        | error err =>
          rw [checked] at got
          cases got
        | ok raw =>
          rw [checked] at got
          cases got
          exact ⟨raw, rfl, facts⟩
    · rw [identity]
      rfl
    · rw [identity]
      rfl
  · rename_i r rendered
    cases pure_return rest
    rw [rendered] at status
    exact False.elim (bad status)


end Runtime.Reify

namespace InstallCommand

/-- A concrete prefix evaluated up to the reifier. The zero-effect
    self and before-resolve checks have already been proved above. -/
def CiReady (loaded : Loaded) (doc : CommandDoc) (args : List String)
    (outer : Option Script.Session) (ctx : Reify.Context)
    (start configured : ST.Internal.Void IO.RealWorld) : Prop :=
  ∃ warned base ready,
    Script.diagnostic (Install.QuickAudit.warning loaded.config) start = .ok () warned ∧
    Reify.prepare loaded doc args warned = .ok (.ok base) ready ∧
    Reify.configure {base with scripts := outer.getD base.scripts} ready = .ok (.ok ctx) configured

theorem ci_ready_request (loaded : Loaded) (doc : CommandDoc) (args : List String)
    (outer : Option Script.Session) (ctx : Reify.Context)
    (start configured : ST.Internal.Void IO.RealWorld) (ci : doc.path = "ci")
    (ready : CiReady loaded doc args outer ctx start configured) :
    ciRefusal loaded.config = none ∧ Reify.CiRequest loaded doc args ctx ∧
      ctx.cmd = "ci" ∧ ctx.cfg = loaded.config ∧ ctx.cfg.isGlobal = false ∧
      ctx.access.report = true ∧ ctx.access.oneOff = false := by
  obtain ⟨warned, base, prepared, _, build, setup⟩ := ready
  obtain ⟨allowed, request⟩ := Reify.prepare_ci loaded doc args base ci ⟨warned, prepared, build⟩
  obtain ⟨cmd, cfg, _⟩ := Reify.ci_request_limits loaded doc args base ci request
  obtain ⟨policy, _, rfl⟩ := Reify.configure_ci {base with scripts := outer.getD base.scripts}
    ctx cmd ⟨prepared, configured, setup⟩
  have project : base.cfg.isGlobal = false := by
    rw [cfg]
    exact ((ci_allowed_iff loaded.config).mp allowed).1
  exact ⟨allowed, request, cmd, cfg, project, rfl, rfl⟩

/-- Once the prefix and reifier have run on the supplied state, the
    whole command returns either the unchanged error and state, or
    exactly the post-install result. This includes both directions. -/
theorem ci_delivery_iff (loaded : Loaded) (doc : CommandDoc) (args : List String)
    (outer : Option Script.Session) (ctx : Reify.Context) (outcome : Reify.Outcome)
    (result : Result) (start configured installed stop : ST.Internal.Void IO.RealWorld)
    (ci : doc.path = "ci") (ready : CiReady loaded doc args outer ctx start configured)
    (done : Reify.reify ctx none configured = .ok outcome installed) :
    run loaded doc args outer start = .ok result stop ↔
      match outcome with
      | .error err => result = err ∧ stop = installed
      | .ok out => Reify.AfterReify ctx out result installed stop := by
  obtain ⟨warned, base, prepared, warning, build, setup⟩ := ready
  obtain ⟨allowed, request⟩ := Reify.prepare_ci loaded doc args base ci ⟨warned, prepared, build⟩
  have cmd := (Reify.ci_request_limits loaded doc args base ci request).1
  have configuredPolicy := Reify.configure_ci {base with scripts := outer.getD base.scripts}
    ctx cmd ⟨prepared, configured, setup⟩
  rw [run_ci_iff _ _ _ _ _ _ _ ci]
  unfold CiReturn
  rw [allowed]
  constructor
  · rintro ⟨_, printed, route⟩
    rw [warning] at printed
    cases printed
    rcases route with failed | ⟨_, _, built, _, route⟩
    · rw [build] at failed
      cases failed
    rw [build] at built
    cases built
    rcases route with failed | ⟨_, _, checked, _, route⟩
    · rw [setup] at failed
      cases failed
    rw [setup] at checked
    cases checked
    rcases route with failed | ⟨_, _, reified, response⟩
    · rw [done] at failed
      cases failed
      exact ⟨rfl, rfl⟩
    rw [done] at reified
    cases reified
    exact response
  · intro response
    refine ⟨warned, warning, .inr ⟨base, prepared, build, request,
      .inr ⟨ctx, configured, setup, configuredPolicy, ?_⟩⟩⟩
    cases outcome with
    | error err =>
      obtain ⟨rfl, rfl⟩ := response
      exact .inl done
    | ok out => exact .inr ⟨out, installed, done, response⟩

end InstallCommand

namespace Runtime.Reify

/-- Tie both installers' lock checks to the same schedule as the
    publication or preview. The commit witnesses include the writer and
    removal of staging. They do not model the external filesystem. -/
def CiInstallation (ctx : Context) (out : Completed) (dry : Bool) : Prop :=
  ∃ s : Scheduled, s.ctx.cmd = "ci" ∧ s.ctx.dry = dry ∧
    (s.cleanup = [] ∨ (dry = false ∧
      s.cleanup = s.tree.opts.root :: s.tree.opts.workspaces.map Prod.snd)) ∧
    (∃ locked observed,
      CanReturn (Reify.loadCiLock ctx.config.graph ctx.config.lock) (.ok locked) ∧
      CanReturn (Extension.fingerprint ctx.config.graph.root ctx.config.graph.extension.file)
        (.ok observed) ∧
      Install.Ci.Synchronized s.solution.state locked s.tree s.solution.patches
        s.solution.extensionHash (.ok observed)) ∧
    (if dry then
      s.cleanup = [] ∧ ∀ job : Publication (policy s), job.writes = []
    else if ctx.cfg.string "install-strategy" = "linked" then
      ∃ file plan, Linked.Committed s file plan out
    else
      ∃ file, CiCommit s file out (!ctx.noBuild))

theorem ci_installation (ctx : Context) (out : Completed)
    (ci : ctx.cmd = "ci") (project : ctx.cfg.isGlobal = false)
    (done : CanReturn (reify ctx none) (.ok out)) :
    CiInstallation ctx out ctx.dry := by
  by_cases linked : ctx.cfg.string "install-strategy" = "linked"
  · obtain ⟨s, _, plan, _, cmd, dry, cleanup, checked, delivery⟩ :=
      Linked.reify_ci_linked ctx none out ci project linked done
    refine ⟨s, cmd, dry, cleanup, checked, ?_⟩
    split at delivery
    · rename_i preview
      simp only [preview, ite_true]
      exact ⟨delivery.1, delivery.2.2⟩
    · rename_i real
      simp only [real, linked, ite_true]
      obtain ⟨file, _, committed⟩ := delivery
      exact ⟨file, plan, committed⟩
  · obtain ⟨_, _, _, _, _, s, _, _, _, _, _, cmd, dry, cleanup, checked, delivery⟩ :=
      reify_ci_writes ctx none out ci project linked done
    refine ⟨s, cmd, dry, cleanup, checked, ?_⟩
    split at delivery
    · rename_i preview
      simp only [preview, ite_true]
      exact delivery.2
    · rename_i real
      simp only [real, ite_false, linked]
      obtain ⟨file, _, committed⟩ := delivery
      exact ⟨file, committed⟩

/-- Ordinary completion with an error from a change hook requires both
    a real install and at least one planned change. -/
theorem on_changes_error (ctx : Context) (out : Completed) (result : Result)
    (failed : CanReturn (onChanges ctx out) (some result)) :
    ctx.cfg.flag "ignore-scripts" = false ∧ ctx.dry = false ∧
      out.plan.changes.isEmpty = false := by
  unfold onChanges at failed
  split at failed
  · rename_i root found
    have ran : ctx.access.hooks ctx.dry ctx.cfg.isGlobal ctx.cfg.ignorePackageScripts
        (!out.plan.changes.isEmpty) root.pkg ≠ [] := by
      intro empty
      simp only [empty, List.forIn_nil] at failed
      cases pure_return failed
    unfold Lifecycle.Reify.Access.hooks Lifecycle.Reify.root at ran
    split at ran
    · exact False.elim (ran rfl)
    split at ran
    · exact False.elim (ran rfl)
    rename_i enabled
    simp only [Bool.not_not, Bool.or_eq_true, not_or, Bool.not_eq_true] at enabled
    exact ⟨(Bool.or_eq_false_iff.mp enabled.1.2).1, enabled.1.1.1, enabled.2⟩
  · cases pure_return failed

theorem after_install_error (ctx : Context) (result : Result)
    (failed : CanReturn (RootScripts.run ctx .afterInstall) (.error result)) :
    ctx.cfg.flag "ignore-scripts" = false := by
  cases ignored : ctx.cfg.flag "ignore-scripts" with
  | false => rfl
  | true =>
    have skipped : RootScripts.events ctx .afterInstall = [] := by
      simp [RootScripts.events, Lifecycle.Install.events, ignored]
    unfold RootScripts.run at failed
    simp only [skipped, List.forIn_nil] at failed
    cases pure_return failed

/-- A nonzero command exit after successful reification. Only the change
    hooks require a non-preview with changes. Root lifecycle events are
    not suppressed by dry-run or lock-only. -/
def CiLateFailure (ctx : Context) (out : Completed) (result : Result)
    (installed stop : ST.Internal.Void IO.RealWorld) : Prop :=
  ∃ printed, Script.diagnostic out.messages installed = .ok () printed ∧
    ((ctx.cfg.flag "ignore-scripts" = false ∧ ctx.dry = false ∧
        out.plan.changes.isEmpty = false ∧ onChanges ctx out printed = .ok (some result) stop) ∨
      ∃ changed, onChanges ctx out printed = .ok none changed ∧
        ((ctx.cfg.flag "ignore-scripts" = false ∧
          RootScripts.run ctx .afterInstall (pure ()) changed = .ok (.error result) stop) ∨
          ∃ started ended,
            RootScripts.run ctx .afterInstall (pure ()) changed = .ok (.ok started) ended ∧
            report ctx {out with messages := ""} ended = .ok result stop ∧
            ReportFailure ctx out result))

theorem ci_late_failure (ctx : Context) (out : Completed) (result : Result)
    (installed stop : ST.Internal.Void IO.RealWorld)
    (ci : ctx.cmd = "ci") (bad : result.exitCode ≠ 0)
    (returned : AfterReify ctx out result installed stop) :
    CiLateFailure ctx out result installed stop := by
  obtain ⟨printed, notices, route⟩ := returned
  refine ⟨printed, notices, ?_⟩
  rcases route with failed | ⟨changed, hooks, route⟩
  · obtain ⟨enabled, real, changes⟩ :=
      on_changes_error ctx out result ⟨printed, stop, failed⟩
    exact .inl ⟨enabled, real, changes, failed⟩
  refine .inr ⟨changed, hooks, ?_⟩
  rcases route with failed | ⟨started, ended, scripts, rendered⟩
  · exact .inl ⟨after_install_error ctx result ⟨changed, stop, failed⟩, failed⟩
  exact .inr ⟨started, ended, scripts, rendered,
    report_ci_nonzero ctx out result ci bad ⟨ended, stop, rendered⟩⟩

end Runtime.Reify

namespace InstallCommand

/-- A failing command may already have committed the install. Preserve
    the checked schedule and its actual commit evidence in that case,
    and distinguish post-install failures even on the dry-run route. -/
theorem ci_post_nonzero (loaded : Loaded) (doc : CommandDoc) (args : List String)
    (outer : Option Script.Session) (ctx : Reify.Context) (out : Reify.Completed)
    (result : Result) (start configured installed stop : ST.Internal.Void IO.RealWorld)
    (ci : doc.path = "ci") (ready : CiReady loaded doc args outer ctx start configured)
    (done : Reify.reify ctx none configured = .ok (.ok out) installed)
    (returned : run loaded doc args outer start = .ok result stop)
    (bad : result.exitCode ≠ 0) :
    Reify.CiInstallation ctx out (loaded.config.flag "dry-run") ∧
    Reify.CiLateFailure ctx out result installed stop ∧
    (loaded.config.flag "ignore-scripts" = true → Reify.ReportFailure ctx out result) := by
  obtain ⟨_, request, cmd, cfg, project, _⟩ :=
    ci_ready_request loaded doc args outer ctx start configured ci ready
  have checked := Reify.ci_installation ctx out cmd project ⟨configured, installed, done⟩
  have dry := request.2.2.1
  rw [dry] at checked
  have stages := (ci_delivery_iff loaded doc args outer ctx (.ok out) result
    start configured installed stop ci ready done).mp returned
  have failure := Reify.ci_late_failure ctx out result installed stop cmd bad stages
  refine ⟨checked, failure, ?_⟩
  intro ignored
  rcases failure with ⟨_, _, ⟨enabled, _⟩ | ⟨_, _, ⟨enabled, _⟩ | ⟨_, _, _, _, result⟩⟩⟩
  · simp [cfg, ignored] at enabled
  · simp [cfg, ignored] at enabled
  · exact result

end InstallCommand

end Vnpm
