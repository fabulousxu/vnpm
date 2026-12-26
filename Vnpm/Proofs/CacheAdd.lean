import Vnpm.Commands.Cache
import Vnpm.Proofs.StringKeys

namespace Vnpm.CacheCommand

open CLI Config Vnpm.Runtime

private theorem target_order (cfg : Layers) (ctx : Package.Spec.Context) (args : List String)
    (targets : List Package.Spec.Request)
    (ok : args.mapM (registryTarget cfg ctx) = some targets) :
    args.map (registryTarget cfg ctx) = targets.map some := by
  induction args generalizing targets with
  | nil => simp at ok; simp [← ok]
  | cons arg rest ih =>
    rw [List.mapM_cons] at ok
    cases h : registryTarget cfg ctx arg with
    | none => simp [h] at ok
    | some target =>
      cases t : rest.mapM (registryTarget cfg ctx) with
      | none => simp [h,t] at ok
      | some tail =>
        simp [h,t] at ok
        simp [← ok, h, ih tail t]

/-- A successful batch preserves each argument position, uses one registry
    and cannot issue two initial reads of the same metadata key. -/
theorem batch_keys (cfg : Layers) (ctx : Package.Spec.Context) (args : List String)
    (targets : List Package.Spec.Request) (ok : registryBatch cfg ctx args = some targets) :
    args.map (registryTarget cfg ctx) = targets.map some ∧
    1 < targets.length ∧
    (∀ t ∈ targets, HttpClient.registry cfg t.scope? = HttpClient.registry cfg) ∧
    (targets.map fun t => (HttpClient.packumentRequest cfg t false).url).Nodup := by
  simp only [registryBatch, Option.filter_eq_some_iff, Bool.and_eq_true, decide_eq_true_eq,
    List.all_eq_true, beq_iff_eq] at ok
  obtain ⟨ordered, ⟨long, site⟩, distinct⟩ := ok
  exact ⟨target_order cfg ctx args targets ordered, long, site, distinct ▸ StringKeys.distinct_nodup _⟩

theorem target_permitted (cfg : Layers) (ctx : Package.Spec.Context) (arg : String)
    (target : Package.Spec.Request) (ok : registryTarget cfg ctx arg = some target) :
    ∃ spec, Package.Spec.parse ctx arg = .ok spec ∧
      Registry.SourcePolicy.check cfg spec true = none ∧ spec.registry = true ∧
      (target = spec.request ∨ ∃ constraint, spec.source = .alias target constraint) := by
  cases parsed : Package.Spec.parse ctx arg with
  | error e => simp [registryTarget, parsed, Except.toOption] at ok
  | ok spec =>
    refine ⟨spec, rfl, ?_⟩
    cases checked : Registry.SourcePolicy.check cfg spec true with
    | some denial => simp [registryTarget, parsed, Except.toOption, checked, guard, failure] at ok
    | none =>
      cases src : spec.source <;>
        simp [registryTarget, parsed, Except.toOption, checked, guard, src, Package.Spec.Result.registry] at ok ⊢ <;>
        simp [← ok]

/-- No additional IO action runs for a failed slot, even though other
    slots can continue populating the cache. -/
theorem skip_failed (cl : HttpClient.Client) (err : Result) :
    (do refresh cl (← download cl (.error err))) = pure err := by
  rfl

/-- With one socket, a rejection from the next job is returned in the
    exact post-request state. No other job gets to change that state. -/
theorem one_socket_failure {α β : Type} (request : α → IO (Except Result β))
    (job : α) (rest : List α) (done : Array β) (err : Result)
    (s t : ST.Internal.Void IO.RealWorld)
    (failed : request job s = .ok (.error err) t) :
    runQueue 1 request (job :: rest) done s = .ok (.error err) t := by
  have step (k : Except Result β → IO (Except Result (List β))) :
      (request job >>= k) s = k (.error err) t := by
    change EST.bind (request job) k s = _
    simp only [EST.bind, failed]
  rw [runQueue, step]
  simp only [Nat.sub_self, List.take_zero]
  rfl

theorem first_error (before after : List Result) (err : Result)
    (successes : ∀ r ∈ before, r.exitCode = 0) (failed : err.exitCode ≠ 0) :
    let out := combine (before ++ err :: after)
    out.exitCode = err.exitCode ∧ out.errorCode = err.errorCode ∧ out.stdout = err.stdout ∧
      out.stderr = String.join ((before ++ after).filterMap fun r =>
        if r.exitCode == 0 then some r.stderr else none) ++ err.stderr := by
  have noFailure : before.find? (·.exitCode != 0) = none :=
    List.find?_eq_none.mpr fun r hr => by simp [successes r hr]
  simp [combine, List.find?_append, noFailure, failed]

end Vnpm.CacheCommand
