import Vnpm.Runtime.Oidc
import Vnpm.Config.Edit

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
  · simp [install,Grant.binding,Layers.get,Layers.find,priority,Layers.selectFrom,Layers.read,Layers.set]
  · intro src hs
    simp [install,Layers.set,hs]

theorem other_keys (cfg : Layers) (g : Grant) (key : String) (other : key ≠ g.key) :
    ∀ src, (install cfg (some g)).read src key = cfg.read src key := by
  intro src
  by_cases isCli : src = .cli
  · subst src
    simp [install,Grant.binding,Layers.set,Layers.read,List.lookup_cons,beq_eq_false_iff_ne.mpr other]
  · simp [Layers.read,(local_grant cfg g).2 src isCli]

theorem withdraw_install (cfg : Layers) (grant : Option Grant) :
    withdraw (install cfg grant) (grant.map Grant.binding) = cfg := by
  cases grant with
  | none => rfl
  | some g =>
    cases cfg
    simp only [install, withdraw, Option.map_some, Layers.set, ↓reduceIte, List.erase_cons_head]
    congr 1
    funext src
    by_cases h : src = .cli <;> simp [h]

/-- The layer and its document bytes selected for saving are independent
    of the grant, for each of the three writable configuration locations. -/
theorem save_unchanged (cfg : Layers) (grant : Option Grant) (loc : Edit.Location) :
    (install cfg grant).atSource loc.source = cfg.atSource loc.source ∧
    Ini.encode ((install cfg grant).atSource loc.source).document =
      Ini.encode (cfg.atSource loc.source).document := by
  cases grant with
  | none => exact ⟨rfl,rfl⟩
  | some g =>
    have h := (local_grant cfg g).2 loc.source (by cases loc <;> decide)
    exact ⟨h, by rw [h]⟩

theorem no_io_reporting {m : Type → Type} [Monad m] (dry offline : Bool) (plan : Option Plan)
    (headers : Headers) (get post : Request → m Outcome)
    (notify : Diagnostic → m Unit)
    (deny : dry = true ∨ offline = true ∨ plan = none) :
    exchange dry offline plan headers get post notify = pure none := by
  rcases deny with hd | ho | hn <;> simp [exchange, *]

theorem no_io {m : Type → Type} [Monad m] (dry offline : Bool) (plan : Option Plan)
    (headers : Headers) (get post : Request → m Outcome)
    (deny : dry = true ∨ offline = true ∨ plan = none) :
    exchange dry offline plan headers get post = pure none :=
  no_io_reporting dry offline plan headers get post _ deny

theorem prepared_no_skip {env : Environment} {target trusted : URL} {name : String} {plan : Plan}
    (ok : prepare env target trusted name = some plan) : skipped env = none := by
  obtain ⟨he,_,_,h,_⟩ := prepared ok
  have present : CI.present env "NPM_ID_TOKEN" =
      !((env.lookup "NPM_ID_TOKEN").getD "").isEmpty := by
    cases ht : env.lookup "NPM_ID_TOKEN" <;> simp [CI.present,ht]
  by_cases hasToken : ((env.lookup "NPM_ID_TOKEN").getD "").isEmpty = true
  · simp [identity,hasToken,guard,Option.bind_eq_some_iff] at h
    obtain ⟨github,url,hu,endpoint,hp,secret,hs,⟨_,usableSecret⟩,_⟩ := h
    have nonempty : url.isEmpty = false := by
      have ne : url ≠ "" := by
        intro h
        subst url
        have empty : Address.parse "" = none := rfl
        rw [empty] at hp
        contradiction
      simpa using ne
    have secretSet : CI.present env "ACTIONS_ID_TOKEN_REQUEST_TOKEN" = true := by
      simp [CI.present,hs]
      simpa using (Bool.and_eq_true_iff.mp usableSecret).1
    simp [skipped,he,present,hasToken,github,hu,nonempty,hp,secretSet,guard]
  · simp [skipped,he,present,hasToken,guard]

theorem skipped_no_io {m : Type → Type} [Monad m] {env : Environment} {note : Diagnostic}
    (target trusted : URL) (name : String) (dry offline : Bool) (headers : Headers)
    (get post : Request → m Outcome) (notify : Diagnostic → m Unit)
    (hint : skipped env = some note) :
    exchange dry offline (prepare env target trusted name) headers get post notify = pure none := by
  apply no_io_reporting
  right
  right
  cases hp : prepare env target trusted name with
  | none => rfl
  | some _ =>
    rw [prepared_no_skip hp] at hint
    contradiction

end Vnpm.Registry.Oidc

namespace Vnpm.Runtime.HttpClient

theorem Client.replace_grant (cl : Client) (first second : Option Registry.Oidc.Grant) :
    (cl.withToken first).withToken second = cl.withToken second := by
  simp only [Client.withToken, Registry.Oidc.withdraw_install]

theorem Client.reset_grant (cl : Client) (grant : Option Registry.Oidc.Grant)
    (fresh : cl.temporary = none) : (cl.withToken grant).withToken none = cl := by
  rw [Client.replace_grant]
  cases cl
  simp_all [Client.withToken, Registry.Oidc.withdraw, Registry.Oidc.install]

theorem Client.acquire_fresh {m : Type → Type} [Monad m] (cl : Client)
    (prior : Option Registry.Oidc.Grant) (action : Client → m (Option Registry.Oidc.Grant)) :
    (cl.withToken prior).acquire action = cl.acquire action := by
  simp only [Client.acquire, Client.replace_grant]

theorem protected_reporting {m : Type → Type} [Monad m] [MonadLiftT IO m]
    (loaded : Loaded) (cl : Client) (p : Package.Spec.Request)
    (notify : Registry.Oidc.Diagnostic → m Unit)
    (deny : cl.cfg.flag "dry-run" = true ∨ cl.cfg.flag "offline" = true) :
    exchangeReporting loaded cl p notify = pure none := by
  unfold exchangeReporting
  apply Registry.Oidc.no_io_reporting
  exact deny.imp_right Or.inl

theorem protected_exchange (loaded : Loaded) (cl : Client) (p : Package.Spec.Request)
    (deny : cl.cfg.flag "dry-run" = true ∨ cl.cfg.flag "offline" = true) :
    exchangeFor loaded cl p = pure none := by
  exact protected_reporting loaded cl p _ deny

theorem protected_publication (loaded : Loaded) (cl : Client) (p : Package.Spec.Request)
    (deny : cl.cfg.flag "dry-run" = true ∨ cl.cfg.flag "offline" = true) :
    publicationGrant loaded cl p = pure none := by
  have noReport := protected_reporting (m := RegistryAPI.Run) loaded cl p
  rcases deny with hd | ho
  · simp [publicationGrant,hd,noReport _ (Or.inl hd)]
  · simp [publicationGrant,ho,noReport _ (Or.inr ho)]

end Vnpm.Runtime.HttpClient
