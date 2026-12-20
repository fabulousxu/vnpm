import Vnpm.Registry.WebAuth

namespace Vnpm.Registry.Login

open Config Address

theorem authorized {cfg : Layers} {t : Target} (h : target cfg = some t) :
    t.base = registry (cfg.set .project {}) ∧ t.scope = (cfg.set .project {}).string "scope" ∧
    Oidc.secure t.url = true ∧ Mfa.trusted cfg t.url = true ∧ t.url.path.endsWith "/" = true ∧
    t.key = "//" ++ t.url.host ++ t.url.path := by
  simp [target,guard,Option.bind_eq_some_iff] at h
  obtain ⟨hbase,url,_,⟨secure,trusted,_,_⟩,⟨_,scope⟩,⟨slash,_,_⟩,key,_,auth,rfl⟩ := h
  exact ⟨hbase.symm,scope.symm,secure,trusted,slash,auth⟩

theorem literal {t : Target} {doc : Ini.Document} {token text : String}
    (h : t.content doc token = some text) :
    usable token = true ∧
    ((Ini.decode text).entries.lookup (t.key ++ ":_authToken")).bind Json.string? = some token ∧
    (t.scope ≠ "" →
      ((Ini.decode text).entries.lookup (t.scope ++ ":registry")).bind Json.string? = some t.base) := by
  simp [Target.content,guard,Option.bind_eq_some_iff] at h
  obtain ⟨safe,stored,scope,rfl⟩ := h
  exact ⟨safe,Option.bind_eq_some_iff.mpr stored,fun hs => Option.bind_eq_some_iff.mpr (scope hs)⟩

theorem literal_only {s : String} (valid : usable s = true) :
    Oidc.usable s = true ∧ s.contains "${" = false ∧ s ≠ "true" ∧ s ≠ "false" ∧ s ≠ "null" := by
  simp [usable] at valid
  exact ⟨valid.1.1,by simpa using valid.1.2,valid.2⟩

variable {m : Type → Type} [Monad m]

theorem disabled (dry offline : Bool) (t : Target) (doc : Ini.Document) (token : String)
    (save : String → m Unit) (h : dry || offline) :
    persist dry offline t doc token save = pure false := by
  simp only [persist,h,ite_true]

theorem rejected {t : Target} {doc : Ini.Document} {token : String} (save : String → m Unit)
    (h : t.content doc token = none) : persist false false t doc token save = pure false := by
  simp [persist,h]

theorem saved [LawfulMonad m] {t : Target} {doc : Ini.Document} {token text : String} (save : String → m Unit)
    (h : t.content doc token = some text) :
    persist false false t doc token save = (do save text; pure true) := by
  simp [persist,h]

theorem account {name rev : String} {data : Json} (h : revision name data = some rev) :
    Membership.resource rev = true ∧ rev.toList.all (fun c => c.isAlphanum || "-_.".contains c) = true ∧
    (data.get "name" (.str name)).string? = some name ∧
    (data.get "_id" (.str ("org.couchdb.user:" ++ name))).string? = some ("org.couchdb.user:" ++ name) := by
  simp [revision,guard,Option.bind_eq_some_iff] at h
  obtain ⟨⟨resource,valid⟩,identity,rfl⟩ := h
  refine ⟨resource,?_,identity⟩
  simp
  intro c hc
  specialize valid c hc
  grind

theorem merged (name password stamp : String) (data : Json) :
    let result := merge name password stamp data
    result.get "name" = .str name ∧ result.get "password" = .str password ∧
    result.get "date" = .str stamp ∧ result.get "roles" = data.get "roles" (.arr []) := by
  exact ⟨rfl,rfl,rfl,rfl⟩

theorem protected_fields (data : Json) (key : String) (val : Json) (kept : (key,val) ∈ extra data) :
    (key,val) ∈ data.fields ∧ key ∉ ["_id","name","password","type","date","roles","__proto__"] := by
  simpa [extra] using kept

theorem basic_request (cfg : Layers) (url : URL) (name password : String) :
    let c := basic cfg url name password
    let key := "//" ++ url.host ++ url.path
    c.string (key ++ ":_authToken") = "" ∧
    c.string (key ++ ":_auth") = Binary.base64 (name ++ ":" ++ password).toUTF8 := by
  have diff : ("//" ++ url.host ++ url.path ++ ":_auth" ==
      "//" ++ url.host ++ url.path ++ ":_authToken") = false := by simp
  simp [basic,Layers.string,Layers.get,Layers.find,priority,Layers.selectFrom,Layers.read,Layers.set,
    List.lookup_cons,diff]

end Vnpm.Registry.Login

namespace Vnpm.Registry.WebAuth

open Address

theorem confined {base : URL} {login done : String} {d : Dialog} (h : dialog base login done = some d) :
    ∃ page, Address.parse d.login = some page ∧ Oidc.secure page = true ∧
      Oidc.secure d.poll = true ∧ Submit.under base d.poll = true ∧ d.poll.path.contains '%' = false := by
  simp [dialog,guard,Option.bind_eq_some_iff] at h
  obtain ⟨page,hpage,remote,_,⟨safe,secure,scope⟩,⟨path,_⟩,rfl⟩ := h
  exact ⟨page,hpage,safe,secure,scope,by simpa using path⟩

theorem forwarded {base remote : URL} (canonical : Proxy.hostname remote = "registry.npmjs.org") :
    (rewrite base remote).origin = base.origin ∧ (rewrite base remote).query = remote.query := by
  simp [rewrite,canonical,URL.origin]

theorem token {status : Nat} {body : Json} {retry value : String}
    (ok : step status body retry = .token value) :
    status = 200 ∧ Login.usable value = true ∧ value = body.text "token" := by
  unfold step at ok
  split at ok
  · rename_i h
    dsimp only at ok
    split at ok
    · rename_i safe
      cases ok
      exact ⟨by simpa using h,safe,rfl⟩
    · contradiction
  · split at ok <;> contradiction

theorem pending {status delay : Nat} {body : Json} {retry : String}
    (ok : step status body retry = .pending delay) : status = 202 ∧ delay = waitMs retry := by
  unfold step at ok
  split at ok
  · dsimp only at ok
    split at ok <;> contradiction
  · split at ok
    · rename_i h
      cases ok
      exact ⟨by simpa using h,rfl⟩
    · contradiction

theorem fallback_iff {s : Nat} : fallback s = true ↔ 400 ≤ s ∧ s ≤ 500 := by simp [fallback]

end Vnpm.Registry.WebAuth
