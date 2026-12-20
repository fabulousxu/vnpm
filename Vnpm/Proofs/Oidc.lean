import Vnpm.Runtime.Oidc

namespace Vnpm.Registry.Oidc

open Config Http Address

theorem prepared {env : Environment} {target trusted : URL} {name : String} {plan : Plan}
    (ok : prepare env target trusted name = some plan) :
    enabled env = true ∧ allowed target trusted = true ∧ name ≠ "" ∧
    identity env target = some plan.source ∧
    plan.endpoint = target.origin ++ "/-/npm/v1/oidc/token/exchange/package/" ++ name ∧
    plan.key = "//" ++ target.host ++ "/:_authToken" := by
  unfold prepare at ok
  split at ok
  · rename_i guard
    obtain ⟨s,h,rfl⟩ := Option.map_eq_some_iff.mp ok
    simp_all
  · contradiction

theorem trusted_root {target trusted : URL} (ok : allowed target trusted = true) :
    target.scheme = trusted.scheme ∧ target.host = trusted.host ∧
      target.path = "/" ∧ trusted.path = "/" ∧ target.query = "" ∧ trusted.query = "" ∧
      secure target = true := by
  simp [allowed,sameOrigin] at ok
  exact ⟨ok.1.1.1.1.2.1,ok.1.1.1.1.2.2,ok.1.1.1.2,ok.1.1.2,ok.1.2,ok.2,ok.1.1.1.1.1⟩

theorem opted_out (env : Environment) (off : env.lookup "CI" = some "false")
    (target trusted : URL) (name : String) :
    prepare env target trusted name = none := by
  simp [prepare,enabled,CI.github,CI.gitlab,CI.circle,CI.enabled,off]

theorem token_first (env : Environment) (target : URL) (token : String)
    (provided : env.lookup "NPM_ID_TOKEN" = some token) (good : usable token = true) :
    identity env target = some (.token token) := by
  have ne : token.isEmpty = false := by
    unfold usable at good
    simpa using (Bool.and_eq_true_iff.mp good).1
  simp [identity,provided,ne,good,guard]

theorem exchange_headers (fields : Headers) (url token : String) :
    let req := exchangeRequest fields url token
    req.cache = false ∧ req.url = url ∧
    req.headers.lookup "authorization" = some ("Bearer " ++ token) ∧
    (∀ h ∈ req.headers, h.1 = "authorization" → h.2 = "Bearer " ++ token) := by
  refine ⟨rfl,rfl,rfl,?_⟩
  intro h member key
  simp only [exchangeRequest,List.mem_append,List.mem_cons,List.mem_nil_iff,or_false,List.mem_filter] at member
  rcases member with (rfl | rfl) | h
  · rfl
  · simp at key
  · simp [key] at h

theorem valid_response {field token : String} {out : Outcome} (h : response field out = some token) :
    usable token = true ∧ ∃ r, out = .ok r ∧ 200 ≤ r.status ∧ r.status < 300 ∧
      ∃ doc, r.json = some doc ∧ doc.text field = token := by
  cases out with
  | error e => contradiction
  | ok r =>
    by_cases ok : 200 ≤ r.status ∧ r.status < 300
    · cases hdoc : r.json with
      | none => simp [response,guard,ok,hdoc] at h
      | some doc =>
        by_cases good : usable (doc.text field) = true
        · simp [response,guard,ok,hdoc,good] at h
          subst token
          exact ⟨good,r,rfl,ok.1,ok.2,doc,hdoc,rfl⟩
        · simp [response,guard,ok,hdoc,good,failure] at h
    · simp [response,guard,ok,failure] at h

theorem fallback (cfg : Layers) : install cfg none = cfg := rfl

theorem local_grant (cfg : Layers) (g : Grant) :
    (install cfg (some g)).get g.key = some (.text g.token) ∧
    ∀ src, src ≠ .cli → (install cfg (some g)).atSource src = cfg.atSource src := by
  refine ⟨?_,?_⟩
  · simp [install,Layers.get,Layers.find,priority,Layers.selectFrom,Layers.read,Layers.set]
  · intro src hs
    simp [install,Layers.set,hs]

theorem other_keys (cfg : Layers) (g : Grant) (key : String) (other : key ≠ g.key) :
    ∀ src, (install cfg (some g)).read src key = cfg.read src key := by
  intro src
  by_cases isCli : src = .cli
  · subst src
    simp [install,Layers.set,Layers.read,List.lookup_cons,beq_eq_false_iff_ne.mpr other]
  · simp [Layers.read,(local_grant cfg g).2 src isCli]

theorem no_io {m : Type → Type} [Monad m] (dry offline : Bool) (plan : Option Plan)
    (headers : Headers) (get post : Request → m Outcome)
    (deny : dry = true ∨ offline = true ∨ plan = none) :
    exchange dry offline plan headers get post = pure none := by
  rcases deny with hd | ho | hn <;> simp [exchange, *]

end Vnpm.Registry.Oidc

namespace Vnpm.Runtime.HttpClient

theorem protected_exchange (loaded : Loaded) (cl : Client) (p : Package.Spec.Request)
    (deny : cl.cfg.flag "dry-run" = true ∨ cl.cfg.flag "offline" = true) :
    exchangeFor loaded cl p = pure none := by
  unfold exchangeFor
  apply Registry.Oidc.no_io
  exact deny.imp_right Or.inl

end Vnpm.Runtime.HttpClient
