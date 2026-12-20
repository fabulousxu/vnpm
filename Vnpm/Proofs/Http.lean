import Vnpm.Runtime.Http

namespace Vnpm.Registry.Http

theorem offline_no_send (mode : Mode) (present fresh : Bool) (h : mode.offline = true) :
    plan mode present fresh ≠ .send := by
  cases present <;> simp [plan, h]

theorem offline_miss {m : Type → Type} [Pure m] (mode : Mode) (url : String) (fresh : Bool)
    (send : Unit → m Outcome) (h : mode.offline = true) :
    dispatch mode url none fresh send = pure (.error (unavailable url)) := by
  simp [dispatch, plan, h]

theorem offline_hit {m : Type → Type} [Pure m] (mode : Mode) (url : String) (r : Response)
    (fresh : Bool) (send : Unit → m Outcome) (h : mode.offline = true) :
    dispatch mode url (some r) fresh send = pure (.ok r) := by
  simp [dispatch, plan, h]

theorem prefer_offline (mode : Mode) (fresh : Bool) (h : mode.preferOffline = true) :
    plan mode true fresh = .serve := by
  simp [plan, h]

theorem safe_config (req : Request) (out : String) (h : curlInput req = some out) :
    safeUrl req.url = true ∧ ∀ field ∈ req.headers, safeHeader field = true := by
  simp [curlInput, guard, Option.bind_eq_some_iff] at h
  simpa using h.1

theorem reject_control (s : String) (c : Char) (mem : c ∈ s.toList) (bad : c.toNat < 32) :
    safeValue s = false := by
  simp [safeValue]
  exact ⟨c, mem, by omega⟩

end Vnpm.Registry.Http

namespace Vnpm.Runtime.HttpClient

open Registry.Http

theorem client_offline_miss (cl : Client) (req : Request) (fresh : Bool)
    (offline : cl.cfg.flag "offline" = true) :
    cl.get req none fresh = pure (.error (unavailable req.url)) := by
  unfold Client.get
  apply offline_miss
  exact offline

theorem client_offline_hit (cl : Client) (req : Request) (hit : Response) (fresh : Bool)
    (offline : cl.cfg.flag "offline" = true) :
    cl.get req (some hit) fresh = pure (.ok hit) := by
  unfold Client.get
  apply offline_hit
  exact offline

end Vnpm.Runtime.HttpClient
