import Vnpm.Api.HttpReply
import Vnpm.Proofs.ApiTransport

namespace Vnpm.Api.HttpReply

open Registry Address Transport

theorem not_auth (status : Nat) (auth : String) (hint : Bool) (other : status ≠ 401) :
    classify status auth hint = .general := by simp [classify,other]

theorem ip_first (auth : String) (hint : Bool) (has : auth.isEmpty = false)
    (ip : "ipaddress" ∈ methods auth) : classify 401 auth hint = .ip := by
  simp [classify,has,ip]

theorem prompt_iff (status : Nat) (auth : String) (hint : Bool) :
    classify status auth hint = .otp ↔ status = 401 ∧
    ((auth.isEmpty = true ∧ hint = true) ∨
      (auth.isEmpty = false ∧ "ipaddress" ∉ methods auth ∧ "otp" ∈ methods auth)) := by
  by_cases n : status = 401
  · cases a : auth.isEmpty
    · by_cases ip : "ipaddress" ∈ methods auth <;> simp [classify,n,a,ip]
    · cases hint <;> simp [classify,n,a]
  · simp [not_auth status auth hint n,n]

theorem otp_code (status : Nat) (auth : String) (hint : Bool)
    (prompt : classify status auth hint = .otp) :
    status = 401 ∧ (classify status auth hint).code status = "EOTP" := by
  exact ⟨((prompt_iff ..).mp prompt).1, by rw [prompt]; rfl⟩

theorem safe_route (data : Json) (p : Prepared) (url : URL)
    (ok : routeAllowed data p url = true) :
    sameOrigin p.base url = true ∧ Submit.under p.base url = true ∧
      select ((data.get "fields").items.filterMap Json.string?) (populated data "force") url = p.identity := by
  simp [routeAllowed] at ok
  exact ⟨(Bool.and_eq_true_iff.mp ok.1).1,ok⟩

theorem authorize_iff (data : Json) (p : Prepared) (source target : URL) (method : String) (status : Nat)
    (reply : Json) : authorize data p source target method status = .ok reply ↔
      routeAllowed data p source = true ∧ routeAllowed data p target = true ∧
      reply = .arr [.str target.format,.str (redirectedMethod method status)] := by
  simp only [authorize, Bool.and_eq_true_iff]
  split
  · rename_i yes
    simp [yes,eq_comm]
  · rename_i no
    simp
    exact fun a b _ => no ⟨a,b⟩

theorem identity_preserved (data : Json) (p : Prepared) (source target : URL) (method : String)
    (status : Nat) (reply : Json) (ok : authorize data p source target method status = .ok reply) :
    let selectFor := select ((data.get "fields").items.filterMap Json.string?) (populated data "force")
    selectFor source = selectFor target ∧ sameOrigin p.base target = true := by
  obtain ⟨a,b,_⟩ := (authorize_iff ..).mp ok
  obtain ⟨_,_,s⟩ := safe_route _ _ _ a
  obtain ⟨origin,_,t⟩ := safe_route _ _ _ b
  exact ⟨s.trans t.symm,origin⟩

theorem redirect_success (data : Json) (items : List Json) (ok : redirect data = .ok (.arr items)) :
    ∃ status hops p source target,
      (data.text "status").toNat? = some status ∧ Redirect.follows status = true ∧
      (data.text "hops").toNat? = some hops ∧ hops < 20 ∧
      prepare (data.get "input") = .ok p ∧
      Address.parse (data.text "url") = some source ∧
      routeAllowed (data.get "input") p source = true ∧ routeAllowed (data.get "input") p target = true ∧
      items = [.str target.format,.str (redirectedMethod (data.text "method") status)] := by
  simp only [redirect] at ok
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  split at ok
  · cases ok
  rename_i _ status st _ hops hp follows
  simp only [bound_success] at ok
  obtain ⟨p,pick,h⟩ := ok
  split at h <;> try contradiction
  split at h <;> try contradiction
  split at h <;> try contradiction
  split at h <;> try contradiction
  obtain ⟨hs,ht,eq⟩ := (authorize_iff ..).mp h
  exact ⟨status,hops,p,_,_,st,by simpa using follows,hp,by omega,pick,
    by assumption,hs,ht,Json.arr.inj eq⟩

theorem write_preserved (method : Submit.Method) (status : Nat)
    (ok : Submit.continueWith status (some {method}) = some {method}) :
    redirectedMethod method.text status = method.text := by
  simp only [Submit.continueWith] at ok
  split at ok <;> try contradiction
  rename_i h
  cases method <;> simp [redirectedMethod,Submit.Method.text] at h ⊢ <;> simp_all

theorem force_get (method : String) : redirectedMethod method 303 = "GET" := by
  simp [redirectedMethod]

end Vnpm.Api.HttpReply
