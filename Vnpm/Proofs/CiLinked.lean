import Vnpm.Proofs.CiDelivery
import Vnpm.Proofs.DiffChildren

namespace Vnpm.Runtime

open MonadAttach IOResult

namespace Transaction

private theorem throw_not_return {α : Type} (err : IO.Error) (value : α) :
    ¬ CanReturn (throw err : IO α) value := by
  rintro ⟨_, _, run⟩
  contradiction

/-- A normal return preserves the callback's result. In the rejection
    branch the same session must also have completed rollback and the
    recovery notification. Acceptance requires staging cleanup. An
    exceptional exit supplies no such evidence. -/
theorem with_session_observed_return {α : Type} {root : System.FilePath} {work : Session → IO α}
    {failed : α → String → BaseIO Unit}
    {before : Install.Transaction.Action → IO Unit} {reject : α → Bool}
    {recovered : Nat → Nat → IO Unit} {value : α}
    (ok : CanReturn (withSessionObserved root work failed before reject recovered) value) :
    ∃ tx, tx.root = root ∧ CanReturn (work tx) value ∧
      (reject value = true → ∃ dt, CanReturn tx.rollback dt ∧
        CanReturn (recovered dt.cleanup dt.restore) ()) ∧
      (reject value = false → CanReturn (IO.FS.removeDirAll (tx.root / tx.staging)) ()) := by
  unfold withSessionObserved at ok
  obtain ⟨_, _, ok⟩ := bind_return ok
  obtain ⟨_, _, ok⟩ := bind_return ok
  obtain ⟨_, _, ok⟩ := bind_return ok
  extract_lets -underBinder tx at ok
  obtain ⟨_, _, ok⟩ := bind_return ok
  obtain ⟨result, body, ended⟩ := bind_return ok
  rcases catch_return body with normal | ⟨_, recovery⟩
  · obtain ⟨_, _, performed⟩ := bind_return normal
    split at ended
    · rename_i rejected
      obtain ⟨dt, restored, ended⟩ := bind_return ended
      obtain ⟨u, notified, done⟩ := bind_return ended
      cases pure_return done
      rcases catch_return restored with rolled | ⟨_, bad⟩
      · exact ⟨tx, rfl, performed, fun _ => ⟨dt, rolled, notified⟩,
          fun accepted => by rw [accepted] at rejected; contradiction⟩
      · obtain ⟨_, _, thrown⟩ := bind_return bad
        exact False.elim (throw_not_return _ _ thrown)
    · rename_i accepted
      obtain ⟨_, cleanup, done⟩ := bind_return ended
      cases pure_return done
      rcases catch_return cleanup with removed | ⟨_, bad⟩
      · exact ⟨tx, rfl, performed, fun h => False.elim (accepted h), fun _ => removed⟩
      · exact False.elim (throw_not_return _ _ bad)
  · obtain ⟨_, _, recovery⟩ := bind_return recovery
    obtain ⟨_, _, failed⟩ := bind_return recovery
    exact False.elim (throw_not_return _ _ failed)

/-- The original interface uses a no-op failure observer. -/
theorem with_session_return {α : Type} {root : System.FilePath} {work : Session → IO α}
    {before : Install.Transaction.Action → IO Unit} {reject : α → Bool}
    {recovered : Nat → Nat → IO Unit} {value : α}
    (ok : CanReturn (withSession root work before reject recovered) value) :
    ∃ tx, tx.root = root ∧ CanReturn (work tx) value ∧
      (reject value = true → ∃ dt, CanReturn tx.rollback dt ∧
        CanReturn (recovered dt.cleanup dt.restore) ()) ∧
      (reject value = false → CanReturn (IO.FS.removeDirAll (tx.root / tx.staging)) ()) := by
  unfold withSession at ok
  exact with_session_observed_return ok

/-- Opening the same prefix advances both computations to the same
    intermediate state. A failed prefix returns the identical error. -/
private theorem identical_prefix {α β : Type} {call : IO β} {left right : β → IO α}
    {start : ST.Internal.Void IO.RealWorld}
    {diagnosis : EST.Out IO.Error IO.RealWorld α → EST.Out IO.Error IO.RealWorld α → Prop}
    (next : ∀ x s, CanReturn call x →
      left x s = right x s ∨ diagnosis (left x s) (right x s)) :
    ((call >>= left : IO α) start = (call >>= right : IO α) start ∨
      diagnosis ((call >>= left : IO α) start) ((call >>= right : IO α) start)) := by
  change EST.bind call left start = EST.bind call right start ∨
    diagnosis (EST.bind call left start) (EST.bind call right start)
  unfold EST.bind
  cases h : call start with
  | error => exact .inl rfl
  | ok x s => exact next x s ⟨start, s, h⟩

private theorem recovered_ok {α β : Type} {act : IO α} (handle : IO.Error → IO α)
    (cont : α → IO β) {state after : ST.Internal.Void IO.RealWorld} {x : α}
    (h : act state = .ok x after) :
    ((tryCatch act handle >>= cont : IO β) state) = (cont x) after := by
  change EST.bind (EST.tryCatch act handle) cont state = _
  simp only [EST.bind, EST.tryCatch, h]

private theorem recovered_error {α β : Type} {act : IO α} (handle : IO.Error → IO α)
    (cont : α → IO β) {state after : ST.Internal.Void IO.RealWorld} {e : IO.Error}
    (h : act state = .error e after) :
    ((tryCatch act handle >>= cont : IO β) state) = ((handle e >>= cont : IO β) after) := by
  change EST.bind (EST.tryCatch act handle) cont state = EST.bind (handle e) cont after
  simp only [EST.bind, EST.tryCatch, h]

/-- Only a structured rejection followed by a failed rollback can change
    the final IO state. In that branch the callback receives the rejected
    value and the exact diagnostic. Both interfaces raise that diagnostic. -/
def RollbackNotice {α : Type} (root : System.FilePath) (work : Session → IO α)
    (failed : α → String → BaseIO Unit) (reject : α → Bool)
    (observed quiet : EST.Out IO.Error IO.RealWorld α) : Prop :=
  ∃ (tx : Session) (value : α) (recovery : IO.Error)
      (start during : ST.Internal.Void IO.RealWorld),
    let report := s!"Rollback failed: {recovery}\nBackups retained in {tx.root / tx.staging}"
    tx.root = root ∧ CanReturn (work tx) value ∧ reject value = true ∧
    tx.rollback start = .error recovery during ∧
    observed = .error (IO.userError report) ((failed value report) during).state ∧
    quiet = .error (IO.userError report) during

theorem with_session_observed_diagnosis {α : Type} (root : System.FilePath)
    (work : Session → IO α) (failed : α → String → BaseIO Unit)
    (before : Install.Transaction.Action → IO Unit) (reject : α → Bool)
    (recovered : Nat → Nat → IO Unit) (start : ST.Internal.Void IO.RealWorld) :
    let observed := (withSessionObserved root work failed before reject recovered) start
    let quiet := (withSession root work before reject recovered) start
    observed = quiet ∨ RollbackNotice root work failed reject observed quiet := by
  unfold withSession withSessionObserved
  dsimp only
  apply identical_prefix
  intro _ _ _
  apply identical_prefix
  intro name _ _
  apply identical_prefix
  intro journal _ _
  apply identical_prefix
  intro _ _ _
  apply identical_prefix
  intro value state callback
  split
  · rename_i rejected
    let tx : Session := {root, staging := ".vnpm-" ++ name, journal, before}
    have performed : CanReturn (work tx) value := by
      rcases catch_return callback with normal | ⟨_, recovery⟩
      · exact (bind_return normal).choose_spec.2
      · obtain ⟨_, _, recovery⟩ := bind_return recovery
        obtain ⟨_, _, ⟨_, _, bad⟩⟩ := bind_return recovery
        contradiction
    cases h : tx.rollback state with
    | ok dt after =>
      left
      rw [recovered_ok _ _ h, recovered_ok _ _ h]
    | error e during =>
      right
      rw [recovered_error _ _ h, recovered_error _ _ h]
      exact ⟨tx, value, e, state, during, rfl, performed, rejected, h, rfl, rfl⟩
  · exact .inl rfl

private theorem prefix_ok {α β : Type} {act : IO α} (cont : α → IO β)
    {state after : ST.Internal.Void IO.RealWorld} {x : α}
    (h : act state = .ok x after) :
    ((act >>= cont : IO β) state) = (cont x) after := by
  change EST.bind act cont state = _
  simp only [EST.bind, h]

/-- Exact exceptional exit for a rejected value and a failed rollback.
    The premises identify the actual sequential IO prefix, without
    assuming that a callback mutates the state or that recovery succeeds. -/
theorem with_session_rollback_failure {α : Type} (root : System.FilePath)
    (work : Session → IO α) (failed : α → String → BaseIO Unit)
    (before : Install.Transaction.Action → IO Unit) (reject : α → Bool)
    (recovered : Nat → Nat → IO Unit) (nonce : String) (value : α) (cause : IO.Error)
    (start valid named created ready done broken : ST.Internal.Void IO.RealWorld)
    (checked : requireRoot root start = .ok () valid)
    (id : uuid valid = .ok nonce named) :
    let journal := IO.mkRef (#[] : Array Install.Transaction.Action) named
    let tx : Session := {root, staging := ".vnpm-" ++ nonce, journal := journal.val, before}
    let dir := tx.root / tx.staging
    let report := s!"Rollback failed: {cause}\nBackups retained in {dir}"
    IO.FS.createDir dir journal.state = .ok () created →
    IO.setAccessRights dir {user := {read := true, write := true, execution := true}}
      created = .ok () ready →
    work tx ready = .ok value done → reject value = true →
    tx.rollback done = .error cause broken →
    withSessionObserved root work failed before reject recovered start =
      .error (IO.userError report) ((failed value report) broken).state := by
  intro journal tx dir report createdOK permissions result denied rollback
  have ref : (liftM (IO.mkRef (#[] : Array Install.Transaction.Action)) :
      IO (IO.Ref (Array Install.Transaction.Action))) named = .ok journal.val journal.state := rfl
  have body : (do
      IO.setAccessRights dir {user := {read := true, write := true, execution := true}}
      work tx : IO α) created = .ok value done := by
    rw [prefix_ok _ permissions]
    exact result
  unfold withSessionObserved
  rw [prefix_ok _ checked, prefix_ok _ id, prefix_ok _ ref, prefix_ok _ createdOK,
    recovered_ok _ _ body]
  simp only [denied, ite_true]
  rw [recovered_error _ _ rollback]
  rfl

/-- For both installers an observer can be notified only with an
    original structured error. It is that error, together with the
    failed recovery diagnostic, that reaches rollbackFailed. -/
theorem reify_observer_notice (root : System.FilePath) (work : Session → IO Reify.Outcome)
    (obs : Reify.Observer) (start : ST.Internal.Void IO.RealWorld) :
    let actual := withSessionObserved root work obs.failed (fun _ => pure ()) Reify.rejected
      obs.recovered start
    let quiet := withSession root work (fun _ => pure ()) Reify.rejected obs.recovered start
    actual = quiet ∨
      ∃ (tx : Session) (err : CLI.Result) (cause : IO.Error)
          (done broken : ST.Internal.Void IO.RealWorld),
        let report := s!"Rollback failed: {cause}\nBackups retained in {tx.root / tx.staging}"
        tx.root = root ∧ CanReturn (work tx) (.error err) ∧
        tx.rollback done = .error cause broken ∧
        actual = .error (IO.userError report) ((obs.rollbackFailed err report) broken).state ∧
        quiet = .error (IO.userError report) broken := by
  rcases with_session_observed_diagnosis root work obs.failed (fun _ => pure ())
      Reify.rejected obs.recovered start with same | ⟨tx, value, cause, done, broken, notice⟩
  · exact .inl same
  obtain ⟨origin, returned, denied, rolled, observed, quiet⟩ := notice
  cases value with
  | ok => contradiction
  | error err => exact .inr ⟨tx, err, cause, done, broken, origin, returned, rolled, observed, quiet⟩

/-- Read-back must agree with the expected contents or absence. -/
theorem write_check_return (root : System.FilePath) (w : Write)
    (ok : CanReturn (w.check root) ()) : CanReturn (read? root w.rel) w.expected := by
  unfold Write.check at ok
  obtain ⟨actual, read, checked⟩ := bind_return ok
  split at checked
  · rename_i same
    rw [← eq_of_beq same]
    exact read
  · exact False.elim (throw_not_return _ _ checked)

/-- The first file is checked even if its proposed contents would be
    unchanged. For linked ci this suffices because the list is a singleton
    whenever metadata is present. -/
theorem write_head_return (tx : Session) (w : Write) (rest : List Write)
    (ok : CanReturn (tx.write (w :: rest)) ()) :
    CanReturn (read? tx.root w.rel) w.expected := by
  unfold Session.write at ok
  obtain ⟨staged, stagedOK, issued⟩ := bind_return ok
  simp only [List.forIn_cons] at stagedOK
  obtain ⟨head, first, _⟩ := bind_return stagedOK
  obtain ⟨_, checked, _⟩ := bind_return first
  exact write_check_return _ _ checked

end Transaction

namespace Reify

/-- Publication returns immediately when hidden metadata is disabled.
    Otherwise even ci converts a self-link to its physical package. -/
def publicationTree (s : Scheduled) (tree : Graph.Tree) : Graph.Tree :=
  if (policy s).hidden then Install.Diff.materialized tree else tree

theorem publication_tree_unchanged (s : Scheduled) (tree : Graph.Tree)
    (normal : ∀ loc n, tree.node? loc = some n → n.link ≠ some n.location) :
    publicationTree s tree = tree := by
  simp [publicationTree, Install.Diff.materialized_unchanged tree normal]

end Reify

namespace Linked

open Graph Install.Isolated Reify

/-- The audit and staging steps may update messages, observations and
    checked audit results. Track what governs cleanup and metadata policy. -/
def Preserves (before after : Prepared) : Prop :=
  after.ctx.cmd = before.ctx.cmd ∧ after.ctx.dry = before.ctx.dry ∧
  after.cleanup = before.cleanup ∧ after.solution = before.solution

theorem quick_preserves (s ready : Scheduled) (tree : Tree)
    (ok : CanReturn (quick s tree) ready) : Preserves s.toPrepared ready.toPrepared := by
  unfold quick at ok
  extract_lets c at ok
  split at ok
  · split at ok <;> cases pure_return ok <;> exact ⟨rfl, rfl, rfl, rfl⟩
  split at ok
  · cases pure_return ok; exact ⟨rfl, rfl, rfl, rfl⟩
  split at ok
  · cases pure_return ok; exact ⟨rfl, rfl, rfl, rfl⟩
  obtain ⟨_, _, ok⟩ := bind_return ok
  obtain ⟨_, _, ok⟩ := bind_return ok
  obtain ⟨result, _, ok⟩ := bind_return ok
  split at ok
  · obtain ⟨_, _, ok⟩ := bind_return ok
    cases pure_return ok
    exact ⟨rfl, rfl, rfl, rfl⟩
  · cases pure_return ok; exact ⟨rfl, rfl, rfl, rfl⟩

/-- A successful ExceptT continuation needs a successful first step.
    Both return witnesses use the same intermediate value. -/
theorem except_bind {ε α β : Type} {act : ExceptT ε IO α}
    {f : α → ExceptT ε IO β} {b : β} (ok : CanReturn (act >>= f).run (.ok b)) :
    ∃ a, CanReturn act.run (.ok a) ∧ CanReturn (f a).run (.ok b) := by
  obtain ⟨result, ran, done⟩ := bind_return ok
  cases result with
  | error => cases pure_return done
  | ok a => exact ⟨a, ran, done⟩

/-- Lifting an IO action into ExceptT preserves its returned value. -/
theorem lift_return {ε α : Type} {act : IO α} {a : α}
    (ok : CanReturn (ExceptT.lift (ε := ε) act).run (.ok a)) : CanReturn act a := by
  change CanReturn (do pure (Except.ok (ε := ε) (← act))) (.ok a) at ok
  obtain ⟨b, step, ok⟩ := bind_return ok
  cases pure_return ok
  exact step

theorem prepare_preserves (s ready : Scheduled) (tx : Transaction.Session) (l : Layout)
    (plan : Plan) (files : Staged)
    (ok : CanReturn (prepare s tx l plan).run (.ok (ready, files))) :
    Preserves s.toPrepared ready.toPrepared := by
  unfold prepare at ok
  obtain ⟨_, _, ok⟩ := except_bind ok
  obtain ⟨_, _, ok⟩ := except_bind ok
  obtain ⟨audited, checked, ok⟩ := except_bind ok
  obtain ⟨_, _, ok⟩ := except_bind ok
  obtain ⟨_, _, ok⟩ := except_bind ok
  obtain ⟨_, _, ok⟩ := except_bind ok
  obtain ⟨_, _, ok⟩ := except_bind ok
  cases pure_return ok
  exact quick_preserves _ _ _ (lift_return checked)

/-- The supplied snapshot selects the actual branch. The preview case
    returns the report on the logical tree. A supplied snapshot requires
    a successful call to the transaction-backed installer. -/
theorem execute_branch (p : Prepared) (snap : Option Snapshot) (out : Completed)
    (ok : CanReturn (execute p snap) (.ok out)) :
    ∃ (s : Scheduled) (layout : Layout) (plan : Plan) (logical : Tree),
      Preserves p s.toPrepared ∧
      match snap with
      | none => finish s plan logical = .ok out
      | some file => CanReturn (install s file layout plan logical) (.ok out) := by
  unfold execute at ok
  extract_lets -underBinder ctx fail at ok
  obtain ⟨returned, ran, final⟩ := bind_return ok
  rcases catch_return ran with ran | ⟨_, failed⟩
  case inr =>
    cases pure_return failed
    cases pure_return final
  split at ran
  · obtain ⟨_, failed, early⟩ := bind_return ran
    obtain ⟨_, _, failed⟩ := bind_return failed
    cases pure_return failed
    cases pure_return early
    cases pure_return final
  obtain ⟨graph, _, ran⟩ := bind_return ran
  obtain ⟨_, _, ran⟩ := bind_return ran
  split at ran
  · obtain ⟨_, failed, early⟩ := bind_return ran
    obtain ⟨_, _, failed⟩ := bind_return failed
    cases pure_return failed
    cases pure_return early
    cases pure_return final
  obtain ⟨layout, _, ran⟩ := bind_return ran
  extract_lets -underBinder only filter gotInventory at ran
  obtain ⟨actual, ran⟩ : ∃ x, CanReturn (gotInventory x) returned := by
    split at ran
    · exact ⟨none, ran⟩
    obtain ⟨scanned, _, ran⟩ := bind_return ran
    cases scanned with
    | error _ =>
      obtain ⟨_, failed, early⟩ := bind_return ran
      obtain ⟨_, _, failed⟩ := bind_return failed
      cases pure_return failed
      cases pure_return early
      cases pure_return final
    | ok tree => exact ⟨some tree, ran⟩
  unfold gotInventory at ran
  extract_lets -underBinder gotObservation at ran
  obtain ⟨obs, ran⟩ : ∃ x, CanReturn (gotObservation x) returned := by
    split at ran
    · exact ⟨{}, ran⟩
    · obtain ⟨x, _, ran⟩ := bind_return ran
      exact ⟨x, ran⟩
  unfold gotObservation at ran
  obtain ⟨_, _, ran⟩ := bind_return ran
  extract_lets -underBinder gotStart at ran
  have ran : CanReturn (gotStart ()) returned := by
    split at ran
    · obtain ⟨_, _, ran⟩ := bind_return ran
      exact ran
    · exact ran
  unfold gotStart at ran
  extract_lets -underBinder buildPlan planned at ran
  generalize planned = chosen at ran
  cases chosen
  · obtain ⟨_, failed, early⟩ := bind_return ran
    obtain ⟨_, _, failed⟩ := bind_return failed
    cases pure_return failed
    cases pure_return early
    cases pure_return final
  obtain ⟨⟨changes, sources⟩, _, ran⟩ := bind_return ran
  dsimp -zeta only at ran
  extract_lets -underBinder gotStop at ran
  have ran : CanReturn (gotStop ()) returned := by
    split at ran
    · obtain ⟨_, _, ran⟩ := bind_return ran
      exact ran
    · exact ran
  unfold gotStop at ran
  extract_lets -underBinder initial gotLogical at ran
  obtain ⟨logical, ran⟩ : ∃ tree, CanReturn (gotLogical tree) returned := by
    split at ran
    · obtain ⟨bundled, _, ran⟩ := bind_return ran
      cases bundled with
      | error =>
        cases pure_return ran
        cases pure_return final
      | ok report => exact ⟨report.inventory.tree, ran⟩
    · exact ⟨p.tree, ran⟩
  unfold gotLogical at ran
  extract_lets -underBinder gotAudit at ran
  obtain ⟨s, kept, ran⟩ :
      ∃ s : Scheduled, Preserves p s.toPrepared ∧ CanReturn (gotAudit s) returned := by
    split at ran
    · obtain ⟨ready, checked, ran⟩ := bind_return ran
      obtain ⟨err, _, ran⟩ := bind_return ran
      cases err with
      | some =>
        cases pure_return ran
        cases pure_return final
      | none => exact ⟨ready, quick_preserves initial ready logical checked, ran⟩
    · exact ⟨initial, ⟨rfl, rfl, rfl, rfl⟩, ran⟩
  refine ⟨s, layout, changes, logical, kept, ?_⟩
  unfold gotAudit at ran
  cases snap with
  | none =>
    obtain ⟨_, report, ran⟩ := bind_return ran
    cases pure_return ran
    cases pure_return final
    exact pure_return report
  | some file =>
    obtain ⟨_, installed, ran⟩ := bind_return ran
    cases pure_return ran
    cases pure_return final
    exact installed

/-- With a linked cache the only possible ci entry uses the cache's
    serialization. Scheduled cleanup expects the file to be absent.
    Otherwise the staged write checks against the current snapshot. -/
def HiddenWrites (s : Scheduled) (snap : Snapshot) (modules : Bool) (cache : Lockfile.State)
    (writes : List Transaction.Write) : Prop :=
  if (policy s).hidden && modules then
    ∃ prior content,
      writes = [⟨Install.Save.hiddenFile, prior, content⟩] ∧
      CanReturn (lockContents s cache).run (.ok content) ∧
      (if s.cleanup.isEmpty then snap.content Install.Save.hiddenFile = .ok prior
       else prior = none)
  else writes = []

/-- Supplying the linked cache disables the auxiliary Yarn refresh in
    ci. The actual publication list is either empty or exactly one hidden
    npm lockfile. This refines the general policy's target set. -/
theorem ci_publication (s : Scheduled) (snap : Snapshot) (visible : Tree) (modules : Bool)
    (cache : Lockfile.State) (job : Publication (policy s)) (ci : s.ctx.cmd = "ci")
    (ok : CanReturn (publication s snap visible modules (some cache)).run (.ok job)) :
    job.tree = publicationTree s visible ∧ HiddenWrites s snap modules cache job.writes := by
  unfold publication at ok
  extract_lets -underBinder cfg p normalized sol at ok
  have noManifest : p.manifests = false := by
    simp [p, policy, Install.Save.Policy.manifests, Install.Save.Policy.project, ci]
  have noLock : p.lock = false := by
    simp [p, policy, Install.Save.Policy.lock, Install.Save.Policy.project, ci]
  cases gate : p.hidden with
  | false =>
    simp -zeta only [gate, Bool.not_false, ite_true] at ok
    cases pure_return ok
    change (policy s).hidden = false at gate
    simp [HiddenWrites, publicationTree, gate]
  | true =>
    simp -zeta only [gate, Bool.not_true, Bool.false_eq_true, ite_false] at ok
    simp -zeta only [Install.Save.Policy.missingAdd, noManifest, Bool.false_and, Bool.false_eq_true,
      dite_false, ite_false] at ok
    extract_lets -underBinder gotChanges at ok
    obtain ⟨changes, chosen, ok⟩ := except_bind ok
    cases pure_return chosen
    unfold gotChanges at ok
    obtain ⟨_, _, ok⟩ := except_bind ok
    obtain ⟨files, selected, ok⟩ := except_bind ok
    cases pure_return selected
    obtain ⟨_, _, ok⟩ := except_bind ok
    extract_lets -underBinder state gotLock at ok
    simp only [noLock, Bool.false_eq_true, ite_false] at ok
    unfold gotLock at ok
    obtain ⟨_, _, ok⟩ := except_bind ok
    extract_lets -underBinder gotHidden gotContents at ok
    obtain ⟨writes, expected, ok⟩ : ∃ files : Array Transaction.Write,
        HiddenWrites s snap modules cache files.toList ∧
        CanReturn (gotHidden () files).run (.ok job) := by
      cases modules with
      | false => exact ⟨#[], by simp [HiddenWrites], ok⟩
      | true =>
        obtain ⟨content, serialized, ok⟩ := except_bind ok
        unfold gotContents at ok
        extract_lets -underBinder gotPrior at ok
        obtain ⟨prior, expected, ok⟩ : ∃ prior,
            (if s.cleanup.isEmpty then snap.content Install.Save.hiddenFile = .ok prior
             else prior = none) ∧ CanReturn (gotPrior prior).run (.ok job) := by
          split at ok
          · rename_i retain
            obtain ⟨prior, old, ok⟩ := except_bind ok
            refine ⟨prior, ?_, ok⟩
            simp only [retain, ite_true]
            cases h : snap.content Install.Save.hiddenFile <;> rw [h] at old <;>
              cases pure_return old <;> rfl
          · rename_i fresh
            obtain ⟨prior, old, ok⟩ := except_bind ok
            cases pure_return old
            exact ⟨none, by simp [fresh], ok⟩
        refine ⟨#[⟨Install.Save.hiddenFile, prior, content⟩], ?_, ok⟩
        unfold HiddenWrites
        change (policy s).hidden = true at gate
        simp only [gate, Bool.and_self, ite_true]
        exact ⟨prior, content, rfl, serialized, expected⟩
    unfold gotHidden at ok
    extract_lets -underBinder gotYarn at ok
    simp only [noLock, Option.isNone_some, Bool.or_false, Bool.and_false, Bool.false_eq_true,
      ite_false] at ok
    unfold gotYarn at ok
    split at ok
    · cases pure_return ok
      change (policy s).hidden = true at gate
      exact ⟨by simp [publicationTree, gate, normalized], expected⟩
    · cases pure_return ok

theorem ci_publication_unchanged (s : Scheduled) (snap : Snapshot) (visible : Tree) (modules : Bool)
    (cache : Lockfile.State) (job : Publication (policy s)) (ci : s.ctx.cmd = "ci")
    (normal : ∀ loc n, visible.node? loc = some n → n.link ≠ some n.location)
    (ok : CanReturn (publication s snap visible modules (some cache)).run (.ok job)) :
    job.tree = visible ∧ HiddenWrites s snap modules cache job.writes := by
  rw [← publication_tree_unchanged s visible normal]
  exact ci_publication s snap visible modules cache job ci ok

/-- A successful save reaches the session writer with the very same list,
    whether the surrounding observer is enabled or disabled. -/
theorem save_writes_return (s : Scheduled) (tx : Transaction.Session)
    (writes : List Transaction.Write) (ok : CanReturn (saveWrites s tx writes) ()) :
    CanReturn (tx.write writes) () := by
  unfold saveWrites at ok
  extract_lets -underBinder gotStart at ok
  have ok : CanReturn (gotStart ()) () := by
    split at ok
    · obtain ⟨_, _, ok⟩ := bind_return ok
      exact ok
    · exact ok
  exact (bind_return ok).choose_spec.1

/-- Every proposed linked ci update passed the read-back check. This is
    a condition on the IO result, with no assumption of disk stability. -/
theorem hidden_checked (s : Scheduled) (snap : Snapshot) (modules : Bool) (cache : Lockfile.State)
    (tx : Transaction.Session) (writes : List Transaction.Write)
    (planned : HiddenWrites s snap modules cache writes) (ok : CanReturn (tx.write writes) ()) :
    ∀ w ∈ writes, CanReturn (Transaction.read? tx.root w.rel) w.expected := by
  unfold HiddenWrites at planned
  split at planned
  · obtain ⟨prior, content, rfl, _, _⟩ := planned
    intro w mem
    obtain rfl := List.mem_singleton.mp mem
    exact Transaction.write_head_return tx _ [] ok
  · rw [planned]
    simp

/-- The installation callback must check the snapshot, perform cleanup on
    the authorized list, accept the report, and pass the same publication
    to saveWrites. Each CanReturn is an observation about the IO return. -/
def Committed (s : Scheduled) (snap : Snapshot) (plan : Plan) (out : Completed) : Prop :=
  CanReturn snap.check () ∧
  ∃ (tx : Transaction.Session) (current : Scheduled) (visible : Tree) (present : Bool)
      (cache : Lockfile.State) (job : Publication (policy current)),
    tx.root = snap.root ∧ Preserves s.toPrepared current.toPrepared ∧
    CanReturn (clean tx s.cleanup) () ∧
    CanReturn (publication current snap visible present (some cache)).run (.ok job) ∧
    (s.ctx.cmd = "ci" →
      job.tree = publicationTree current visible ∧ HiddenWrites current snap present cache job.writes ∧
      ∀ w ∈ job.writes, CanReturn (Transaction.read? snap.root w.rel) w.expected) ∧
    job.complete (finish {current with messages := current.messages ++ job.messages} plan job.tree) = .ok out ∧
    (s.ctx.cmd = "ci" →
      finish {current with messages := current.messages ++ job.messages} plan job.tree = .ok out) ∧
    CanReturn (saveWrites current tx job.writes) () ∧
    CanReturn (tx.write job.writes) () ∧
    CanReturn (IO.FS.removeDirAll (tx.root / tx.staging)) ()

theorem install_commit (s : Scheduled) (snap : Snapshot) (layout : Layout) (plan : Plan)
    (logical : Tree) (out : Completed)
    (ok : CanReturn (install s snap layout plan logical) (.ok out)) : Committed s snap plan out := by
  unfold install at ok
  extract_lets -underBinder cfg only obs gotStart at ok
  have ok : CanReturn (gotStart ()) (.ok out) := by
    split at ok
    · obtain ⟨_, _, ok⟩ := bind_return ok
      exact ok
    · exact ok
  unfold gotStart at ok
  split at ok
  · obtain ⟨_, _, err⟩ := bind_return ok
    cases pure_return err
  obtain ⟨todo, _, ok⟩ := bind_return ok
  split at ok
  · obtain ⟨_, _, err⟩ := bind_return ok
    cases pure_return err
  obtain ⟨retained, _, ok⟩ := bind_return ok
  extract_lets -underBinder gotLabels at ok
  obtain ⟨labels, ok⟩ : ∃ x, CanReturn (gotLabels x) (.ok out) := by
    split at ok
    · exact ⟨{}, ok⟩
    · obtain ⟨labels, _, ok⟩ := bind_return ok
      exact ⟨labels, ok⟩
  unfold gotLabels at ok
  extract_lets -underBinder gotRetire at ok
  have ok : CanReturn (gotRetire ()) (.ok out) := by
    split at ok
    · obtain ⟨_, _, ok⟩ := bind_return ok
      obtain ⟨_, _, ok⟩ := bind_return ok
      exact ok
    · exact ok
  obtain ⟨session, root, body, _, removed⟩ := Transaction.with_session_observed_return ok
  extract_lets -underBinder tx gotStage at body
  obtain ⟨ready, staged, kept, body⟩ :
      ∃ (next : Scheduled) (files : Staged), Preserves s.toPrepared next.toPrepared ∧
        CanReturn (gotStage (next, files)) (.ok out) := by
    split at body
    · exact ⟨s, {}, ⟨rfl, rfl, rfl, rfl⟩, body⟩
    obtain ⟨_, _, body⟩ := bind_return body
    obtain ⟨prepared, ran, body⟩ := bind_return body
    cases prepared with
    | error => cases pure_return body
    | ok pair =>
      rcases pair with ⟨next, files⟩
      obtain ⟨_, _, body⟩ := bind_return body
      exact ⟨next, files, prepare_preserves s next tx layout plan files ran, body⟩
  unfold gotStage at body
  dsimp -zeta only at body
  extract_lets -underBinder _ pending at body
  obtain ⟨_, _, body⟩ := bind_return body
  extract_lets -underBinder present at body
  obtain ⟨_, snapshot, body⟩ := bind_return body
  obtain ⟨_, cleaned, body⟩ := bind_return body
  extract_lets -underBinder gotBuild at body
  obtain ⟨built, body⟩ : ∃ x, CanReturn (gotBuild x) (.ok out) := by
    split at body
    · exact ⟨⟨staged.failed, layout, logical⟩, body⟩
    obtain ⟨_, _, body⟩ := bind_return body
    obtain ⟨_, _, body⟩ := bind_return body
    obtain ⟨_, _, body⟩ := bind_return body
    obtain ⟨result, _, body⟩ := bind_return body
    cases result with
    | error => cases pure_return body
    | ok built =>
      obtain ⟨_, _, body⟩ := bind_return body
      exact ⟨built, body⟩
  unfold gotBuild at body
  extract_lets -underBinder gotSweep at body
  have body : CanReturn (gotSweep ()) (.ok out) := by
    split at body
    · obtain ⟨_, _, body⟩ := bind_return body
      obtain ⟨_, _, body⟩ := bind_return body
      obtain ⟨_, _, body⟩ := bind_return body
      exact body
    · exact body
  unfold gotSweep at body
  extract_lets -underBinder _ current jobPlan at body
  obtain ⟨issued, publicationReturned, body⟩ := bind_return body
  cases issued with
  | error =>
    obtain ⟨_, _, body⟩ := bind_return body
    cases pure_return body
  | ok job =>
    obtain ⟨_, same, body⟩ := bind_return body
    cases pure_return same
    extract_lets -underBinder report at body
    obtain ⟨cache, _, authorized⟩ := except_bind publicationReturned
    split at body
    · rename_i denied
      rw [pure_return body] at denied
      contradiction
    obtain ⟨_, saved, body⟩ := bind_return body
    have written := save_writes_return _ _ _ saved
    refine ⟨snapshot, tx, current, built.logical, present, cache, job, root, kept, ?_, authorized,
      ?_, pure_return body, ?_, saved, written, removed rfl⟩
    · rw [← kept.2.2.1]
      exact cleaned
    · intro ci
      obtain ⟨tree, expected⟩ :=
        ci_publication current snap built.logical present cache job (kept.1.trans ci) authorized
      refine ⟨tree, expected, ?_⟩
      have sameRoot : tx.root = snap.root := root
      rw [← sameRoot]
      exact hidden_checked _ _ _ _ _ _ expected written
    · intro ci
      have noWrite : (policy current).manifests = false := by
        have command : current.ctx.cmd = "ci" := kept.1.trans ci
        simp [policy, Install.Save.Policy.manifests, Install.Save.Policy.project, command]
      have done := pure_return body
      rw [job.no_manifest _ noWrite] at done
      exact done

/-- Errors from install before the transaction can be due to task
    construction. A structured error returned after entering withSessionObserved
    requires the session's rollback and recovery notification. -/
theorem install_error (s : Scheduled) (snap : Snapshot) (layout : Layout) (plan : Plan)
    (logical : Tree) (err : CLI.Result)
    (failed : CanReturn (install s snap layout plan logical) (.error err)) :
    (∃ e, tasks layout plan.changes = .error e) ∨
    (∃ e, tasks layout plan.retainedLinks = .error e) ∨
      ∃ (tx : Transaction.Session) (dt : Transaction.Elapsed),
        tx.root = snap.root ∧ CanReturn tx.rollback dt ∧
        CanReturn (s.ctx.observer.recovered dt.cleanup dt.restore) () := by
  unfold install at failed
  extract_lets -underBinder cfg only obs gotStart at failed
  have failed : CanReturn (gotStart ()) (.error err) := by
    split at failed
    · obtain ⟨_, _, failed⟩ := bind_return failed
      exact failed
    · exact failed
  unfold gotStart at failed
  split at failed
  · exact .inl ⟨_, by assumption⟩
  obtain ⟨todo, _, failed⟩ := bind_return failed
  split at failed
  · exact .inr (.inl ⟨_, by assumption⟩)
  obtain ⟨retained, _, failed⟩ := bind_return failed
  extract_lets -underBinder gotLabels at failed
  obtain ⟨labels, failed⟩ : ∃ x, CanReturn (gotLabels x) (.error err) := by
    split at failed
    · exact ⟨{}, failed⟩
    · obtain ⟨labels, _, failed⟩ := bind_return failed
      exact ⟨labels, failed⟩
  unfold gotLabels at failed
  extract_lets -underBinder gotRetire at failed
  have failed : CanReturn (gotRetire ()) (.error err) := by
    split at failed
    · obtain ⟨_, _, failed⟩ := bind_return failed
      obtain ⟨_, _, failed⟩ := bind_return failed
      exact failed
    · exact failed
  obtain ⟨session, root, _, rejected, _⟩ := Transaction.with_session_observed_return failed
  obtain ⟨dt, rollback, notify⟩ := rejected rfl
  exact .inr (.inr ⟨session, dt, root, rollback, notify⟩)

/-- Snapshot presence follows the command's dry-run flag through the
    root hook and signal-cleanup wrapper. The latter may change the
    script session, but does not replace the checked tree or targets. -/
theorem ci_execution (ctx : Context) (prior : Option Snapshot) (out : Completed)
    (ci : ctx.cmd = "ci") (project : ctx.cfg.isGlobal = false)
    (strategy : ctx.cfg.string "install-strategy" = "linked")
    (ok : CanReturn (reify ctx prior) (.ok out)) :
    ∃ (p : Prepared) (snap : Option Snapshot),
      p.ctx.cmd = "ci" ∧ p.ctx.dry = ctx.dry ∧ snap.isSome = (!ctx.dry) ∧
      (p.cleanup = [] ∨ (ctx.dry = false ∧
        p.cleanup = p.tree.opts.root :: p.tree.opts.workspaces.map Prod.snd)) ∧
      (∃ locked observed,
        CanReturn (Reify.loadCiLock ctx.config.graph ctx.config.lock) (.ok locked) ∧
        CanReturn (Extension.fingerprint ctx.config.graph.root ctx.config.graph.extension.file)
          (.ok observed) ∧
        Install.Ci.Synchronized p.solution.state locked p.tree p.solution.patches
          p.solution.extensionHash (.ok observed)) ∧
      CanReturn (execute p snap) (.ok out) := by
  obtain ⟨p, next, snap, nextSnap, resolved, hooked, shape, branch⟩ := reify_steps ctx prior out ok
  simp only [project, strategy, Bool.not_false, beq_self_eq_true, Bool.and_self, ite_true] at branch
  obtain ⟨scripts, called⟩ := branch
  obtain ⟨cmd, dry, targets, checked⟩ := resolve_ci_authorized ctx p ci resolved
  obtain ⟨same, tree, remaining, kept⟩ := after_cleanup_shape p next snap nextSnap hooked
  refine ⟨{next with ctx.scripts := scripts}, nextSnap, ?_, ?_, kept.trans shape, ?_, ?_, called⟩
  · change next.ctx.cmd = "ci"
    rw [same, cmd]
  · change next.ctx.dry = ctx.dry
    rw [same, dry]
  · dsimp only [Prepared.tree]
    rw [tree]
    rcases remaining with remaining | empty
    · rw [remaining, targets]
      cases ctx.dry <;> simp [Prepared.tree]
    · exact .inl empty
  · dsimp only [Prepared.tree]
    rw [tree]
    exact checked

theorem cached_preview (s : Scheduled) (ci : s.ctx.cmd = "ci")
    (flat : s.ctx.loaded.ciPreview = true) :
    s.ctx.noBuild = true ∧ ∀ job : Publication (policy s), job.writes = [] := by
  refine ⟨by simp [Context.noBuild,ci,flat], ?_⟩
  intro job
  apply List.eq_nil_iff_forall_not_mem.mpr
  intro w h
  have denied := job.allowed w h
  simp [Install.Save.Policy.permits, Install.Save.Policy.hidden, Install.Save.Policy.manifests,
    Install.Save.Policy.project, Install.Save.Policy.lock, policy, Context.preview, ci, flat] at denied

theorem ordinary_commit_mode (ctx : Context) (ci : ctx.cmd = "ci") :
    (!ctx.noBuild) = true ↔
      ctx.cfg.flag "package-lock-only" = false ∧ ctx.loaded.ciPreview = false := by
  simp [Context.noBuild,ci]

theorem dry_no_publication (s : Scheduled) (dry : s.ctx.dry = true) (job : Publication (policy s)) :
    job.writes = [] := by
  apply List.eq_nil_iff_forall_not_mem.mpr
  intro w h
  have denied := job.allowed w h
  simp [Install.Save.Policy.permits, Install.Save.Policy.hidden, Install.Save.Policy.manifests,
    Install.Save.Policy.project, Install.Save.Policy.lock, policy, Context.preview, dry] at denied

/-- The linked ci path through reify. No successful result can bypass the
    inventory and extension checks. A preview produces a pure report with
    no cleanup targets and forbids metadata writes. Otherwise the report
    requires the validated cleanup list and a successful session commit. -/
theorem reify_ci_linked (ctx : Context) (prior : Option Snapshot) (out : Completed)
    (ci : ctx.cmd = "ci") (project : ctx.cfg.isGlobal = false)
    (strategy : ctx.cfg.string "install-strategy" = "linked")
    (ok : CanReturn (reify ctx prior) (.ok out)) :
    ∃ (s : Scheduled) (layout : Layout) (plan : Plan) (logical : Tree),
      s.ctx.cmd = "ci" ∧ s.ctx.dry = ctx.dry ∧
      (s.cleanup = [] ∨ (ctx.dry = false ∧
        s.cleanup = s.tree.opts.root :: s.tree.opts.workspaces.map Prod.snd)) ∧
      (∃ locked observed,
        CanReturn (Reify.loadCiLock ctx.config.graph ctx.config.lock) (.ok locked) ∧
        CanReturn (Extension.fingerprint ctx.config.graph.root ctx.config.graph.extension.file)
          (.ok observed) ∧
        Install.Ci.Synchronized s.solution.state locked s.tree s.solution.patches
          s.solution.extensionHash (.ok observed)) ∧
      (if ctx.dry then
        s.cleanup = [] ∧ finish s plan logical = .ok out ∧
        ∀ job : Publication (policy s), job.writes = []
      else
        ∃ snap, CanReturn (install s snap layout plan logical) (.ok out) ∧
          Committed s snap plan out) := by
  obtain ⟨p, snap, cmd, dry, shape, targets, checked, called⟩ :=
    ci_execution ctx prior out ci project strategy ok
  obtain ⟨s, layout, plan, logical, ⟨sameCmd, sameDry, samePaths, sameSolution⟩, branch⟩ :=
    execute_branch p snap out called
  refine ⟨s, layout, plan, logical, sameCmd.trans cmd, sameDry.trans dry, ?_, ?_, ?_⟩
  · unfold Prepared.tree
    rw [samePaths, sameSolution]
    exact targets
  · unfold Prepared.tree
    rw [sameSolution]
    exact checked
  cases snap with
  | none =>
    have preview : ctx.dry = true := by simpa using shape
    simp only [preview, ite_true]
    refine ⟨samePaths.trans ?_, branch, dry_no_publication s (sameDry.trans (dry.trans preview))⟩
    simpa [preview] using targets
  | some file =>
    have normal : ctx.dry = false := by simpa using shape
    simp only [normal, Bool.false_eq_true, ite_false]
    exact ⟨file, branch, install_commit s file layout plan logical out branch⟩

end Linked

end Vnpm.Runtime
