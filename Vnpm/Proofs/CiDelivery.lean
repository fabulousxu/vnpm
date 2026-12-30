import Vnpm.Proofs.Ci
import Vnpm.Proofs.RegistryAlias
import Vnpm.Runtime.ExecuteInstall

namespace Vnpm.Install.Ci

open Graph Resolver Package

/-- A required string must be present and pass the application's JSON
    comparator. Its recursive implementation is opaque to the kernel.
    An absent requirement rules out any present normalized value. -/
def MatchesField (actual : Option Json) (expected : Option String) : Prop :=
  match expected with
  | none => actual = none
  | some s => ∃ value, actual = some value ∧ (value == Json.str s) = true

private theorem field_iff (actual : Option Json) (expected : Option String) :
    (actual == expected.map Json.str) = true ↔ MatchesField actual expected := by
  cases expected <;> cases actual <;> simp [MatchesField]

/-- Earlier duplicate entries cannot override the last inventory row. -/
theorem inventory_lookup (rows : List Item) (loc : String) :
    (Std.HashMap.ofList (rows.map fun item => (item.location, item)))[loc]? =
      rows.reverse.find? (·.location == loc) := by
  rw [Std.HashMap.ofList_eq_insertMany_empty, Std.HashMap.getElem?_insertMany_list]
  simp only [Std.HashMap.getElem?_empty, Option.or_none, List.findSomeRev?_eq_findSome?_reverse,
    ← List.map_reverse, List.findSome?_map]
  exact List.findSome?_guard

private theorem planned_string (s : String) :
    Update.truthy (.str s) = (s != "") := by
  by_cases h : s = "" <;> simp [Update.truthy, h]

/-- Patch matching compares the integrity string and path independently.
    Empty strings are treated like absent fields, as by the CLI. -/
theorem patch_fields_iff (old next : Item) (patch : Option Patches.Patch)
    (desired : next.patched = patch.map Patches.Patch.json) :
    (old.patchKey == next.patchKey) = true ↔
      MatchesField old.patchKey.1 ((patch.map (·.integrity)).filter (· != "")) ∧
      MatchesField old.patchKey.2 ((patch.map (·.path)).filter (· != "")) := by
  rw [← field_iff, ← field_iff, ← Bool.and_eq_true]
  have key : next.patchKey =
      ((((patch.map (·.integrity)).filter (· != "")).map Json.str),
       (((patch.map (·.path)).filter (· != "")).map Json.str)) := by
    cases patch with
    | none => simp [Item.patchKey, desired]
    | some p =>
      simp [Item.patchKey, desired, Patches.Patch.json, Json.get?, Json.fields,
        List.lookup_cons, Option.filter_some, planned_string]
      constructor <;> split <;> rfl
  rw [key]
  rfl

/-- Match the last virtual node at this installation location. Additional
    locked nodes do not by themselves cause an inventory mismatch. -/
def SlotMatches (locked : Tree) (plan : Patches.Plan) (n : Node) : Prop :=
  let record := (locked.lock[n.location]?.bind (·.get? "patched")).filter Update.truthy
  let field := fun k => (record.bind (·.get? k)).filter Update.truthy
  let patch := plan.byLocation[n.location]?
  (∃ old, locked.all.reverse.find? (·.location == n.location) = some old ∧
      old.version = n.version) ∧
    MatchesField (field "integrity") ((patch.map (·.integrity)).filter (· != "")) ∧
    MatchesField (field "path") ((patch.map (·.path)).filter (· != ""))

theorem compare_trees_iff (locked ideal : Tree) (plan : Patches.Plan) :
    compareTrees locked ideal plan = [] ↔ ∀ n ∈ ideal.all, SlotMatches locked plan n := by
  unfold compareTrees
  dsimp only
  rw [inventory_iff]
  simp only [ofTree, List.forall_mem_map, inventory_lookup, ← List.map_reverse,
    List.find?_map, Function.comp_def, Option.map_eq_some_iff]
  refine forall_congr' fun n => forall_congr' fun _ => ?_
  unfold SlotMatches
  dsimp only
  constructor
  · rintro ⟨_, ⟨old, hit, rfl⟩, same, patch⟩
    have loc : old.location = n.location := by simpa using List.find?_some hit
    refine ⟨⟨old, hit, same⟩, ?_⟩
    rw [patch_fields_iff _ _ plan.byLocation[n.location]? rfl] at patch
    rw [loc] at patch
    exact patch
  · rintro ⟨⟨old, hit, same⟩, fields⟩
    refine ⟨_, ⟨old, hit, rfl⟩, same, ?_⟩
    have loc : old.location = n.location := by simpa using List.find?_some hit
    rw [patch_fields_iff _ _ plan.byLocation[n.location]? rfl, loc]
    exact fields

/-- A recorded key must exist and a selector must match. These checks are
    separate in npm and vnpm, so the witnesses need not be the same rule. -/
def ValidProvenance (rules : Extensions.Table) (n : Node) : Prop :=
  let name := if n.packageName.isEmpty then n.name else n.packageName
  n.isRoot = false → n.workspace = false →
    (rules.hits name n.version).length ≤ 1 ∧
    ∀ applied, n.extensionApplied = some applied →
      (∃ r ∈ rules.rules, r.key = applied.text "selector" "undefined") ∧
      (∃ r ∈ rules.rules, r.accepts name n.version = true)

private theorem no_conflicts_iff (rules : Extensions.Table) (name version : String) :
    (match rules.select name version with
      | .error e => ["Invalid: " ++ e.message]
      | .ok _ => []) = [] ↔ (rules.hits name version).length ≤ 1 := by
  unfold Extensions.Table.select
  cases rules.hits name version with
  | nil => simp [pure, Except.pure]
  | cons first rest =>
    cases rest <;> simp [pure, Except.pure, throw, throwThe, MonadExceptOf.throw]

theorem provenance_iff (rules : Extensions.Table) (n : Node) :
    provenance rules n = [] ↔ ValidProvenance rules n := by
  cases root : n.isRoot <;> cases ws : n.workspace
  all_goals simp [provenance, ValidProvenance, root, ws]
  cases n.extensionApplied <;> simp [Extensions.Table.wouldMatch]
  · exact no_conflicts_iff rules _ _
  generalize (if n.packageName = "" then n.name else n.packageName) = name
  split
  · rename_i h
    rw [and_iff_left h]
    exact no_conflicts_iff rules _ _
  · rename_i h
    exact iff_of_false (by
      change _ ++ [_] ≠ []
      simp) fun ok => h ok.2

private theorem same_hash_iff (locked : Option Json) (hash : Option String) :
    ExtensionRules.sameHash locked hash = true ↔ locked = hash.map Json.str := by
  cases locked with
  | none => cases hash <;> simp [ExtensionRules.sameHash]
  | some j => cases j <;> cases hash <;> simp [ExtensionRules.sameHash]

theorem package_extensions_iff (locked : Option Json) (hash : Option String) (raw : Option Json)
    (nodes : List Node) :
    packageExtensions locked hash raw nodes = [] ↔
      locked = hash.map Json.str ∧
      ∃ rules, Extensions.compile raw = .ok rules ∧ ∀ n ∈ nodes, ValidProvenance rules n := by
  rw [← same_hash_iff]
  cases same : ExtensionRules.sameHash locked hash
  · simp [packageExtensions, same]
    split <;> try split
    all_goals simp
  · cases result : Extensions.compile raw <;>
      simp [packageExtensions, same, result, Id.run, pure, List.flatMap_eq_nil_iff, provenance_iff]

theorem npm_extension_iff (locked : Option Json) (observed : Option String) (applied : Bool) :
    npmExtension locked observed applied = [] ↔
      MatchesField locked observed ∧ (observed = none → applied = false) := by
  cases locked <;> cases observed <;> cases applied <;> simp [npmExtension, MatchesField]
  all_goals simp [bne]

def SameGitSource (locked : Tree) (n : Node) : Prop :=
  ∀ old, locked.node? n.location = some old → old.version = n.version →
    (locked.opts.gitAddress old.resolved = true ∨ locked.opts.gitAddress n.resolved = true) →
    old.resolved = n.resolved

theorem git_issues_iff (locked : Tree) (n : Node) :
    gitIssues locked n = [] ↔ SameGitSource locked n := by
  cases h : locked.node? n.location with
  | none => simp [gitIssues,SameGitSource,h]
  | some old =>
    by_cases ver : old.version = n.version <;> by_cases addr : old.resolved = n.resolved <;>
      simp [gitIssues,SameGitSource,h,ver,addr]

/-- Conditions on the actual lock and trees, independent of the error list.
    The inventory comparison is directional. Extension provenance is checked
    on *all* locked nodes, even those absent from the ideal tree. -/
def Synchronized (state : Lockfile.State) (locked ideal : Tree) (plan : Patches.Plan)
    (hash : Option String) (file : Except Graph.Error (Option String)) : Prop :=
  (∀ n ∈ ideal.all, SlotMatches locked plan n) ∧
  (∀ n ∈ ideal.all, SameGitSource locked n) ∧
  RegistryAlias.Consistent locked ∧
  state.extensions = hash.map Json.str ∧
  (∃ rules, ExtensionRules.rules ideal = .ok rules ∧
    ∀ n ∈ locked.all, ValidProvenance rules n) ∧
  ∃ observed, file = .ok observed ∧ MatchesField state.npmExtension observed ∧
    (observed = none → ∀ n ∈ locked.all, ∀ record, locked.lock[n.location]? = some record →
      Update.truthy (record.get "npmExtensionApplied") = false)

theorem validate_iff (state : Lockfile.State) (locked ideal : Tree) (plan : Patches.Plan)
    (hash : Option String) (file : Except Graph.Error (Option String)) :
    validate state locked ideal plan hash file = [] ↔
      Synchronized state locked ideal plan hash file := by
  cases file <;> simp [validate, Synchronized, compare_trees_iff, List.flatMap_eq_nil_iff,
    git_issues_iff, RegistryAlias.consistent_iff, package_extensions_iff,
    ExtensionRules.rules, npm_extension_iff, List.any_eq_false, Option.any_eq_false, and_assoc]

/-- This is the exact call in Runtime.Reify.resolve. In particular,
    dry runs suppress targets but do not bypass validation. -/
theorem cleanup_ok_iff (state : Lockfile.State) (locked ideal : Tree) (plan : Patches.Plan)
    (hash : Option String) (file : Except Graph.Error (Option String)) (dry : Bool)
    (targets : List String) :
    cleanup (validate state locked ideal plan hash file) dry
        (ideal.opts.root :: ideal.opts.workspaces.map Prod.snd) = .ok targets ↔
      Synchronized state locked ideal plan hash file ∧
      targets = (if dry then [] else ideal.opts.root :: ideal.opts.workspaces.map Prod.snd) := by
  rw [← validate_iff]
  cases validate state locked ideal plan hash file <;> simp [cleanup, eq_comm]

theorem cleanup_error_iff (state : Lockfile.State) (locked ideal : Tree) (plan : Patches.Plan)
    (hash : Option String) (file : Except Graph.Error (Option String)) (dry : Bool)
    (paths : List String) (msg : String) :
    cleanup (validate state locked ideal plan hash file) dry paths = .error msg ↔
      ¬ Synchronized state locked ideal plan hash file ∧
      msg = unsynced (validate state locked ideal plan hash file) := by
  rw [← validate_iff]
  cases validate state locked ideal plan hash file <;> simp [cleanup, eq_comm]

end Vnpm.Install.Ci

namespace Vnpm.Runtime.IOResult

open MonadAttach

-- Decompose successful IO returns only in the forward direction.
-- A continuation starts in the state left by the preceding action.
theorem bind_return {α β : Type} {act : IO α} {f : α → IO β} {b : β}
    (h : CanReturn (act >>= f) b) : ∃ a, CanReturn act a ∧ CanReturn (f a) b := by
  rcases h with ⟨s, t, ran⟩
  change EST.bind act f s = .ok b t at ran
  unfold EST.bind at ran
  cases step : act s with
  | error => simp [step] at ran
  | ok a u =>
    refine ⟨a, ⟨s, u, step⟩, u, t, ?_⟩
    simpa only [step] using ran

theorem pure_return {α : Type} {a b : α} (h : CanReturn (pure a : IO α) b) : a = b := by
  rcases h with ⟨s, t, ran⟩
  change (EST.Out.ok a s : EST.Out IO.Error IO.RealWorld α) = .ok b t at ran
  exact (EST.Out.ok.inj ran).1

theorem catch_return {α : Type} {act : IO α} {handle : IO.Error → IO α} {a : α}
    (h : CanReturn (tryCatch act handle) a) :
    CanReturn act a ∨ ∃ e, CanReturn (handle e) a := by
  rcases h with ⟨s, t, ran⟩
  change EST.tryCatch act handle s = .ok a t at ran
  unfold EST.tryCatch at ran
  cases step : act s with
  | error e u =>
    exact .inr ⟨e, u, t, by simpa only [step] using ran⟩
  | ok b u =>
    rw [step] at ran
    cases ran
    exact .inl ⟨s, t, step⟩

private theorem finally_return {α β : Type} {act : IO α} {cleanup : IO β} {a : α}
    (h : CanReturn (tryFinally act cleanup) a) : CanReturn act a := by
  change CanReturn (do
    let pair ← tryFinally' act (fun _ => cleanup)
    pure pair.1) a at h
  obtain ⟨⟨u, v⟩, finish, same⟩ := bind_return h
  cases pure_return same
  rcases finish with ⟨s, t, ran⟩
  conv at ran =>
    lhs
    whnf
  cases run : act s with
  | error e m =>
    cases clean : cleanup m <;> simp [run, clean] at ran
  | ok x m =>
    cases clean : cleanup m <;> simp [run, clean] at ran
    exact ⟨s, m, by rw [run, ran.1.1]⟩

/-- Signal forwarding cannot manufacture a successful command result. -/
theorem script_cleanup_return {α : Type} (state : Script.Session) (work : Script.Session → IO α)
    (reifying : Bool) {a : α} (ok : CanReturn (Script.withCleanup state work reifying) a) :
    ∃ scripts, CanReturn (work scripts) a := by
  unfold Script.withCleanup at ok
  split at ok
  · exact ⟨state, ok⟩
  obtain ⟨signal, _, ready⟩ := bind_return ok
  exact ⟨{state with delayed := some signal}, finally_return ready⟩

end Vnpm.Runtime.IOResult

namespace Vnpm.Runtime.Reify

open MonadAttach Install.Ci IOResult

/-- A successful CLI resolver result supplies a real virtual tree and
    fingerprint call yielding values that jointly authorize these cleanup
    targets. CanReturn makes no assertion about timing or other effects. -/
theorem resolve_ci_authorized (ctx : Context) (p : Prepared) (ci : ctx.cmd = "ci")
    (ok : CanReturn (resolve ctx) (.ok p)) :
    p.ctx.cmd = "ci" ∧ p.ctx.dry = ctx.dry ∧
    p.cleanup = (if ctx.dry then [] else p.tree.opts.root :: p.tree.opts.workspaces.map Prod.snd) ∧
    ∃ locked observed,
      CanReturn (Reify.loadCiLock ctx.config.graph ctx.config.lock) (.ok locked) ∧
      CanReturn (Extension.fingerprint ctx.config.graph.root ctx.config.graph.extension.file)
        (.ok observed) ∧
      Synchronized p.solution.state locked p.tree p.solution.patches p.solution.extensionHash
        (.ok observed) := by
  -- Name the continuations in the actual do-block. Branches that fail
  -- cannot supply a value to the next continuation.
  unfold resolve at ok
  extract_lets -underBinder cfg at ok
  cases h : ctx.invalidRemoval with
  | some reason =>
    simp only [h] at ok
    cases pure_return ok
  | none =>
    simp -zeta only [h, show (ctx.cmd == "ci") = true from beq_iff_eq.mpr ci, ite_true] at ok
    extract_lets -underBinder session graph allow source gotLock at ok
    obtain ⟨virtual, read, ok⟩ := bind_return ok
    cases virtual with
    | error => cases pure_return ok
    | ok t =>
      change CanReturn (gotLock (some t)) (.ok p) at ok
      unfold gotLock at ok
      extract_lets -underBinder deferred gotActive at ok
      obtain ⟨active, ok⟩ : ∃ a, CanReturn (gotActive a) (.ok p) := by
        split at ok
        · exact ⟨false, ok⟩
        · obtain ⟨found, _, ok⟩ := bind_return ok
          exact ⟨found.toOption.join.isSome, ok⟩
      -- A scan may run either before resolution or after validation.
      unfold gotActive at ok
      extract_lets -underBinder observed gotActual at ok
      obtain ⟨seen, ok⟩ : ∃ a, CanReturn (gotActual () a) (.ok p) := by
        split at ok
        · obtain ⟨scan, _, ok⟩ := bind_return ok
          cases scan with
          | error =>
            obtain ⟨_, _, ok⟩ := bind_return ok
            cases pure_return ok
          | ok actual => exact ⟨some actual, ok⟩
        · exact ⟨observed, ok⟩
      -- Precomputed and freshly resolved trees share the same gate.
      unfold gotActual at ok
      extract_lets -underBinder gotIdeal at ok
      obtain ⟨proposed, ok⟩ : ∃ sol, CanReturn (gotIdeal sol) (.ok p) := by
        split at ok
        · rename_i sol _
          exact ⟨.ok sol, ok⟩
        · obtain ⟨_, _, ok⟩ := bind_return ok
          obtain ⟨sol, _, ok⟩ := bind_return ok
          obtain ⟨_, _, ok⟩ := bind_return ok
          exact ⟨sol, ok⟩
      unfold gotIdeal at ok
      obtain ⟨_, _, ok⟩ := bind_return ok
      obtain ⟨journal, _, ok⟩ := bind_return ok
      cases proposed with
      | error =>
        obtain ⟨_, _, ok⟩ := bind_return ok
        cases pure_return ok
      | ok sol =>
        obtain ⟨_, same, ok⟩ := bind_return ok
        cases pure_return same
        extract_lets -underBinder messages gotPreflight at ok
        have ok : CanReturn (gotPreflight ()) (.ok p) := by
          split at ok
          · obtain ⟨res, _, ok⟩ := bind_return ok
            cases res with
            | some => cases pure_return ok
            | none => exact ok
          · exact ok
        -- Recover the exact inputs supplied to validate and cleanup.
        unfold gotPreflight at ok
        extract_lets -underBinder roots gotRoots at ok
        obtain ⟨file, fingerprint, ok⟩ := bind_return ok
        extract_lets errors at ok
        cases gate : Install.Ci.cleanup errors ctx.dry
            (sol.result.tree.opts.root :: sol.result.tree.opts.workspaces.map Prod.snd) with
        | error =>
          rw [gate] at ok
          cases pure_return ok
        | ok paths =>
          rw [gate] at ok
          change CanReturn (gotRoots () paths) (.ok p) at ok
          unfold gotRoots at ok
          extract_lets -underBinder doneWith at ok
          obtain ⟨observed', ok⟩ : ∃ a, CanReturn (doneWith () a) (.ok p) := by
            split at ok
            · obtain ⟨scan, _, ok⟩ := bind_return ok
              cases scan with
              | error =>
                obtain ⟨_, _, ok⟩ := bind_return ok
                cases pure_return ok
              | ok actual => exact ⟨some actual, ok⟩
            · exact ⟨seen, ok⟩
          cases pure_return ok
          have accepted := (cleanup_ok_iff sol.state t sol.result.tree sol.patches
            sol.extensionHash file ctx.dry paths).mp gate
          obtain ⟨observed, fileOk, _⟩ := accepted.1.2.2.2.2.2
          subst file
          exact ⟨ci, rfl, accepted.2, t, observed, read, fingerprint, accepted.1⟩

/-- Starting a preinstall hook consumes the cleanup request. No hook path
    can add to the list or change the solution being prepared. -/
theorem after_cleanup_shape (p next : Prepared) (snap nextSnap : Option Snapshot)
    (ok : CanReturn (RootScripts.afterCleanup p snap) (.ok (next, nextSnap))) :
    next.ctx = p.ctx ∧ next.solution = p.solution ∧
      (next.cleanup = p.cleanup ∨ next.cleanup = []) ∧ nextSnap.isSome = snap.isSome := by
  unfold RootScripts.afterCleanup at ok
  split at ok
  · cases pure_return ok
    simp
  obtain ⟨_, _, ok⟩ := bind_return ok
  obtain ⟨result, ran, ok⟩ := bind_return ok
  rcases catch_return ran with success | ⟨err, handler⟩
  · obtain ⟨outcome, _, endStep⟩ := bind_return success
    cases outcome with
    | error =>
      cases pure_return endStep
      cases pure_return ok
    | ok started =>
      cases started
      · cases pure_return endStep
        cases pure_return ok
        simp
      · obtain ⟨newSnap, mapped, endStep⟩ := bind_return endStep
        cases pure_return endStep
        cases pure_return ok
        simp only [true_and, or_true]
        cases snap with
        | none => cases pure_return mapped; rfl
        | some old =>
          change CanReturn (do
            let fresh ← old.read Install.Save.hiddenFile
            pure (some fresh)) nextSnap at mapped
          obtain ⟨_, _, present⟩ := bind_return mapped
          cases pure_return present
          rfl
  · cases pure_return handler
    cases pure_return ok

theorem after_cleanup_preserves (p next : Prepared) (snap nextSnap : Option Snapshot)
    (ok : CanReturn (RootScripts.afterCleanup p snap) (.ok (next, nextSnap))) :
    next.ctx = p.ctx ∧ next.solution = p.solution ∧
      (next.cleanup = p.cleanup ∨ next.cleanup = []) := by
  obtain ⟨same, tree, paths, _⟩ := after_cleanup_shape p next snap nextSnap ok
  exact ⟨same, tree, paths⟩

/-- A scheduled job keeps its prepared state. With cleanup pending,
    the simulated post-cleanup tree supplies the diff's actual tree. -/
theorem schedule_origin (p : Prepared) (s : Scheduled) (ok : CanReturn (schedule p) (.ok s)) :
    s.toPrepared = p ∧
    (p.ctx.cfg.flag "package-lock-only" = false → p.cleanup ≠ [] → bootstrap p = .ok s.actual) := by
  unfold schedule at ok
  extract_lets -underBinder ctx cfg ideal gotScan at ok
  split at ok
  · rename_i onlyLock
    obtain ⟨_, _, ok⟩ := bind_return ok
    cases pure_return ok
    exact ⟨rfl, fun h => Bool.false_ne_true (h.symm.trans onlyLock) |>.elim⟩
  · have scanned : ∀ scan, CanReturn (gotScan scan) (.ok s) →
        s.toPrepared = p ∧ scan = .ok s.actual := by
      intro scan success
      unfold gotScan at success
      cases scan with
      | error =>
        obtain ⟨_, _, fail⟩ := bind_return success
        cases pure_return fail
      | ok t =>
        obtain ⟨_, same, success⟩ := bind_return success
        cases pure_return same
        obtain ⟨_, _, success⟩ := bind_return success
        obtain ⟨_, _, success⟩ := bind_return success
        split at success
        · cases pure_return success
        obtain ⟨_, _, success⟩ := bind_return success
        extract_lets opts at success
        split at success
        · obtain ⟨_, _, fail⟩ := bind_return success
          cases pure_return fail
        · obtain ⟨_, _, ready⟩ := bind_return success
          cases pure_return ready
          exact ⟨rfl, rfl⟩
    split at ok
    · have h := scanned (bootstrap p) ok
      exact ⟨h.1, fun _ _ => h.2⟩
    · rename_i empty
      have none : p.cleanup = [] := by simpa using empty
      refine ⟨?_, fun _ nonempty => False.elim (nonempty none)⟩
      split at ok
      · rename_i t _
        exact (scanned (.ok t) ok).1
      · obtain ⟨scan, _, ok⟩ := bind_return ok
        exact (scanned scan ok).1

/-- On the ordinary (non-linked) schedule path, the returned roots stay
    authorized, and no metadata publication can target a project manifest
    or npm lockfile. The separate Yarn lock and hidden cache remain allowed. -/
theorem ci_schedule_policy (ctx : Context) (p next : Prepared)
    (snap nextSnap : Option Snapshot) (s : Scheduled)
    (ci : ctx.cmd = "ci") (resolved : CanReturn (resolve ctx) (.ok p))
    (hook : CanReturn (RootScripts.afterCleanup p snap) (.ok (next, nextSnap)))
    (planned : CanReturn (schedule next) (.ok s)) :
    (s.cleanup = [] ∨ (ctx.dry = false ∧
      s.cleanup = s.tree.opts.root :: s.tree.opts.workspaces.map Prod.snd)) ∧
    (∀ job : Publication (policy s), ∀ w ∈ job.writes, ctx.dry = false ∧
      (w.rel = Install.Save.hiddenFile ∨ w.rel = "yarn.lock")) ∧
    ∃ locked observed,
      CanReturn (Reify.loadCiLock ctx.config.graph ctx.config.lock) (.ok locked) ∧
      CanReturn (Extension.fingerprint ctx.config.graph.root ctx.config.graph.extension.file)
        (.ok observed) ∧
      Synchronized s.solution.state locked s.tree s.solution.patches s.solution.extensionHash
        (.ok observed) := by
  obtain ⟨cmd, dry, roots, checked⟩ := resolve_ci_authorized ctx p ci resolved
  obtain ⟨sameCtx, sameSolution, remaining⟩ := after_cleanup_preserves p next snap nextSnap hook
  have origin := (schedule_origin next s planned).1
  have savedCmd : s.ctx.cmd = "ci" := by rw [origin, sameCtx, cmd]
  have savedDry : s.ctx.dry = ctx.dry := by rw [origin, sameCtx, dry]
  refine ⟨?_, ?_, ?_⟩
  · rw [origin]
    unfold Prepared.tree
    rw [sameSolution]
    rcases remaining with same | no
    · rw [same, roots]
      cases ctx.dry <;> simp [Prepared.tree]
    · exact .inl no
  · intro job w h
    have allowed := job.allowed w h
    simp [Install.Save.Policy.permits, Install.Save.Policy.hidden, Install.Save.Policy.manifests,
      Install.Save.Policy.project, Install.Save.Policy.lock, policy, Context.preview, savedCmd, savedDry] at allowed
    exact ⟨allowed.1.2.1, allowed.2⟩
  · rw [origin]
    unfold Prepared.tree
    rw [sameSolution]
    exact checked

theorem concludeSave_ok (cfg : Config.Layers) (result : Outcome) (out : Completed) :
    concludeSave cfg result = .ok out ↔ result = .ok out ∧ out.saveError = none := by
  cases result with
  | error e => simp [concludeSave]
  | ok done =>
    cases h : done.saveError with
    | none =>
      simp [concludeSave, h]
      rintro rfl
      exact h
    | some token =>
      simp [concludeSave, h]
      rintro rfl
      simp [h]

theorem publication_failure (cfg : Config.Layers) (p : Install.Save.Policy)
    (job : Publication p) (out : Completed) (earlier : CLI.Result)
    (bad : {_reason : SaveError // p.manifests = true ∧ job.writes = []})
    (rejected : job.invalid = some bad) :
    job.writes = [] ∧
    concludeSave cfg (job.complete (.ok out)) =
      .error (attach (CLI.commandError cfg "" bad.val.message) out.messages) ∧
    concludeSave cfg (job.complete (.error earlier)) = .error earlier := by
  refine ⟨bad.property.2, ?_⟩
  simp [Publication.complete, rejected, concludeSave, Except.map]

theorem reify_success (ctx : Context) (prior : Option Snapshot) (out : Completed)
    (ok : CanReturn (reify ctx prior) (.ok out)) :
    CanReturn (reifyTree ctx prior) (.ok out) ∧ out.saveError = none := by
  unfold reify at ok
  obtain ⟨result, actual, final⟩ := bind_return ok
  obtain ⟨rfl, noError⟩ := (concludeSave_ok ctx.cfg result out).mp (pure_return final)
  exact ⟨actual, noError⟩

/-- Every successful reification first acquires a prepared state and
    completes the root-hook phase, including the linked strategy. -/
theorem reify_steps (ctx : Context) (prior : Option Snapshot) (out : Completed)
    (ok : CanReturn (reify ctx prior) (.ok out)) :
    ∃ p next snap nextSnap,
      CanReturn (resolve ctx) (.ok p) ∧
      CanReturn (RootScripts.afterCleanup p snap) (.ok (next, nextSnap)) ∧
      snap.isSome = (!ctx.dry) ∧
      (if !ctx.cfg.isGlobal && ctx.cfg.string "install-strategy" == "linked" then
        ∃ scripts, CanReturn (Linked.execute {next with ctx.scripts := scripts} nextSnap) (.ok out)
       else ∃ s, CanReturn (schedule next) (.ok s)) := by
  replace ok := (reify_success ctx prior out ok).1
  unfold reifyTree at ok
  extract_lets -underBinder cfg lockConflict preparedGlobal at ok
  have ok : CanReturn (preparedGlobal ()) (.ok out) := by
    split at ok
    · split at ok
      · cases pure_return ok
      obtain ⟨result, ran, step⟩ := bind_return ok
      cases result with
      | ok => exact step
      | error e =>
        cases pure_return step
        rcases catch_return ran with body | ⟨_, fail⟩
        · extract_lets -underBinder gotGlobal at body
          have impossible : ¬ CanReturn (gotGlobal ()) (.error (.ok out)) := by
            intro success
            unfold gotGlobal at success
            split at success
            · obtain ⟨_, _, success⟩ := bind_return success
              cases pure_return success
            · cases pure_return success
          split at body
          · split at body
            · obtain ⟨_, _, denied⟩ := bind_return body
              cases pure_return denied
            · obtain ⟨component, _, body⟩ := bind_return body
              cases component with
              | some => cases pure_return body
              | none => exact False.elim (impossible body)
          · exact False.elim (impossible body)
        · cases pure_return fail
    · exact ok
  unfold preparedGlobal at ok
  extract_lets -underBinder gotSnapshot at ok
  obtain ⟨snap, shape, ok⟩ :
      ∃ x : Option Snapshot, x.isSome = (!(ctx.dry || lockConflict)) ∧ CanReturn (gotSnapshot x) (.ok out) := by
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
    split at ok
    · cases pure_return ok
    rename_i noConflict
    simp [noConflict] at shape
    obtain ⟨hooks, hooked, ok⟩ := bind_return ok
    cases hooks with
    | error => cases pure_return ok
    | ok pair =>
      obtain ⟨_, same, ok⟩ := bind_return ok
      cases pure_return same
      rcases pair with ⟨next, nextSnap⟩
      refine ⟨p, next, snap, nextSnap, prepared, hooked, shape, ?_⟩
      dsimp -zeta only at ok
      split at ok
      · rename_i linked
        rw [ite_eq_left linked]
        exact script_cleanup_return _ _ _ ok
      · rename_i ordinary
        rw [ite_eq_right ordinary]
        obtain ⟨result, step, ok⟩ := bind_return ok
        cases result with
        | error => cases pure_return ok
        | ok s => exact ⟨s, step⟩

theorem reify_preparation (ctx : Context) (prior : Option Snapshot) (out : Completed)
    (ok : CanReturn (reify ctx prior) (.ok out)) :
    ∃ p next snap nextSnap,
      CanReturn (resolve ctx) (.ok p) ∧
      CanReturn (RootScripts.afterCleanup p snap) (.ok (next, nextSnap)) ∧
      (ctx.cfg.string "install-strategy" ≠ "linked" →
        ∃ s, CanReturn (schedule next) (.ok s)) := by
  obtain ⟨p, next, snap, nextSnap, prepared, hooked, _, branch⟩ := reify_steps ctx prior out ok
  refine ⟨p, next, snap, nextSnap, prepared, hooked, ?_⟩
  intro ordinary
  simpa [ordinary] using branch

/-- The top-level reify result alone gives the prerequisites for the
    resolver and root-hook theorems. A non-linked install additionally
    obtains a checked schedule with restricted publication targets. -/
theorem reify_ci_gate (ctx : Context) (prior : Option Snapshot) (out : Completed)
    (ci : ctx.cmd = "ci") (ok : CanReturn (reify ctx prior) (.ok out)) :
    ∃ p next snap nextSnap,
      CanReturn (resolve ctx) (.ok p) ∧
      CanReturn (RootScripts.afterCleanup p snap) (.ok (next, nextSnap)) ∧
      p.cleanup = (if ctx.dry then [] else p.tree.opts.root :: p.tree.opts.workspaces.map Prod.snd) ∧
      (next.cleanup = p.cleanup ∨ next.cleanup = []) ∧
      (∃ locked observed,
        CanReturn (Reify.loadCiLock ctx.config.graph ctx.config.lock) (.ok locked) ∧
        CanReturn (Extension.fingerprint ctx.config.graph.root ctx.config.graph.extension.file)
          (.ok observed) ∧
        Synchronized next.solution.state locked next.tree next.solution.patches
          next.solution.extensionHash (.ok observed)) ∧
      (ctx.cfg.string "install-strategy" ≠ "linked" →
        ∃ s, CanReturn (schedule next) (.ok s) ∧ s.toPrepared = next ∧
          ∀ job : Publication (policy s), ∀ w ∈ job.writes, ctx.dry = false ∧
            (w.rel = Install.Save.hiddenFile ∨ w.rel = "yarn.lock")) := by
  obtain ⟨p, next, snap, nextSnap, resolved, hooked, ordinary⟩ := reify_preparation ctx prior out ok
  obtain ⟨_, _, roots, checked⟩ := resolve_ci_authorized ctx p ci resolved
  obtain ⟨_, sameSolution, remaining⟩ := after_cleanup_preserves p next snap nextSnap hooked
  refine ⟨p, next, snap, nextSnap, resolved, hooked, roots, remaining, ?_, ?_⟩
  · unfold Prepared.tree
    rw [sameSolution]
    exact checked
  · intro unlinked
    obtain ⟨s, planned⟩ := ordinary unlinked
    exact ⟨s, planned, (schedule_origin next s planned).1,
      (ci_schedule_policy ctx p next snap nextSnap s ci resolved hooked planned).2.1⟩

end Vnpm.Runtime.Reify
