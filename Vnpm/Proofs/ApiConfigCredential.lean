import Vnpm.Api.ConfigCredential

namespace Vnpm.Api.ConfigCredential

open Action

theorem token_first (p : Presence) (token : p.token = true) :
    update p = [set "_authToken" "token",remove "_password",remove "username"] := by
  simp [update,token]

theorem user_pair (p : Presence) (token : p.token = false) (user : p.username = true)
    (password : p.password = true) :
    update p = [remove "_authToken",set "username" "username",set "_password" "password"] := by
  simp [update,token,user,password]

theorem partial_pair_fails (p : Presence) (absent : p.token = false)
    (incomplete : p.username ≠ p.password) :
    ∃ msg, update p = [fail msg] := by
  cases u : p.username <;> cases pw : p.password <;> simp_all [update]

theorem empty_rejected (p : Presence) (token : p.token = false) (user : p.username = false)
    (password : p.password = false) (missing : p.cert = false ∨ p.key = false) :
    changes p = [remove "always-auth",fail "No credentials to set."] := by
  rcases missing with h|h <;> simp [changes,update,tls,token,user,password,h]

theorem cert_pair (p : Presence) :
    set "certfile" "certfile" ∈ changes p ↔ p.cert = true ∧ p.key = true := by
  rcases p with ⟨a,b,c,d,e⟩
  cases a <;> cases b <;> cases c <;> cases d <;> cases e <;> decide

theorem key_pair (p : Presence) :
    set "keyfile" "keyfile" ∈ changes p ↔ set "certfile" "certfile" ∈ changes p := by
  rcases p with ⟨a,b,c,d,e⟩
  cases a <;> cases b <;> cases c <;> cases d <;> cases e <;> decide

theorem keeps_email (p : Presence) :
    remove "email" ∉ changes p := by
  rcases p with ⟨a,b,c,d,e⟩
  cases a <;> cases b <;> cases c <;> cases d <;> cases e <;> decide

theorem clear_scope (same : Bool) (k : String) :
    (false,k) ∈ clear same ↔ same = true ∧ k ∈ unscoped := by
  cases same <;> simp [clear]

theorem clear_bound (same : Bool) (k : String) :
    (true,k) ∈ clear same ↔ k ∈ boundKeys := by
  cases same <;> simp [clear]

theorem first_available (present : String → Bool) (has : present "_authToken" = true) :
    alternatives.find? (fun entry => entry.2.all present) = some ("token",["_authToken"]) := by
  simp [alternatives,has]

end Vnpm.Api.ConfigCredential
