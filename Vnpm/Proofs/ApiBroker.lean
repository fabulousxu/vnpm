import Vnpm.Api.Broker

namespace Vnpm.Api.Broker

open Registry Http Address

theorem anonymous (base target : URL) : authority true base target = none := by
  simp [authority]

theorem confined {a : Bool} {base target : URL} {s : String}
    (yes : authority a base target = some s) :
    a = false ∧ base.query = "" ∧ base.format = s ∧
      Submit.under base target = true ∧ sameOrigin base target = true := by
  unfold authority at yes
  split at yes
  · rename_i h
    simp at h
    exact ⟨h.1.1,h.1.2,Option.some.inj yes,h.2,(Bool.and_eq_true_iff.mp h.2).1⟩
  · contradiction

theorem sent {id : Nat} {base : String} {req : Http.Request} {a : Bool} {t : Ticket}
    (ok : ticket id base req a = .ok t) :
    t.id = id ∧ t.url = req.url ∧ t.headers = req.headers ∧ req.headers.all readable = true ∧
      ∃ scope target, Address.parse base = some scope ∧ Address.parse req.url = some target ∧
        scope.format = base ∧ target.format = req.url ∧ t.scope = authority a scope target := by
  unfold ticket at ok
  split at ok
  · rename_i scope one
    split at ok
    · rename_i target two
      split at ok
      · contradiction
      · rename_i h
        cases ok
        simp at h
        exact ⟨rfl,rfl,rfl,by simpa using h.2,scope,target,one,two,h.1.2,h.1.1,rfl⟩
    · contradiction
  · contradiction

theorem headers_checked {id : Nat} {base : String} {req : Http.Request} {a : Bool} {t : Ticket}
    (ok : ticket id base req a = .ok t) {line : String × String} (has : line ∈ t.headers) :
    safeHeader line = true ∧ ResponseCache.sensitive line.1 = false := by
  obtain ⟨_,_,eq,safe,_⟩ := sent ok
  rw [eq] at has
  have h := List.all_eq_true.mp safe line has
  simp only [readable,Bool.and_eq_true,Bool.not_eq_true'] at h
  exact ⟨h.1.2,h.2⟩

theorem private_read {id : Nat} {base : String} {req : Http.Request} {t : Ticket}
    (ok : ticket id base req true = .ok t) : t.scope = none := by
  obtain ⟨_,_,_,_,s,d,_,_,_,_,h⟩ := sent ok
  exact h.trans (anonymous s d)

theorem accepted {id : Nat} {r : Receipt} {bytes : ByteArray} {out : Response}
    (ok : deliver id r bytes = .ok out) :
    r.id = toString id ∧ canonical out.url = true ∧ 200 ≤ out.status ∧
    out.status < 600 ∧ safeValue out.reason = true ∧ out.headers.all safeHeader = true ∧
    out.body = bytes ∧ out.cached = false := by
  unfold deliver at ok
  split at ok
  · rename_i h
    cases ok
    simp [Receipt.valid] at h
    grind
  · contradiction

theorem stale {id : Nat} {r : Receipt} (bad : r.id ≠ toString id) (bytes : ByteArray) :
    deliver id r bytes = .error malformed := by
  unfold deliver
  split
  · rename_i h
    simp only [Receipt.valid,Bool.and_eq_true,beq_iff_eq] at h
    exact (bad h.1.1.1.1.1).elim
  · rfl

theorem invalid_code {id : Nat} {r : Receipt} (bad : r.status < 200 ∨ 600 ≤ r.status)
    (bytes : ByteArray) : deliver id r bytes = .error malformed := by
  have h : r.valid id = false := by
    simp [Receipt.valid]
    omega
  simp [deliver,h]

theorem errors_not_responses (id : Nat) (seq code msg : String) (bytes : ByteArray) :
    (reply id "failure" (.arr [.str seq,.str code,.str msg]) bytes).isOk = false := by
  simp only [reply]
  split <;> rfl

theorem recognized_kind {kind label url pkg name : String}
    (accepted : source? kind label url pkg = some name) :
    kind = "packument" ∨ kind = "tarball" := by
  unfold source? at accepted
  split at accepted <;> simp_all

theorem scoped_name {req : Http.Request} {s : String} (selected : scope req = some s) :
    ∃ kind label name, req.headers.lookup "pacote-req-type" = some kind ∧
      req.headers.lookup "pacote-pkg-id" = some label ∧
      source? kind label req.url req.packageId = some name ∧
      Package.Name.validOld name = true ∧ Package.Name.scope? name = some s := by
  simp [scope,Option.bind_eq_some_iff,guard] at selected
  grind

end Vnpm.Api.Broker
