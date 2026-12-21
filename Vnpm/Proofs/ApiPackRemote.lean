import Vnpm.Api.PackRemote
import Vnpm.Proofs.ApiTransport
import Vnpm.Proofs.ApiWire

namespace Vnpm.Api.PackRemote

open Registry Address Transport

theorem direct_origin (target : URL) :
    (access none target).inheritOptions = true ∧
    sameOrigin (access none target).scope target = true ∧
    (access none target).scope.path = "/" := by
  simp [access,sameOrigin]

theorem registry_only (base target : URL) :
    (access (some base) target).inheritOptions = true ↔
      Submit.under base target = true := by
  simp only [access]
  split <;> simp_all

theorem inherit_scope (base target : URL)
    (h : (access (some base) target).inheritOptions = true) :
    (access (some base) target).scope = base ∧ sameOrigin base target = true := by
  have approved := (registry_only ..).mp h
  exact ⟨by simp [access,approved], (Bool.and_eq_true_iff.mp approved).1⟩

theorem strip_names (base target : URL) (data : Json)
    (no : Submit.under base target = false) :
    let input := requestData (access (some base) target) target data
    input.get "force" = .bool false ∧ input.get "fields" = .arr [] := by
  simp only [access,no,Bool.false_eq_true,ite_false]
  exact ⟨rfl,rfl⟩

theorem url_beq (a b : URL) (h : (a == b) = true) : a = b := by
  cases a
  cases b
  simp [BEq.beq,instBEqURL.beq] at h
  simp_all

theorem prepared (r : Access) (dest : URL) (data reply : Json) (ok : transport r dest data = .ok reply) :
    ∃ p, Transport.prepare (requestData r dest data) = .ok p ∧ p.target = dest ∧
      p.method = "GET" ∧ (r.inheritOptions = false → p.identity = none) ∧
      reply = .arr [.bool r.inheritOptions, requestData r dest data,
        p.json.set "permit" (.bool (permit p.mode p.method (populated (requestData r dest data) "cache")))] := by
  simp only [transport,bound_success] at ok
  obtain ⟨p,h,rest⟩ := ok
  split at rest
  · contradiction
  · rename_i safe
    simp at safe
    refine ⟨p,h,url_beq _ _ (by simpa [bne] using safe.1.1),safe.1.2,safe.2,?_⟩
    cases rest
    rfl

theorem anonymous (base dest : URL) (data reply : Json)
    (no : Submit.under base dest = false)
    (ok : transport (access (some base) dest) dest data = .ok reply) :
    ∃ p, Transport.prepare (requestData (access (some base) dest) dest data) = .ok p ∧
      p.target = dest ∧ p.method = "GET" ∧ p.identity = none ∧
      sameOrigin p.base dest = true := by
  obtain ⟨p,used,eq,get,anon,_⟩ := prepared _ _ _ _ ok
  have origin := (prepared_target _ _ used).2
  exact ⟨p,used,eq,get,anon (by simp [access,no]),eq ▸ origin⟩

theorem selected (raw fallback : String) (alg : Integrity.Algorithm)
    (ok : algorithm (some raw) fallback = .ok alg) :
    Integrity.strongest (Integrity.parse raw) = some alg := Api.Archive.selected ok

theorem no_claim (fallback : String) (alg : Integrity.Algorithm)
    (ok : algorithm none fallback = .ok alg) :
    alg ∈ Integrity.algorithms ∧ alg.label = fallback := by
  simp only [algorithm,PackDigest.algorithm] at ok
  split at ok
  · rename_i h
    cases ok
    exact ⟨List.mem_of_find?_eq_some h,by simpa using List.find?_some h⟩
  · contradiction

theorem destination (url origin name label : String) (sri : Option String) :
    let t := target url origin name label sri
    t.request.url = url ∧ t.origin = origin ∧ t.cacheTarball = false ∧
      t.request.packageId = (if name.isEmpty then "" else name ++ "@") ++ origin := by
  exact ⟨rfl,rfl,rfl,rfl⟩

theorem header_claim (url origin name label raw : String) (sri : Option String) :
    ("pacote-integrity",raw) ∈ (target url origin name label sri).request.headers ↔ sri = some raw := by
  cases sri <;> simp [target,Download.Target.request] <;> exact eq_comm

end Vnpm.Api.PackRemote
