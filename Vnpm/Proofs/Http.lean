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

namespace Vnpm.Runtime.HttpClient.PackageRead

open Registry.Http

variable {req : Request} {proxy : Option String} {identity : Option (String × String)}
  {change : Option Registry.Submit.Change} {addr : String} {ms : Nat}

theorem direct_only (enabled : eligible req proxy identity change addr ms) :
    proxy = none ∧ identity = none ∧ change = none ∧ addr = "" ∧
    req.url.startsWith "http://" = true ∧ req.url.contains '?' = false := by
  simp only [eligible, Bool.and_eq_true, Option.isNone_iff_eq_none, Bool.not_eq_true',
    String.isEmpty_iff] at enabled
  grind

theorem checked_headers (enabled : eligible req proxy identity change addr ms) :
    safeUrl req.url = true ∧ ∀ h ∈ req.headers, safeHeader h = true ∧
      Registry.ResponseCache.sensitive h.1 = false := by
  simp only [eligible, Bool.and_eq_true, Bool.not_eq_true', List.any_eq_false, List.all_eq_true] at enabled
  exact ⟨enabled.1.2, fun h mem => ⟨enabled.2 h mem, Bool.eq_false_iff.mpr (enabled.1.1.2 h mem)⟩⟩

theorem process_input (enabled : eligible req proxy identity change addr ms) :
    ∃ config, curlInput req = some config := by
  obtain ⟨url, fields⟩ := checked_headers enabled
  have safe := List.all_eq_true.mpr (fun h mem => (fields h mem).1)
  simp [curlInput, url, safe, guard]

theorem timeout_preserved (enabled : eligible req proxy identity change addr ms) :
    ms.toUInt32.toNat = ms := by
  simp only [eligible, Bool.and_eq_true, decide_eq_true_eq] at enabled
  have bound : ms ≤ 2147483647 := by grind
  exact UInt32.toNat_ofNat_of_lt' (by change ms < 4294967296; omega)

theorem ordered_headers (r : Request) :
    (lines r).toList = r.headers.map (fun h => h.1 ++ ": " ++ h.2) := by
  simp [lines]

theorem response_iff (url diagnostic : String) (code : UInt32) (bytes : ByteArray) (r : Response) :
    decode url code bytes diagnostic = .ok r ↔ code = 0 ∧ parseResponse url bytes = some r := by
  cases parsed : parseResponse url bytes <;> by_cases h : code = 0 <;>
    simp [decode, h, parsed]

theorem no_partial_response (url diagnostic : String) (code : UInt32)
    (left right : ByteArray) (failed : code ≠ 0) :
    decode url code left diagnostic = decode url code right diagnostic := by
  simp [decode, failed]

end Vnpm.Runtime.HttpClient.PackageRead
