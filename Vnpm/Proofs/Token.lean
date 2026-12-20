import Vnpm.Registry.TokenCreate
import Vnpm.Runtime.AccountSession

namespace Vnpm.Cidr

theorem canonical {s : String} {maxValue : Nat} (ok : decimal s maxValue = true) :
    ∃ n ≤ maxValue, s = toString n := by
  simp [decimal,Option.any_eq_true] at ok
  obtain ⟨n,_,bound,rfl⟩ := ok
  exact ⟨n,bound,rfl⟩

theorem bounded_ipv4 {s : String} (ok : v4 s = true) :
    ∃ addr bits, s.splitOn "/" = [addr,bits] ∧ (addr.splitOn ".").length = 4 ∧
      (∀ part ∈ addr.splitOn ".", ∃ n ≤ 255, part = toString n) ∧
      ∃ n ≤ 32, bits = toString n := by
  unfold v4 at ok
  split at ok
  · rename_i addr bits parsed
    simp only [address4,Bool.and_eq_true,beq_iff_eq,List.all_eq_true] at ok
    exact ⟨addr,bits,parsed,ok.1.1,fun part member => canonical (ok.1.2 part member),canonical ok.2⟩
  · contradiction

theorem all_ipv4 {raw out : List String} (ok : validate raw = .ok out) :
    out = split raw ∧ ∀ s ∈ out, v4 s = true := by
  unfold validate at ok
  dsimp only at ok
  split at ok
  · rename_i h
    cases ok
    exact ⟨rfl,by simpa using List.find?_eq_none.mp h⟩
  · split at ok <;> contradiction

end Vnpm.Cidr

namespace Vnpm.Registry.Token

open Address

theorem cursor {base href url : String} (ok : nextPage base href = some url) :
    ∃ start target : URL, Address.parse (initial base) = some start ∧ url = target.format ∧
      start.scheme = target.scheme ∧ start.host = target.host ∧ start.path = target.path := by
  simp [nextPage,guard,Option.bind_eq_some_iff,sameOrigin] at ok
  obtain ⟨start,h,target,_,⟨scheme,host,path,_⟩,rfl⟩ := ok
  exact ⟨start,target,h,rfl,scheme,host,path⟩

theorem distinct {key : String} {others : List String} {n : Nat} (ok : unique key others n = true) :
    ∀ other ∈ others, part other n ≠ part key n := by
  simpa [unique] using ok

theorem minimal (key : String) (others : List String) :
    (short key others = key ∧ ∀ n, 6 ≤ n → n < key.length → unique key others n = false) ∨
    ∃ n, 6 ≤ n ∧ n < key.length ∧ short key others = part key n ∧ unique key others n = true ∧
      ∀ m, 6 ≤ m → m < n → unique key others m = false := by
  unfold short
  cases h : (lengths key).find? (unique key others) with
  | none =>
    left
    refine ⟨rfl,?_⟩
    intro n lo hi
    have member : n ∈ lengths key := List.mem_range'_1.mpr ⟨lo,by omega⟩
    simpa using List.find?_eq_none.mp h n member
  | some n =>
    right
    obtain ⟨lo,hi⟩ := List.mem_range'_1.mp (List.mem_of_find?_eq_some h)
    obtain ⟨ok,i,_,atI,prior⟩ := List.find?_eq_some_iff_getElem.mp h
    refine ⟨n,lo,by omega,rfl,ok,?_⟩
    simp only [lengths,List.getElem_range',Nat.one_mul] at atI prior
    intro m low smaller
    have eq : 6 + (m - 6) = m := by omega
    simpa [eq] using prior (m-6) (by omega)

theorem unique_key (tokens : List Record) (id : String) (t : Record) (one : candidates tokens id = [t]) :
    select tokens id = .ok ⟨t.key,false⟩ ∧ t ∈ tokens ∧ t.key.startsWith id = true := by
  have member : t ∈ candidates tokens id := by simp [one]
  exact ⟨by simp [select,one],List.mem_filter.mp member⟩

theorem ambiguous (tokens : List Record) (id : String) (a b : Record) (rest : List Record)
    (many : candidates tokens id = a :: b :: rest) :
    ∃ e, resolve tokens id = .error e := by simp [resolve,select,many,Bind.bind,Except.bind]

theorem by_value {tokens : List Record} {id value : String} (ok : select tokens id = .ok ⟨value,true⟩) :
    candidates tokens id = [] ∧ value = id ∧
      ∃ t ∈ tokens, t.hint ≠ "" ∧ id.startsWith t.hint = true := by
  unfold select at ok
  split at ok
  · cases ok
  · rename_i empty
    split at ok
    · rename_i test
      cases ok
      exact ⟨empty,rfl,by simpa [fallback] using test⟩
    · contradiction
  · contradiction

theorem safe_target {ts : List Record} {id : String} {t : Target} (ok : resolve ts id = .ok t) :
    select ts id = .ok t ∧ id ≠ "" ∧ safe t.value = true := by
  unfold resolve at ok
  cases h : select ts id with
  | error e => rw [h] at ok; contradiction
  | ok x =>
    rw [h] at ok
    simp [Bind.bind,Except.bind] at ok
    split at ok
    · contradiction
    · rename_i good
      cases ok
      exact ⟨rfl,by simpa using good⟩

theorem complete {ts : List Record} {ids : List String} {targets : List Target}
    (ok : plan ts ids = .ok targets) :
    targets.length = ids.length ∧ ∀ (i : Nat) id, ids[i]? = some id →
      ∃ t, targets[i]? = some t ∧ resolve ts id = .ok t := by
  unfold plan at ok
  induction ids generalizing targets with
  | nil =>
    change Except.ok [] = _ at ok
    cases ok
    simp
  | cons head tail ih =>
    rw [List.mapM_cons] at ok
    cases hh : resolve ts head with
    | error e => rw [hh] at ok; contradiction
    | ok t =>
      rw [hh] at ok
      cases ht : tail.mapM (resolve ts) with
      | error e => rw [ht] at ok; contradiction
      | ok rest =>
        rw [ht] at ok
        cases ok
        obtain ⟨hsize,all⟩ := ih ht
        refine ⟨by simp [hsize],?_⟩
        intro i id atI
        cases i with
        | zero =>
          simp at atI
          subst id
          exact ⟨t,rfl,hh⟩
        | succ i => simpa using all i id (by simpa using atI)

theorem refused {m : Type → Type} [Monad m] (dry offline : Bool) (ts : List Record)
    (ids : List String) (send : Target → m Unit) {e : String} (bad : plan ts ids = .error e) :
    revoke dry offline ts ids send = pure (.error e) := by
  simp [revoke,bad]

theorem bad_argument {m : Type → Type} [Monad m] (dry offline : Bool) (ts : List Record)
    (ids : List String) (send : Target → m Unit) (i : Nat) (id problem : String)
    (atI : ids[i]? = some id) (bad : resolve ts id = .error problem) :
    ∃ msg, revoke dry offline ts ids send = pure (.error msg) := by
  cases h : plan ts ids with
  | error e => exact ⟨e,refused dry offline ts ids send h⟩
  | ok targets =>
    obtain ⟨_,_,ok⟩ := (complete h).2 i id atI
    rw [bad] at ok
    contradiction

theorem inactive {m : Type → Type} [Monad m] [LawfulMonad m] (dry offline : Bool) (ts : List Record)
    (ids : List String) (send : Target → m Unit) (disabled : dry || offline) :
    revoke dry offline ts ids send = pure (plan ts ids) := by
  cases h : plan ts ids <;> cases dry <;> cases offline <;> simp_all [revoke]

theorem delivered {m : Type → Type} [Monad m] (ts : List Record) (ids : List String)
    (send : Target → m Unit) {targets : List Target} (ok : plan ts ids = .ok targets) :
    revoke false false ts ids send = (do targets.forM send; pure (.ok targets)) := by
  simp [revoke,ok]

namespace Create

open Config

theorem not_from_project {cfg : Layers} (h : authorized cfg = true) :
    ∀ key ∈ fields, cfg.values key = (cfg.set .project {}).values key := by
  simpa [authorized] using h

theorem direct_iff (cfg : Layers) :
    grantsPublish cfg = true ↔ cfg.string "packages-and-scopes-permission" = "read-write" := by
  simp [grantsPublish]

theorem credentials (cfg : Layers) (password : String) (cidrs : List String) :
    (body cfg password cidrs).get? "password" = some (.str password) := by rfl

theorem grant_origin (cfg : Layers) (key val : String)
    (p : (key,Json.str val) ∈ permissions cfg) :
    (key = "packages_and_scopes_permission" ∧ cfg.string "packages-and-scopes-permission" = val) ∨
    (key = "orgs_permission" ∧ cfg.string "orgs-permission" = val) := by
  unfold permissions optional at p
  dsimp only at p
  split at p <;> split at p <;> simp at p <;> grind

theorem output (doc : Json) (key : String) (v : Json) (kept : (key,v) ∈ (visible doc).fields) :
    (key,v) ∈ doc.fields ∧ key ≠ "key" ∧ key ≠ "updated" ∧ key ≠ "password" := by
  cases doc <;> simp_all [visible,Json.fields]

theorem blocked {m : Type → Type} [Monad m] (cfg : Layers) (cidrs : List String)
    (ask : Unit → m String) (send : String → Json → m Json)
    (denied : cfg.flag "dry-run" = true ∨ cfg.flag "offline" = true ∨ authorized cfg = false) :
    request cfg cidrs ask send = pure none := by
  rcases denied with h|h|h <;> simp [request,h]

end Create
end Vnpm.Registry.Token

namespace Vnpm.Runtime.AccountSession

open Registry Config

theorem user_registry {cfg : Layers} {base : String} (ok : permitted cfg base = true) :
    (cfg.set .project {}).string "registry" = base ∧
    ∃ u, Address.parse base = some u ∧ Oidc.secure u = true ∧ Mfa.trusted cfg u = true := by
  simp only [permitted,Bool.and_eq_true,beq_iff_eq,Option.any_eq_true] at ok
  obtain ⟨⟨⟨source,_⟩,_⟩,u,parsed,⟨safe,trusted⟩,_⟩ := ok
  exact ⟨source,u,parsed,safe,trusted⟩

end Vnpm.Runtime.AccountSession
