import Vnpm.Runtime.Submit

namespace Vnpm.Registry.Submit

open Config Http Address

theorem preview {m : Type → Type} [Monad m] (offline : Bool) (base url : String)
    (send : URL → m Outcome) :
    dispatch true offline base url send = pure (.ok none) := by rfl

theorem cache_only {m : Type → Type} [Monad m] (base url : String) (send : URL → m Outcome) :
    dispatch false true base url send = pure (.error (unavailable url)) := by rfl

theorem outside {m : Type → Type} [Monad m] (base url : String) (send : URL → m Outcome)
    (scope target : URL) (src : Address.parse base = some scope) (dst : Address.parse url = some target)
    (blocked : under scope target = false) :
    dispatch false false base url send =
      pure (.error ⟨"EUNSAFEURL","Refusing write outside the selected registry"⟩) := by
  simp [dispatch,src,dst,blocked]

theorem no_post_retry (n : Nat) (change : Change) (post : change.method = .post) :
    attempts n (some change) = 0 := by simp [attempts,post]

theorem see_other (change : Option Change) : continueWith 303 change = none := by
  simp [continueWith]

theorem preserve_on_307 (change : Option Change) : continueWith 307 change = change := by
  simp [continueWith]

theorem invalidation_iff (status : Nat) (change : Option Change) :
    invalidates status change = true ↔ change.isSome = true ∧ 200 ≤ status ∧ status < 400 := by
  simp [invalidates,and_assoc]

theorem direct_scope {base target : URL} (permitted : under base target = true) :
    base.scheme = target.scheme ∧ base.host = target.host ∧
      (target.path = base.path ∨
       target.path.startsWith ((base.path.dropSuffix "/").toString ++ "/") = true) := by
  simpa [under,sameOrigin,and_assoc] using permitted

theorem redirect_scope (cfg : Layers) (scope target : URL) (req : Request)
    (pass : allowed scope req target cfg = true) :
    under scope target = true ∧ ∃ src, Address.parse req.url = some src ∧
      Credentials.forward cfg src target req.headers = req.headers ∧
      Credentials.identity cfg src = Credentials.identity cfg target := by
  simpa [allowed,Option.any_eq_true] using pass

theorem approved_target (cfg : Layers) (scope : URL) (req : Request) (res : Response)
    (change op : Option Change) (hop : Nat) (out : Request)
    (ok : next scope cfg req res change hop = .ok (out,op)) :
    ∃ target, Address.parse out.url = some target ∧ allowed scope req target cfg = true := by
  unfold next at ok
  cases h : Redirect.follow cfg req res hop <;> simp [h,Bind.bind,Except.bind] at ok
  rename_i r
  cases ht : Address.parse r.url <;> simp [ht] at ok
  rename_i target
  by_cases pass : allowed scope req target cfg
  · simp [pass] at ok
    cases ok
    exact ⟨target,ht,pass⟩
  · simp [pass] at ok

end Vnpm.Registry.Submit

namespace Vnpm.Runtime.HttpClient

open Registry Registry.Http

theorem preview_no_submit (cl : Client) (base : String) (req : Request) (change : Submit.Change)
    (preview : cl.cfg.flag "dry-run" = true) :
    cl.submit base req change = pure (.ok none) := by
  unfold Client.submit
  rw [preview]
  apply Submit.preview

theorem offline_no_submit (cl : Client) (base : String) (req : Request) (change : Submit.Change)
    (live : cl.cfg.flag "dry-run" = false) (offline : cl.cfg.flag "offline" = true) :
    cl.submit base req change = pure (.error (unavailable req.url)) := by
  unfold Client.submit
  rw [live,offline]
  apply Submit.cache_only

end Vnpm.Runtime.HttpClient

namespace Vnpm.Runtime.Payload

theorem missing_iff (pid token : UInt32) : path? pid token = none ↔ token.toNat = 0 := by
  unfold path?
  split <;> simp_all

theorem path_exact (pid token : UInt32) (file : String) (ok : path? pid token = some file) :
    ∃ fd : Nat, fd + 1 = token.toNat ∧ file = s!"/proc/{pid}/fd/{fd}" := by
  unfold path? at ok
  split at ok
  · contradiction
  · exact ⟨token.toNat - 1, by omega, (Option.some.inj ok).symm⟩

end Vnpm.Runtime.Payload
