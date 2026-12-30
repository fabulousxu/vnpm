import Vnpm.Proofs.CiLinked

namespace Vnpm.Runtime

open MonadAttach IOResult Graph

namespace GlobalLayout

/-- Opening nested source sessions preserves the package session and
    returns the result of the original publication callback. -/
theorem with_sources_return {α : Type} {scope : Scope} {run : Scope → IO α} {reject : α → Bool}
    {paths : List String} {value : α}
    (ok : CanReturn (withSources scope run reject paths) value) :
    ∃ actual, actual.packages = scope.packages ∧ CanReturn (run actual) value := by
  induction paths generalizing scope with
  | nil => exact ⟨scope, rfl, ok⟩
  | cons path paths ih =>
    unfold withSources at ok
    obtain ⟨tx, _, nested, _⟩ := Transaction.with_session_return ok
    exact ih (scope := {scope with sources := scope.sources.insert path tx}) nested

theorem with_scope_return {α : Type} {tx : Transaction.Session} {tree : Tree} {nodes : List Node}
    {roots : List String} {run : Scope → IO α} {reject : α → Bool} {value : α}
    (ok : CanReturn (withScope tx tree nodes roots run reject) value) :
    ∃ scope, scope.packages = tx ∧ CanReturn (run scope) value := by
  unfold withScope at ok
  obtain ⟨claimed, _, ok⟩ := bind_return ok
  split at ok
  · exact ⟨⟨tx, tx, claimed, {}⟩, rfl, ok⟩
  extract_lets -underBinder base gotRoot at ok
  have ok : CanReturn (gotRoot ()) value := by
    split at ok
    · exact ok
    · obtain ⟨_, _, ok⟩ := bind_return ok
      exact ok
  unfold gotRoot at ok
  obtain ⟨_, _, ok⟩ := bind_return ok
  obtain ⟨_, _, nested, _⟩ := Transaction.with_session_return ok
  exact with_sources_return nested

theorem link_scope_return {α : Type} {tx : Transaction.Session} {tree : Tree} {nodes : List Node}
    {roots : List String} {run : Scope → IO α} {reject : α → Bool} {value : α}
    (ok : CanReturn (LinkBins.withScope tx tree nodes roots run reject) value) :
    ∃ scope, scope.packages = tx ∧ CanReturn (run scope) value := by
  unfold LinkBins.withScope at ok
  obtain ⟨_, _, ok⟩ := bind_return ok
  exact with_sources_return ok

end GlobalLayout

namespace Transaction

/-- A two-entry save checks the previous value of the second file too,
    including when the first file already had its requested contents. -/
theorem write_second_return (tx : Session) (a b : Write) (rest : List Write)
    (ok : CanReturn (tx.write (a :: b :: rest)) ()) :
    CanReturn (read? tx.root b.rel) b.expected := by
  unfold Session.write at ok
  obtain ⟨_, staged, _⟩ := bind_return ok
  simp only [List.forIn_cons] at staged
  obtain ⟨step, first, later⟩ := bind_return staged
  obtain ⟨_, _, next⟩ := bind_return first
  have passed : ∃ files, step = .yield files := by
    split at next
    · cases pure_return next
      exact ⟨_, rfl⟩
    obtain ⟨_, _, next⟩ := bind_return next
    obtain ⟨_, _, next⟩ := bind_return next
    obtain ⟨_, _, next⟩ := bind_return next
    obtain ⟨_, _, next⟩ := bind_return next
    split at next
    · obtain ⟨_, _, next⟩ := bind_return next
      split at next <;> obtain ⟨_, _, next⟩ := bind_return next <;>
        cases pure_return next <;> exact ⟨_, rfl⟩
    · cases pure_return next
      exact ⟨_, rfl⟩
  obtain ⟨_, rfl⟩ := passed
  obtain ⟨_, second, _⟩ := bind_return later
  obtain ⟨_, check, _⟩ := bind_return second
  exact write_check_return _ _ check

end Transaction

namespace Reify

open Linked (except_bind lift_return)

private theorem from_except {α : Type} {e : Except Graph.Error α} {a : α}
    (ok : CanReturn (liftExcept e : ExceptT Graph.Error IO α).run (.ok a)) : e = .ok a := by
  cases e <;> cases pure_return ok <;> rfl

/-- Ordinary ci refreshes the hidden npm lock precisely when the save
    policy enables it and the installer expects a modules directory. -/
def CachePart (s : Scheduled) (snap : Snapshot) (modules : Bool)
    (files : List Transaction.Write) : Prop :=
  if (policy s).hidden && modules then
    ∃ prior text cache, files = [⟨Install.Save.hiddenFile, prior, text⟩] ∧
      CanReturn (lockContents s cache).run (.ok text) ∧
      (if s.cleanup.isEmpty then snap.content Install.Save.hiddenFile = .ok prior
       else prior = none)
  else files = []

/-- The auxiliary file requires Yarn input and regenerated content from
    the visible tree. An absent result from yarnText emits no write. -/
def YarnPart (s : Scheduled) (snap : Snapshot) (tree : Tree)
    (files : List Transaction.Write) : Prop :=
  if (policy s).hidden && s.solution.state.hasYarn then
    ∃ visible rendered,
      projected s (publicationTree s tree) = .ok visible ∧
      CanReturn (yarnText visible s.ctx.loaded.ctx.nodeExe).run (.ok rendered) ∧
      match rendered with
      | none => files = []
      | some text => ∃ prior, snap.content "yarn.lock" = .ok prior ∧
          files = [⟨"yarn.lock", prior, text⟩]
  else files = []

/-- At most two files in a fixed order, with no duplicates. -/
def CiFiles (s : Scheduled) (snap : Snapshot) (tree : Tree) (modules : Bool)
    (writes : List Transaction.Write) : Prop :=
  ∃ cache yarn, writes = cache ++ yarn ∧ CachePart s snap modules cache ∧ YarnPart s snap tree yarn

private theorem layout_yarn (state : Lockfile.State) (root : Option String) :
    (Install.Save.layoutFor state root).hasYarn = state.hasYarn := by
  cases root <;> rfl

/-- Characterize both outputs of non-linked ci publication, including
    the hidden cache and optional Yarn refresh in the write list. -/
theorem ci_publication_files (s : Scheduled) (snap : Snapshot) (tree : Tree) (modules : Bool)
    (job : Publication (policy s)) (ci : s.ctx.cmd = "ci")
    (ok : CanReturn (publication s snap tree modules).run (.ok job)) :
    job.tree = publicationTree s tree ∧ CiFiles s snap tree modules job.writes := by
  unfold publication at ok
  extract_lets -underBinder cfg p normalized sol gotAdd at ok
  have noManifest : p.manifests = false := by
    simp [p, policy, Install.Save.Policy.manifests, Install.Save.Policy.project, ci]
  have noLock : p.lock = false := by
    simp [p, policy, Install.Save.Policy.lock, Install.Save.Policy.project, ci]
  cases gate : p.hidden with
  | false =>
    simp -zeta only [gate, Bool.not_false, ite_true] at ok
    cases pure_return ok
    change (policy s).hidden = false at gate
    refine ⟨?_, [], [], rfl, ?_, ?_⟩ <;> simp [publicationTree, CachePart, YarnPart, gate]
  | true =>
    simp -zeta only [gate, Bool.not_true, Bool.false_eq_true, ite_false] at ok
    simp only [Install.Save.Policy.missingAdd, noManifest, Bool.false_and, Bool.false_eq_true,
      ite_false] at ok
    unfold gotAdd at ok
    extract_lets -underBinder gotChanges at ok
    simp only [noManifest, Bool.false_eq_true, ite_false] at ok
    obtain ⟨changes, chosen, ok⟩ := except_bind ok
    cases pure_return chosen
    unfold gotChanges at ok
    simp -zeta only [noManifest, Bool.false_eq_true, dite_false] at ok
    obtain ⟨_, _, ok⟩ := except_bind ok
    obtain ⟨files, selected, ok⟩ := except_bind ok
    cases pure_return selected
    obtain ⟨_, _, ok⟩ := except_bind ok
    extract_lets -underBinder state gotLock at ok
    simp only [noLock, Bool.false_eq_true, ite_false] at ok
    unfold gotLock at ok
    obtain ⟨visible, projectedOk, ok⟩ := except_bind ok
    have view : projected s (publicationTree s tree) = .ok visible := by
      change (policy s).hidden = true at gate
      simp only [publicationTree, gate, ite_true]
      exact from_except projectedOk
    extract_lets -underBinder gotHidden gotContents at ok
    obtain ⟨writes, expected, ok⟩ : ∃ files : Array Transaction.Write,
        CachePart s snap modules files.toList ∧
        CanReturn (gotHidden () files).run (.ok job) := by
      cases modules with
      | false => exact ⟨#[], by simp [CachePart], ok⟩
      | true =>
        obtain ⟨cache, _, ok⟩ := except_bind ok
        obtain ⟨content, text, ok⟩ := except_bind ok
        unfold gotContents at ok
        extract_lets -underBinder gotPrior at ok
        obtain ⟨prior, old, ok⟩ : ∃ prior,
            (if s.cleanup.isEmpty then snap.content Install.Save.hiddenFile = .ok prior
             else prior = none) ∧ CanReturn (gotPrior prior).run (.ok job) := by
          split at ok
          · rename_i retain
            obtain ⟨prior, read, ok⟩ := except_bind ok
            exact ⟨prior, by simp only [retain, ite_true]; exact from_except read, ok⟩
          · rename_i fresh
            obtain ⟨prior, read, ok⟩ := except_bind ok
            cases pure_return read
            exact ⟨none, by simp [fresh], ok⟩
        refine ⟨#[⟨Install.Save.hiddenFile, prior, content⟩], ?_, ok⟩
        unfold CachePart
        change (policy s).hidden = true at gate
        simp only [gate, Bool.and_self, ite_true]
        exact ⟨prior, content, cache, rfl, text, old⟩
    unfold gotHidden at ok
    extract_lets -underBinder gotYarn at ok
    have input : state.hasYarn = s.solution.state.hasYarn := layout_yarn _ _
    simp only [gate, input, Option.isNone_none, Bool.or_true, Bool.true_and, Bool.and_true] at ok
    change (policy s).hidden = true at gate
    obtain ⟨files, yarn, same, extra, ok⟩ :
        ∃ (files : Array Transaction.Write) (yarn : List Transaction.Write),
        files.toList = writes.toList ++ yarn ∧ YarnPart s snap tree yarn ∧
        CanReturn (gotYarn () files).run (.ok job) := by
      cases original : s.solution.state.hasYarn with
      | false =>
        simp only [original, Bool.false_eq_true, ite_false] at ok
        exact ⟨writes, [], by simp, by simp [YarnPart, original], ok⟩
      | true =>
        simp only [original, ite_true] at ok
        obtain ⟨rendered, made, ok⟩ := except_bind ok
        cases rendered with
        | none =>
          refine ⟨writes, [], by simp, ?_, ok⟩
          simp only [YarnPart, gate, original, Bool.and_self, ite_true]
          exact ⟨visible, none, view, made, trivial⟩
        | some text =>
          obtain ⟨prior, read, ok⟩ := except_bind ok
          let file : Transaction.Write := ⟨"yarn.lock", prior, text⟩
          refine ⟨writes.push file, [file], by simp, ?_, ok⟩
          simp only [YarnPart, gate, original, Bool.and_self, ite_true]
          exact ⟨visible, some text, view, made, prior, from_except read, rfl⟩
    unfold gotYarn at ok
    split at ok
    · cases pure_return ok
      exact ⟨by simp [publicationTree, gate, normalized], writes.toList, yarn, same, expected, extra⟩
    · cases pure_return ok

theorem ci_publication_files_unchanged (s : Scheduled) (snap : Snapshot) (tree : Tree)
    (modules : Bool) (job : Publication (policy s)) (ci : s.ctx.cmd = "ci")
    (normal : ∀ loc n, tree.node? loc = some n → n.link ≠ some n.location)
    (ok : CanReturn (publication s snap tree modules).run (.ok job)) :
    job.tree = tree ∧ CiFiles s snap tree modules job.writes := by
  obtain ⟨returned, files⟩ := ci_publication_files s snap tree modules job ci ok
  exact ⟨returned.trans (publication_tree_unchanged s tree normal), files⟩

/-- The metadata list has at most two entries. A successful transaction
    has read the expected old value of each one before staging it. -/
theorem ci_files_checked (s : Scheduled) (snap : Snapshot) (tree : Tree) (modules : Bool)
    (tx : Transaction.Session) (writes : List Transaction.Write)
    (planned : CiFiles s snap tree modules writes) (ok : CanReturn (tx.write writes) ()) :
    ∀ w ∈ writes, CanReturn (Transaction.read? tx.root w.rel) w.expected := by
  obtain ⟨cache, yarn, rfl, hidden, aux⟩ := planned
  have one : cache = [] ∨ ∃ file, cache = [file] := by
    unfold CachePart at hidden
    split at hidden
    · obtain ⟨_, _, _, eq, _⟩ := hidden
      exact .inr ⟨_, eq⟩
    · exact .inl hidden
  have two : yarn = [] ∨ ∃ file, yarn = [file] := by
    unfold YarnPart at aux
    split at aux
    · obtain ⟨_, result, _, _, aux⟩ := aux
      cases result with
      | none => exact .inl aux
      | some text =>
        obtain ⟨_, _, eq⟩ := aux
        exact .inr ⟨_, eq⟩
    · exact .inl aux
  rcases one with rfl | ⟨a, rfl⟩ <;> rcases two with rfl | ⟨b, rfl⟩
  · simp
  · intro w mem
    obtain rfl := List.mem_singleton.mp mem
    exact Transaction.write_head_return tx _ [] ok
  · intro w mem
    obtain rfl := List.mem_singleton.mp mem
    exact Transaction.write_head_return tx _ [] ok
  · intro w mem
    simp only [List.singleton_append, List.mem_cons, List.not_mem_nil, or_false] at mem
    rcases mem with rfl | rfl
    · exact Transaction.write_head_return tx _ [_] ok
    · exact Transaction.write_second_return tx _ _ [] ok

/-- Bundled and ordinary staging may change the plan and audit
    information. The command and validated inputs reach quick unchanged. -/
theorem prepare_tree_preserves (s ready : Scheduled) (tx : Transaction.Session)
    (staged : Staged) (expanded : BundlePlan.Report)
    (ok : CanReturn (prepareTree s tx).run (.ok (ready, staged, expanded))) :
    Linked.Preserves s.toPrepared ready.toPrepared := by
  unfold prepareTree at ok
  obtain ⟨_, _, ok⟩ := except_bind ok
  extract_lets -underBinder sources at ok
  split at ok
  · obtain ⟨_, _, ok⟩ := except_bind ok
    obtain ⟨_, audited, ok⟩ := except_bind ok
    obtain ⟨_, _, ok⟩ := except_bind ok
    cases pure_return ok
    exact Linked.quick_preserves _ _ _ (lift_return audited)
  obtain ⟨_, _, ok⟩ := except_bind ok
  obtain ⟨_, _, ok⟩ := except_bind ok
  extract_lets -underBinder gotReport at ok
  split at ok
  · obtain ⟨_, _, ok⟩ := except_bind ok
    obtain ⟨_, denied, _⟩ := except_bind ok
    cases pure_return denied
  obtain ⟨_, _, ok⟩ := except_bind ok
  obtain ⟨_, _, ok⟩ := except_bind ok
  obtain ⟨_, audited, ok⟩ := except_bind ok
  obtain ⟨_, _, ok⟩ := except_bind ok
  cases pure_return ok
  exact Linked.quick_preserves _ _ _ (lift_return audited)

/-- A successful ci report used the publication tree. Its
    authorized files are exactly those handed to the session writer. -/
def CiSaved (s : Scheduled) (snap : Snapshot) (tx : Transaction.Session) (out : Completed) : Prop :=
  ∃ (tree : Tree) (modules : Bool) (job : Publication (policy s))
      (plan : Install.Diff.Plan) (messages : String),
    CanReturn (publication s snap tree modules).run (.ok job) ∧
    job.tree = publicationTree s tree ∧ CiFiles s snap tree modules job.writes ∧
    finish {s with plan, messages} job.tree = .ok out ∧
    CanReturn (saveWrites s tx job.writes) () ∧ CanReturn (tx.write job.writes) () ∧
    ∀ w ∈ job.writes, CanReturn (Transaction.read? tx.root w.rel) w.expected

private theorem saved_of_publication (s : Scheduled) (snap : Snapshot) (tx : Transaction.Session)
    (out : Completed) (tree : Tree) (modules : Bool) (job : Publication (policy s))
    (plan : Install.Diff.Plan) (messages : String) (ci : s.ctx.cmd = "ci")
    (issued : CanReturn (publication s snap tree modules).run (.ok job))
    (report : finish {s with plan, messages} job.tree = .ok out)
    (saved : CanReturn (saveWrites s tx job.writes) ()) : CiSaved s snap tx out := by
  obtain ⟨same, files⟩ := ci_publication_files s snap tree modules job ci issued
  have written := Linked.save_writes_return _ _ _ saved
  exact ⟨tree, modules, job, plan, messages, issued, same, files, report, saved, written,
    ci_files_checked _ _ _ _ _ _ files written⟩

/-- Unpacking can discard metadata for patches that did not apply.
    Keep the original validated solution except for these removals. -/
def CiInputs (s current : Scheduled) : Prop :=
  current.ctx.cmd = s.ctx.cmd ∧ current.ctx.dry = s.ctx.dry ∧
  current.cleanup = s.cleanup ∧ current.tree = s.tree ∧
  (current.solution = s.solution ∨ ∃ removed : List String,
    current.solution = {s.solution with
      patches.byLocation := Resolver.Patches.dropRecords s.solution.patches.byLocation removed})

/-- Full installation additionally prepares the bundled inventory, checks
    the actual task list, applies it in the original package session and
    requires successful build and bundle cleanup. -/
def Materialized (s : Scheduled) (tx : Transaction.Session) : Prop :=
  ∃ (ready : Scheduled) (files : Staged) (expanded : BundlePlan.Report)
      (scope : GlobalLayout.Scope) (action : Scheduled) (todo : List Install.Materialize.Task)
      (queue : List Node) (bins : List Node → IO Unit) (result : Locations × Option Tree),
    let physical := Install.BundlePayload.actions expanded.inventory expanded.plan
    CanReturn (prepareTree s tx).run (.ok (ready, files, expanded)) ∧
    scope.packages = tx ∧ CiInputs s action ∧
    writeTasks {ready with plan := expanded.plan} physical = .ok todo ∧
    CanReturn (applyTasks {action with plan := physical} scope todo files) () ∧
    CanReturn (buildTree action scope expanded.inventory queue files bins) (.ok result) ∧
    CanReturn (BundlePlan.clean tx expanded.inventory) ()

/-- Lock-only and full materialization share one transaction protocol. -/
def CiCommit (s : Scheduled) (snap : Snapshot) (out : Completed) (full : Bool) : Prop :=
  CanReturn snap.check () ∧
  ∃ (tx : Transaction.Session) (current : Scheduled),
    tx.root = snap.root ∧ CiInputs s current ∧
    CanReturn (clean tx s.cleanup) () ∧ CiSaved current snap tx out ∧
    CanReturn (IO.FS.removeDirAll (tx.root / tx.staging)) () ∧
    (if full then Materialized s tx else current = s)

/-- Lock-only ci still checks the snapshot and consumes the authorized
    cleanup list before passing its limited files to the session writer. -/
theorem lock_only_commit (s : Scheduled) (snap : Snapshot) (tree : Tree) (out : Completed)
    (ci : s.ctx.cmd = "ci") (ok : CanReturn (lockOnly s snap tree) (.ok out)) :
    CiCommit s snap out false := by
  unfold lockOnly at ok
  obtain ⟨_, _, ok⟩ := bind_return ok
  extract_lets -underBinder modules at ok
  obtain ⟨result, issued, ok⟩ := bind_return ok
  cases result with
  | error =>
    obtain ⟨_, _, ok⟩ := bind_return ok
    cases pure_return ok
  | ok job =>
    obtain ⟨_, same, ok⟩ := bind_return ok
    cases pure_return same
    extract_lets -underBinder current report at ok
    cases verdict : report with
    | error => rw [verdict] at ok; cases pure_return ok
    | ok accepted =>
      rw [verdict] at ok
      obtain ⟨_, run, ok⟩ := bind_return ok
      rcases catch_return run with body | ⟨_, failure⟩
      · obtain ⟨_, session, done⟩ := bind_return body
        have completed := pure_return done
        rw [job.no_manifest _ (by simp [policy, Install.Save.Policy.manifests, Install.Save.Policy.project, ci])] at completed
        cases completed
        cases pure_return ok
        obtain ⟨tx, root, callback, _, removed⟩ := Transaction.with_session_return session
        obtain ⟨_, checked, callback⟩ := bind_return callback
        obtain ⟨_, cleaned, saved⟩ := bind_return callback
        refine ⟨checked, tx, s, root, ⟨rfl, rfl, rfl, rfl, .inl rfl⟩, cleaned, ?_, removed rfl, rfl⟩
        exact saved_of_publication s snap tx out tree modules job s.plan current.messages ci
          issued verdict saved
      · cases pure_return failure
        cases pure_return ok

/-- A successful install requires both the callback's result and the
    cleanup of private staging. The final publication may be recomputed
    after optional build failures or a refresh of the visible tree. -/
theorem install_tree_commit (s : Scheduled) (snap : Snapshot) (out : Completed)
    (ci : s.ctx.cmd = "ci") (ok : CanReturn (installTree s snap) (.ok out)) :
    CiCommit s snap out true := by
  unfold installTree at ok
  extract_lets -underBinder cfg obs at ok
  obtain ⟨_, _, ok⟩ := bind_return ok
  split at ok
  · obtain ⟨_, _, ok⟩ := bind_return ok
    cases pure_return ok
  obtain ⟨input, _, ok⟩ := bind_return ok
  obtain ⟨_, _, ok⟩ := bind_return ok
  extract_lets -underBinder modules at ok
  obtain ⟨pending, _, ok⟩ := bind_return ok
  obtain ⟨result, run, last⟩ := bind_return ok
  rcases catch_return run with body | ⟨_, failure⟩
  case inr =>
    obtain ⟨_, _, failure⟩ := bind_return failure
    cases pure_return failure
    cases pure_return last
  obtain ⟨_, _, body⟩ := bind_return body
  split at body
  · cases pure_return body
    cases pure_return last
  obtain ⟨labels, _, body⟩ := bind_return body
  obtain ⟨_, _, body⟩ := bind_return body
  obtain ⟨_, _, body⟩ := bind_return body
  obtain ⟨_, session, body⟩ := bind_return body
  cases pure_return body
  cases pure_return last
  obtain ⟨_, root, callback, _, removed⟩ := Transaction.with_session_observed_return session
  extract_lets -underBinder tx at callback
  obtain ⟨_, _, callback⟩ := bind_return callback
  obtain ⟨staged, prepared, callback⟩ := bind_return callback
  cases staged with
  | error => cases pure_return callback
  | ok pack =>
    obtain ⟨_, same, callback⟩ := bind_return callback
    cases pure_return same
    rcases pack with ⟨ready, files, expanded⟩
    have kept := prepare_tree_preserves s ready tx files expanded prepared
    dsimp -zeta only at callback
    obtain ⟨_, _, callback⟩ := bind_return callback
    extract_lets -underBinder inventory tree planned physical at callback
    split at callback
    · obtain ⟨_, _, err⟩ := bind_return callback
      cases pure_return err
    rename_i todo tasks
    obtain ⟨_, same, callback⟩ := bind_return callback
    cases pure_return same
    extract_lets -underBinder build queue bins patches _ _ _ action origin at callback
    obtain ⟨_, _, callback⟩ := bind_return callback
    split at callback
    · cases pure_return callback
    extract_lets -underBinder normalized at callback
    obtain ⟨original, initial, callback⟩ := bind_return callback
    cases original with
    | error =>
      obtain ⟨_, _, err⟩ := bind_return callback
      cases pure_return err
    | ok job =>
      obtain ⟨_, same, callback⟩ := bind_return callback
      cases pure_return same
      extract_lets -underBinder env roots linking publish at callback
      obtain ⟨scope, packages, served⟩ :
          ∃ scope : GlobalLayout.Scope, scope.packages = tx ∧
            CanReturn (publish scope) (.ok out) := by
        split at callback
        · exact GlobalLayout.link_scope_return callback
        · exact GlobalLayout.with_scope_return callback
      unfold publish at served
      obtain ⟨_, checked, served⟩ := bind_return served
      obtain ⟨_, cleaned, served⟩ := bind_return served
      obtain ⟨_, applied, served⟩ := bind_return served
      extract_lets -underBinder linkBins at served
      obtain ⟨_, _, served⟩ := bind_return served
      obtain ⟨_, _, served⟩ := bind_return served
      obtain ⟨_, _, served⟩ := bind_return served
      obtain ⟨_, _, served⟩ := bind_return served
      obtain ⟨built, ran, served⟩ := bind_return served
      cases built with
      | error => cases pure_return served
      | ok result =>
        obtain ⟨_, same, served⟩ := bind_return served
        cases pure_return same
        rcases result with ⟨dropped, updated⟩
        dsimp -zeta only at served
        obtain ⟨_, _, served⟩ := bind_return served
        extract_lets -underBinder _ final gotJob visible at served
        have actionInputs : CiInputs s action := by
          refine ⟨kept.1, kept.2.1, kept.2.2.1, ?_, .inr ⟨files.unpatched.toList, ?_⟩⟩
          · exact congrArg (fun x => x.result.tree) kept.2.2.2
          · rw [← kept.2.2.2]
        have finishWith : ∃ chosen : Publication (policy action),
            (chosen = job ∨
              ∃ tree, CanReturn (publication final snap tree modules).run (.ok chosen)) ∧
            CanReturn (gotJob chosen) (.ok out) := by
          split at served
          · obtain ⟨_, same, served⟩ := bind_return served
            cases pure_return same
            exact ⟨job, .inl rfl, served⟩
          obtain ⟨new, recompute, served⟩ := bind_return served
          cases new with
          | error =>
            obtain ⟨_, _, served⟩ := bind_return served
            cases pure_return served
          | ok replacement =>
            obtain ⟨_, same, served⟩ := bind_return served
            cases pure_return same
            exact ⟨replacement, .inr ⟨visible, recompute⟩, served⟩
        obtain ⟨chosen, issued, served⟩ := finishWith
        unfold gotJob at served
        extract_lets -underBinder outcome at served
        split at served
        · rename_i denied
          rw [pure_return served] at denied
          contradiction
        obtain ⟨_, _, served⟩ := bind_return served
        obtain ⟨_, swept, served⟩ := bind_return served
        obtain ⟨_, _, served⟩ := bind_return served
        obtain ⟨_, saved, served⟩ := bind_return served
        have done := pure_return served
        rw [chosen.no_manifest _ (by
          have command : action.ctx.cmd = "ci" := actionInputs.1.trans ci
          simp [policy, Install.Save.Policy.manifests, Install.Save.Policy.project, command])] at done
        have built : Materialized s tx :=
          ⟨ready, files, expanded, scope, action, todo, queue, linkBins, _, prepared, packages,
            actionInputs, tasks, applied, ran, swept⟩
        rw [show action.cleanup = s.cleanup from actionInputs.2.2.1] at cleaned
        rcases issued with rfl | ⟨visible, issued⟩
        · refine ⟨checked, tx, action, root, actionInputs, cleaned, ?_, removed rfl, built⟩
          exact saved_of_publication action snap tx out normalized modules chosen final.plan
            chosen.messages (actionInputs.1.trans ci) initial done saved
        · refine ⟨checked, tx, final, root, actionInputs, cleaned, ?_, removed rfl, built⟩
          exact saved_of_publication final snap tx out visible modules chosen final.plan
            chosen.messages (actionInputs.1.trans ci) issued done saved

/-- A structured failure inside the package session needs successful
    rollback and notification. Task and conflict checks happen before
    that session. A caught IO exception has a separate EINSTALL result. -/
theorem install_tree_error (s : Scheduled) (snap : Snapshot) (err : CLI.Result)
    (failed : CanReturn (installTree s snap) (.error err)) :
    (∃ e, writeTasks s s.plan = .error e) ∨
    (∃ todo conflict,
      writeTasks s s.plan = .ok todo ∧
      CanReturn (GlobalLayout.conflicts s.ctx.cfg s.tree
        (todo.filterMap (·.edit.desired?) ++
          Install.Rebuild.retained s.tree s.solution.result.inert s.plan)) (some conflict) ∧
      attach conflict s.messages = err) ∨
    (∃ (cause : IO.Error) (notes : String),
      attach (CLI.commandError s.ctx.cfg "EINSTALL" cause.toString) notes = err) ∨
    ∃ (tx : Transaction.Session) (dt : Transaction.Elapsed),
      tx.root = snap.root ∧ CanReturn tx.rollback dt ∧
      CanReturn (s.ctx.observer.recovered dt.cleanup dt.restore) () := by
  unfold installTree at failed
  extract_lets -underBinder cfg obs at failed
  obtain ⟨_, _, failed⟩ := bind_return failed
  split at failed
  · exact .inl ⟨_, by assumption⟩
  rename_i todo tasks
  obtain ⟨input, same, failed⟩ := bind_return failed
  cases pure_return same
  obtain ⟨_, _, failed⟩ := bind_return failed
  extract_lets -underBinder modules at failed
  obtain ⟨pending, _, failed⟩ := bind_return failed
  obtain ⟨result, run, last⟩ := bind_return failed
  rcases catch_return run with body | ⟨cause, failure⟩
  case inr =>
    obtain ⟨notes, _, failure⟩ := bind_return failure
    cases pure_return failure
    cases pure_return last
    exact .inr (.inr (.inl ⟨cause, notes, rfl⟩))
  obtain ⟨observed, conflicts, body⟩ := bind_return body
  cases observed with
  | some conflict =>
    cases pure_return body
    cases pure_return last
    exact .inr (.inl ⟨todo, conflict, tasks, conflicts, rfl⟩)
  | none =>
    obtain ⟨labels, _, body⟩ := bind_return body
    obtain ⟨_, _, body⟩ := bind_return body
    obtain ⟨_, _, body⟩ := bind_return body
    obtain ⟨_, session, body⟩ := bind_return body
    cases pure_return body
    cases pure_return last
    obtain ⟨tx, root, _, rejected, _⟩ := Transaction.with_session_observed_return session
    obtain ⟨dt, rolled, notified⟩ := rejected rfl
    exact .inr (.inr (.inr ⟨tx, dt, root, rolled, notified⟩))

/-- In lock-only mode, a rejected report is returned before opening
    the write session. A publication failure and a caught exception
    follow the separate diagnostic paths below. -/
theorem lock_only_error (s : Scheduled) (snap : Snapshot) (tree : Tree) (err : CLI.Result)
    (failed : CanReturn (lockOnly s snap tree) (.error err)) :
    ∃ modules,
      (∃ e d, CanReturn (publication s snap tree modules).run (.error e) ∧
        CanReturn (diagnostic s.ctx e) d ∧ attach d s.messages = err) ∨
      (∃ job, CanReturn (publication s snap tree modules).run (.ok job) ∧
        let ready := {s with messages := s.messages ++ job.messages}
        (finish ready job.tree = .error err ∨
          (∃ out, finish ready job.tree = .ok out ∧
            ∃ cause : IO.Error,
              attach (CLI.commandError s.ctx.cfg "EINSTALL" cause.toString)
                ready.messages = err))) := by
  unfold lockOnly at failed
  obtain ⟨_, _, failed⟩ := bind_return failed
  extract_lets -underBinder modules at failed
  refine ⟨modules, ?_⟩
  obtain ⟨result, issued, failed⟩ := bind_return failed
  cases result with
  | error e =>
    obtain ⟨d, diagnostic, failed⟩ := bind_return failed
    cases pure_return failed
    exact .inl ⟨e, d, issued, diagnostic, rfl⟩
  | ok job =>
    obtain ⟨_, same, failed⟩ := bind_return failed
    cases pure_return same
    extract_lets -underBinder current report at failed
    refine .inr ⟨job, issued, ?_⟩
    cases verdict : report with
    | error denied =>
      rw [verdict] at failed
      cases pure_return failed
      exact .inl verdict
    | ok accepted =>
      rw [verdict] at failed
      obtain ⟨_, run, failed⟩ := bind_return failed
      rcases catch_return run with body | ⟨cause, failure⟩
      · obtain ⟨_, _, done⟩ := bind_return body
        cases pure_return done
        unfold Publication.complete at failed
        split at failed <;> cases pure_return failed
      · cases pure_return failure
        cases pure_return failed
        exact .inr ⟨accepted, verdict, cause, rfl⟩

/-- The bundle/audit branch returns a preview or calls lockOnly.
    Otherwise the signal wrapper must return installTree's own result. -/
def OrdinaryRoute (ctx : Context) (s ready : Scheduled) (snapshot : Option Snapshot)
    (out : Completed) : Prop :=
  if ctx.dry || ctx.cfg.flag "package-lock-only" then
    ∃ expanded : BundlePlan.Report,
      CanReturn (BundlePlan.complete s) (.ok expanded) ∧
      CanReturn (quick {s with plan := expanded.plan} expanded.inventory.tree) ready ∧
      CanReturn (ctx.observer.audit.blocked ready.ctx.checked) none ∧
      match snapshot with
      | none => finish ready expanded.inventory.tree = .ok out
      | some snap => CanReturn (lockOnly ready snap expanded.inventory.tree) (.ok out)
  else
    ∃ scripts snap, ready = {s with ctx.scripts := scripts} ∧ snapshot = some snap ∧
      CanReturn (installTree ready snap) (.ok out)

/-- Retain the continuation after scheduling so that validation and
    publication share the same plan, even if repeated IO could differ. -/
theorem reify_ordinary_route (ctx : Context) (prior : Option Snapshot) (out : Completed)
    (project : ctx.cfg.isGlobal = false)
    (ordinary : ctx.cfg.string "install-strategy" ≠ "linked")
    (ok : CanReturn (reify ctx prior) (.ok out)) :
    ∃ p next snap nextSnap s ready,
      CanReturn (resolve ctx) (.ok p) ∧
      CanReturn (RootScripts.afterCleanup p snap) (.ok (next, nextSnap)) ∧
      CanReturn (schedule next) (.ok s) ∧
      nextSnap.isSome = (!ctx.dry) ∧
      Linked.Preserves s.toPrepared ready.toPrepared ∧
      OrdinaryRoute ctx s ready nextSnap out := by
  replace ok := (reify_success ctx prior out ok).1
  unfold reifyTree at ok
  extract_lets -underBinder cfg lockConflict preparedGlobal at ok
  have ok : CanReturn (preparedGlobal ()) (.ok out) := by
    split at ok
    · rename_i global
      exact False.elim (Bool.noConfusion (global.symm.trans project))
    · exact ok
  unfold preparedGlobal at ok
  have free : lockConflict = false := by simp [lockConflict, Install.Command.lockConflict, cfg, project]
  simp -zeta only [free, Bool.or_false, Bool.false_eq_true, ite_false] at ok
  extract_lets -underBinder gotSnapshot at ok
  obtain ⟨snap, shape, ok⟩ :
      ∃ x : Option Snapshot, x.isSome = (!ctx.dry) ∧ CanReturn (gotSnapshot x) (.ok out) := by
    split at ok
    · rename_i dry
      exact ⟨none, by simp [dry], ok⟩
    rename_i real
    split at ok
    · rename_i snap _
      obtain ⟨checked, _, ok⟩ := bind_return ok
      cases checked with
      | error => cases pure_return ok
      | ok => exact ⟨some snap, by simp [real], ok⟩
    · obtain ⟨captured, _, ok⟩ := bind_return ok
      cases captured with
      | error => cases pure_return ok
      | ok snap => exact ⟨some snap, by simp [real], ok⟩
  unfold gotSnapshot at ok
  obtain ⟨solved, prepared, ok⟩ := bind_return ok
  cases solved with
  | error => cases pure_return ok
  | ok p =>
    obtain ⟨_, same, ok⟩ := bind_return ok
    cases pure_return same
    obtain ⟨hooks, hooked, ok⟩ := bind_return ok
    cases hooks with
    | error => cases pure_return ok
    | ok pair =>
      obtain ⟨_, same, ok⟩ := bind_return ok
      cases pure_return same
      rcases pair with ⟨next, nextSnap⟩
      have present := (after_cleanup_shape p next snap nextSnap hooked).2.2.2.trans shape
      dsimp -zeta only at ok
      split at ok
      · rename_i linked
        simp [cfg, ordinary] at linked
      obtain ⟨result, scheduled, ok⟩ := bind_return ok
      cases result with
      | error => cases pure_return ok
      | ok s =>
        obtain ⟨_, same, ok⟩ := bind_return ok
        cases pure_return same
        split at ok
        · rename_i preview
          obtain ⟨report, bundled, ok⟩ := bind_return ok
          cases report with
          | error => cases pure_return ok
          | ok report =>
            obtain ⟨_, same, ok⟩ := bind_return ok
            cases pure_return same
            obtain ⟨ready, audited, ok⟩ := bind_return ok
            obtain ⟨blocked, checked, ok⟩ := bind_return ok
            cases blocked with
            | some => cases pure_return ok
            | none =>
              have kept : Linked.Preserves s.toPrepared ready.toPrepared :=
                Linked.quick_preserves {s with plan := report.plan} ready
                  report.inventory.tree audited
              refine ⟨p, next, snap, nextSnap, s, ready, prepared, hooked, scheduled,
                present, kept, ?_⟩
              unfold OrdinaryRoute
              rw [ite_eq_left preview]
              refine ⟨report, bundled, audited, checked, ?_⟩
              cases nextSnap with
              | none => exact pure_return ok
              | some file => exact ok
        · rename_i full
          cases nextSnap with
          | none =>
            have dry : ctx.dry = true := by simpa using present
            simp [dry] at full
          | some file =>
            obtain ⟨scripts, installed⟩ := script_cleanup_return _ _ _ ok
            refine ⟨p, next, snap, some file, s, {s with ctx.scripts := scripts}, prepared, hooked,
              scheduled, present, ⟨rfl, rfl, rfl, rfl⟩, ?_⟩
            unfold OrdinaryRoute
            rw [ite_eq_right full]
            exact ⟨scripts, file, rfl, rfl, installed⟩

/-- For an ordinary project ci, a successful reify result suffices to
    recover one checked tree and the actual route to the report. Previews
    have no cleanup targets or metadata writes. Executing either installer
    requires the authorized cleanup, checked files and commit evidence. -/
theorem reify_ci_writes (ctx : Context) (prior : Option Snapshot) (out : Completed)
    (ci : ctx.cmd = "ci") (project : ctx.cfg.isGlobal = false)
    (ordinary : ctx.cfg.string "install-strategy" ≠ "linked")
    (ok : CanReturn (reify ctx prior) (.ok out)) :
    ∃ (p next : Prepared) (snap nextSnap : Option Snapshot) (s ready : Scheduled),
      CanReturn (resolve ctx) (.ok p) ∧
      CanReturn (RootScripts.afterCleanup p snap) (.ok (next, nextSnap)) ∧
      CanReturn (schedule next) (.ok s) ∧
      Linked.Preserves s.toPrepared ready.toPrepared ∧ OrdinaryRoute ctx s ready nextSnap out ∧
      ready.ctx.cmd = "ci" ∧ ready.ctx.dry = ctx.dry ∧
      (ready.cleanup = [] ∨ (ctx.dry = false ∧
        ready.cleanup = ready.tree.opts.root :: ready.tree.opts.workspaces.map Prod.snd)) ∧
      (∃ locked observed,
        CanReturn (loadVirtual ctx.config.graph ctx.config.lock) (.ok locked) ∧
        CanReturn (Extension.fingerprint ctx.config.graph.root ctx.config.graph.extension.file)
          (.ok observed) ∧
        Install.Ci.Synchronized ready.solution.state locked ready.tree ready.solution.patches
          ready.solution.extensionHash (.ok observed)) ∧
      (if ctx.dry then
        nextSnap = none ∧ ready.cleanup = [] ∧ ∀ job : Publication (policy ready), job.writes = []
      else
        ∃ file, nextSnap = some file ∧
          CiCommit ready file out (!ctx.cfg.flag "package-lock-only")) := by
  obtain ⟨p, next, snap, nextSnap, s, ready, resolved, hooked, scheduled, present, kept, route⟩ :=
    reify_ordinary_route ctx prior out project ordinary ok
  obtain ⟨targets, _, validated⟩ :=
    ci_schedule_policy ctx p next snap nextSnap s ci resolved hooked scheduled
  obtain ⟨cmd, dry, _⟩ := resolve_ci_authorized ctx p ci resolved
  have context := (after_cleanup_shape p next snap nextSnap hooked).1
  have origin := (schedule_origin next s scheduled).1
  have command : ready.ctx.cmd = "ci" := by rw [kept.1, origin, context, cmd]
  have preview : ready.ctx.dry = ctx.dry := by rw [kept.2.1, origin, context, dry]
  refine ⟨p, next, snap, nextSnap, s, ready, resolved, hooked, scheduled, kept, route, command,
    preview, ?_, ?_, ?_⟩
  · unfold Prepared.tree
    rw [kept.2.2.1, kept.2.2.2]
    exact targets
  · unfold Prepared.tree
    rw [kept.2.2.2]
    exact validated
  cases nextSnap with
  | none =>
    have dryRun : ctx.dry = true := by simpa using present
    simp only [dryRun, ite_true]
    refine ⟨trivial, kept.2.2.1.trans ?_, Linked.dry_no_publication ready (preview.trans dryRun)⟩
    simpa [dryRun] using targets
  | some file =>
    have real : ctx.dry = false := by simpa using present
    simp only [real, Bool.false_eq_true, ite_false]
    refine ⟨file, rfl, ?_⟩
    cases only : ctx.cfg.flag "package-lock-only" with
    | true =>
      simp only [OrdinaryRoute, real, only, Bool.false_or, ite_true] at route
      obtain ⟨report, _, _, _, lock⟩ := route
      exact lock_only_commit ready file report.inventory.tree out command lock
    | false =>
      simp only [OrdinaryRoute, real, only, Bool.false_or, Bool.false_eq_true, ite_false] at route
      obtain ⟨_, _, _, same, tree⟩ := route
      cases same
      exact install_tree_commit ready file out command tree

private theorem entries_retired (tx : Transaction.Session) (dir : String)
    (entries : List IO.FS.DirEntry)
    (ok : CanReturn (forIn entries () fun (entry : IO.FS.DirEntry) _ => do
      tx.retire (Location.join dir entry.fileName)
      pure (.yield ())) ()) :
    ∀ entry ∈ entries, CanReturn (tx.retire (Location.join dir entry.fileName)) () := by
  induction entries with
  | nil => simp
  | cons entry rest ih =>
    rw [List.forIn_cons] at ok
    obtain ⟨_, first, later⟩ := bind_return ok
    obtain ⟨_, retired, first⟩ := bind_return first
    cases pure_return first
    exact List.forall_mem_cons.mpr ⟨retired, ih later⟩

/-- A target with absent parents is skipped. Otherwise it must be absent
    or a directory whose observed entries are individually retired. -/
def CheckedCleanup (tx : Transaction.Session) (path : String) : Prop :=
  let loc := Config.Path.relative tx.root.toString path
  let dir := Location.join loc "node_modules"
  CanReturn (Transaction.parents tx.root dir) false ∨
    (CanReturn (Transaction.parents tx.root dir) true ∧
      (CanReturn (Transaction.kind (tx.root / dir)) none ∨
        (CanReturn (Transaction.kind (tx.root / dir)) (some .dir) ∧
          ∃ entries, CanReturn (tx.root / dir).readDir entries ∧
            ∀ entry ∈ entries, CanReturn (tx.retire (Location.join dir entry.fileName)) ())))

/-- Duplicate paths need no extra calls. Membership in the original
    list still suffices to obtain each directory's checks. -/
theorem clean_checks (tx : Transaction.Session) (paths : List String)
    (ok : CanReturn (clean tx paths) ()) : ∀ path ∈ paths, CheckedCleanup tx path := by
  unfold clean at ok
  obtain ⟨_, ok, _⟩ := bind_return ok
  suffices checked : ∀ path ∈ paths.eraseDups, CheckedCleanup tx path by
    simpa using checked
  generalize paths.eraseDups = targets at ok ⊢
  induction targets with
  | nil => simp
  | cons path rest ih =>
    simp only [List.forIn_cons] at ok
    obtain ⟨step, first, later⟩ := bind_return ok
    have checked : CheckedCleanup tx path ∧ step = .yield () := by
      let dir := Location.join (Config.Path.relative tx.root.toString path) "node_modules"
      obtain ⟨present, parents, first⟩ := bind_return first
      cases present with
      | false =>
        cases pure_return first
        exact ⟨.inl parents, rfl⟩
      | true =>
        obtain ⟨status, kind, first⟩ := bind_return first
        split at first
        · cases pure_return first
          exact ⟨.inr ⟨parents, .inl kind⟩, rfl⟩
        · obtain ⟨entries, observed, first⟩ := bind_return first
          obtain ⟨_, all, first⟩ := bind_return first
          cases pure_return first
          rw [← Array.forIn_toList] at all
          refine ⟨.inr ⟨parents, .inr ⟨kind, entries, observed, ?_⟩⟩, rfl⟩
          simpa using entries_retired tx dir entries.toList all
        · obtain ⟨_, ⟨_, _, bad⟩, _⟩ := bind_return first
          contradiction
    rw [checked.2] at later
    exact List.forall_mem_cons.mpr ⟨checked.1, ih later⟩

/-- In ci the only root event at this moment is preinstall. A return
    that reports a started script needs the before callback as well. -/
theorem preinstall_ran (ctx : Context) (before : IO Unit)
    (ci : ctx.cmd = "ci")
    (ok : CanReturn (RootScripts.run ctx .afterCleanup before) (.ok true)) :
    CanReturn before () ∧ ∃ pkg cmd,
      CanReturn (Script.load ctx.cfg ctx.config.graph.root) (.ok pkg) ∧
      Lifecycle.Install.script pkg "preinstall" false = some cmd ∧
      CanReturn (Script.run ctx.loaded ctx.scripts ctx.config.graph.root pkg "preinstall" cmd)
        (.ok ()) := by
  unfold RootScripts.run at ok
  simp only [RootScripts.events, Lifecycle.Install.events, ci, beq_self_eq_true, ite_true] at ok
  cases gate : ctx.cfg.flag "ignore-scripts" || ctx.cfg.isGlobal with
  | true =>
    simp only [gate, ite_true, List.forIn_nil] at ok
    obtain ⟨_, same, ok⟩ := bind_return ok
    cases pure_return same
    cases pure_return ok
  | false =>
    simp only [gate, Bool.false_eq_true, ite_false, List.forIn_cons, List.forIn_nil,
      show ("preinstall" == "install") = false from by decide, Bool.false_and, Bool.not_false,
      ite_true] at ok
    obtain ⟨state, loop, ok⟩ := bind_return ok
    obtain ⟨step, head, rest⟩ := bind_return loop
    obtain ⟨loaded, read, head⟩ := bind_return head
    cases loaded with
    | error =>
      cases pure_return head
      cases pure_return rest
      cases pure_return ok
    | ok pkg =>
      obtain ⟨_, same, head⟩ := bind_return head
      cases pure_return same
      obtain ⟨_, gyp, head⟩ := bind_return head
      cases pure_return gyp
      split at head
      · rename_i cmd found
        obtain ⟨_, ran, head⟩ := bind_return head
        obtain ⟨result, script, head⟩ := bind_return head
        cases result with
        | error =>
          cases pure_return head
          cases pure_return rest
          cases pure_return ok
        | ok => exact ⟨ran, pkg, cmd, read, found, script⟩
      · cases pure_return head
        cases pure_return rest
        cases pure_return ok

/-- A completed cleanup session checks the snapshot, runs the cleanup
    function on exactly the given list and removes private staging. -/
def CleanSession (snap : Snapshot) (paths : List String) : Prop :=
  CanReturn snap.check () ∧
  ∃ tx : Transaction.Session, tx.root = snap.root ∧
    CanReturn (clean tx paths) () ∧ (∀ path ∈ paths, CheckedCleanup tx path) ∧
    CanReturn (IO.FS.removeDirAll (tx.root / tx.staging)) ()

/-- For real ci runs the root hook can consume a cleanup request only
    after the first transaction. In that branch the hidden lock is read
    again and the installer receives an empty cleanup list. -/
theorem preinstall_consumes (p next : Prepared) (snap nextSnap : Snapshot)
    (ci : p.ctx.cmd = "ci")
    (ok : CanReturn (RootScripts.afterCleanup p (some snap)) (.ok (next, some nextSnap))) :
    (next.cleanup = p.cleanup ∧ nextSnap = snap) ∨
    (next.cleanup = [] ∧ CleanSession snap p.cleanup ∧
      CanReturn (snap.read Install.Save.hiddenFile) nextSnap ∧
      ∃ pkg cmd, CanReturn (Script.load p.ctx.cfg p.ctx.config.graph.root) (.ok pkg) ∧
        Lifecycle.Install.script pkg "preinstall" false = some cmd ∧
        CanReturn (Script.run p.ctx.loaded p.ctx.scripts p.ctx.config.graph.root pkg
          "preinstall" cmd) (.ok ())) := by
  unfold RootScripts.afterCleanup at ok
  split at ok
  · cases pure_return ok
    exact .inl ⟨rfl, rfl⟩
  obtain ⟨_, _, ok⟩ := bind_return ok
  obtain ⟨result, ran, ok⟩ := bind_return ok
  rcases catch_return ran with success | ⟨err, handler⟩
  case inr =>
    cases pure_return handler
    cases pure_return ok
  obtain ⟨outcome, scripts, endStep⟩ := bind_return success
  cases outcome with
  | error =>
    cases pure_return endStep
    cases pure_return ok
  | ok started =>
    cases started with
    | false =>
      cases pure_return endStep
      cases pure_return ok
      exact .inl ⟨rfl, rfl⟩
    | true =>
      obtain ⟨newSnap, mapped, endStep⟩ := bind_return endStep
      cases pure_return endStep
      cases pure_return ok
      change CanReturn (do
        let fresh ← snap.read Install.Save.hiddenFile
        pure (some fresh)) (some nextSnap) at mapped
      obtain ⟨_, refreshed, present⟩ := bind_return mapped
      cases pure_return present
      obtain ⟨before, script⟩ := preinstall_ran p.ctx _ ci scripts
      obtain ⟨tx, root, callback, _, removed⟩ := Transaction.with_session_return before
      obtain ⟨_, checked, cleaned⟩ := bind_return callback
      exact .inr ⟨rfl, ⟨checked, tx, root, cleaned, clean_checks _ _ cleaned, removed rfl⟩,
        refreshed, script⟩

private theorem installer_cleanup (ctx : Context) (prior : Option Snapshot) (out : Completed)
    (ci : ctx.cmd = "ci") (project : ctx.cfg.isGlobal = false) (real : ctx.dry = false)
    (ok : CanReturn (reify ctx prior) (.ok out)) :
    ∃ (p next : Prepared) (snap nextSnap : Snapshot),
      CanReturn (resolve ctx) (.ok p) ∧
      CanReturn (RootScripts.afterCleanup p (some snap)) (.ok (next, some nextSnap)) ∧
      CleanSession nextSnap next.cleanup := by
  by_cases strategy : ctx.cfg.string "install-strategy" = "linked"
  · obtain ⟨p, next, snap, nextSnap, resolved, hooked, shape, called⟩ :=
      reify_steps ctx prior out ok
    have present := (after_cleanup_shape p next snap nextSnap hooked).2.2.2.trans shape
    cases snap with
    | none => simp [real] at shape
    | some snap =>
      cases nextSnap with
      | none => simp [real] at present
      | some file =>
        simp only [project, strategy, Bool.not_false, beq_self_eq_true, Bool.and_self, ite_true]
          at called
        obtain ⟨scripts, executed⟩ := called
        obtain ⟨s, layout, plan, logical, kept, installed⟩ :=
          Linked.execute_branch {next with ctx.scripts := scripts} (some file) out executed
        obtain ⟨checked, tx, _, _, _, _, _, root, _, cleaned, _, _, _, _, _, _, removed⟩ :=
          Linked.install_commit s file layout plan logical out installed
        have same : s.cleanup = next.cleanup := kept.2.2.1
        rw [same] at cleaned
        exact ⟨p, next, snap, file, resolved, hooked, checked, tx, root, cleaned,
          clean_checks _ _ cleaned, removed⟩
  · obtain ⟨p, next, snap, nextSnap, s, ready, resolved, hooked, scheduled, kept, _, _, _, _, _,
        committed⟩ := reify_ci_writes ctx prior out ci project strategy ok
    simp only [real, Bool.false_eq_true, ite_false] at committed
    obtain ⟨file, rfl, checked, tx, _, root, _, cleaned, _, removed, _⟩ := committed
    have present := (after_cleanup_shape p next snap (some file) hooked).2.2.2
    cases snap with
    | none => contradiction
    | some snap =>
      have same : ready.cleanup = next.cleanup := by
        rw [kept.2.2.1, (schedule_origin next s scheduled).1]
      rw [same] at cleaned
      exact ⟨p, next, snap, file, resolved, hooked, checked, tx, root, cleaned,
        clean_checks _ _ cleaned, removed⟩

/-- For either strategy, a successful non-preview project ci has a
    cleanup session on the entire nonempty validated list. If the root
    hook takes that request, the installer sees a refreshed snapshot
    and an empty list. Otherwise it performs the original cleanup. -/
theorem reify_ci_cleanup (ctx : Context) (prior : Option Snapshot) (out : Completed)
    (ci : ctx.cmd = "ci") (project : ctx.cfg.isGlobal = false) (real : ctx.dry = false)
    (ok : CanReturn (reify ctx prior) (.ok out)) :
    ∃ (p next : Prepared) (snap nextSnap : Snapshot),
      CanReturn (resolve ctx) (.ok p) ∧
      CanReturn (RootScripts.afterCleanup p (some snap)) (.ok (next, some nextSnap)) ∧
      p.cleanup = p.tree.opts.root :: p.tree.opts.workspaces.map Prod.snd ∧
      (∃ locked observed,
        CanReturn (loadVirtual ctx.config.graph ctx.config.lock) (.ok locked) ∧
        CanReturn (Extension.fingerprint ctx.config.graph.root ctx.config.graph.extension.file)
          (.ok observed) ∧
        Install.Ci.Synchronized p.solution.state locked p.tree p.solution.patches
          p.solution.extensionHash (.ok observed)) ∧
      CleanSession snap p.cleanup ∧ CleanSession nextSnap next.cleanup ∧
      ((next.cleanup = p.cleanup ∧ nextSnap = snap) ∨
       (next.cleanup = [] ∧ CanReturn (snap.read Install.Save.hiddenFile) nextSnap)) := by
  obtain ⟨p, next, snap, file, resolved, hooked, cleaned⟩ :=
    installer_cleanup ctx prior out ci project real ok
  obtain ⟨cmd, _, roots, sync⟩ := resolve_ci_authorized ctx p ci resolved
  simp only [real, Bool.false_eq_true, ite_false] at roots
  refine ⟨p, next, snap, file, resolved, hooked, roots, sync, ?_⟩
  rcases preinstall_consumes p next snap file cmd hooked with ⟨same, rfl⟩ |
      ⟨empty, first, refreshed, _⟩
  · exact ⟨same ▸ cleaned, cleaned, .inl ⟨same, rfl⟩⟩
  · exact ⟨first, cleaned, .inr ⟨empty, refreshed⟩⟩

end Reify

end Vnpm.Runtime
