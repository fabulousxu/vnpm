import Vnpm.Registry.TwoFactor

namespace Vnpm.Registry.TwoFactor

open Config Package.Update

theorem interactive {args : List String} {json tab : Bool} {mode : Mode}
    (ok : parse args json tab = .ok mode) :
    json = false ∧ tab = false ∧ (args = [mode.text] ∨
      (mode = .writes ∧ (args = [] ∨ args = [""]))) := by
  unfold parse at ok
  cases json <;> cases tab <;> dsimp only at ok <;> split at ok <;> cases ok <;> simp [Mode.text]

theorem remove_iff (doc : Json) : plan none doc = .remove ↔
    truthy (doc.get "tfa") = true ∧ truthy ((doc.get "tfa").get "pending") = false := by
  simp [plan]

theorem unchanged_iff (doc : Json) (mode : Mode) :
    plan (some mode) doc = .unchanged mode ↔
      truthy ((doc.get "tfa").get "pending") = false ∧ (doc.get "tfa").text "mode" = mode.text := by
  simp [plan]

theorem reset_iff (doc : Json) (mode : Mode) :
    plan (some mode) doc = .enable mode true ↔ truthy ((doc.get "tfa").get "pending") = true := by
  cases h : truthy ((doc.get "tfa").get "pending") <;> simp [plan,h]
  split <;> simp

theorem private_account {cfg : Layers} {base : String} (ok : accountSelected cfg base = true) :
    ∃ u, Address.parse (Http.joinUrl base Profile.endpoint) = some u ∧
    Credentials.select cfg (Credentials.candidates cfg u) =
      Credentials.select (cfg.set .project {}) (Credentials.candidates (cfg.set .project {}) u) := by
  simpa [accountSelected,Option.any_eq_true] using ok

theorem same_identity {cfg : Layers} {base name password : String} {t : Login.Target}
    (ok : migration cfg base name password = some t) :
    t.base = base ∧ t.scope = "" ∧
    (Account.profile (cfg.set .project {}) base).method = .basic name password ∧
    ∃ u v, Address.parse (Http.joinUrl base Profile.endpoint) = some u ∧
      Address.parse (Http.joinUrl base Token.endpoint) = some v ∧
      let credential := some (t.key,"Basic " ++ Binary.base64 (name ++ ":" ++ password).toUTF8)
      Credentials.select cfg (Credentials.candidates cfg u) = credential ∧
      Credentials.select cfg (Credentials.candidates cfg v) = credential := by
  cases h : (Account.profile (cfg.set .project {}) base).method <;>
    simp [migration,h,guard,Option.bind_eq_some_iff] at ok
  obtain ⟨t',_,⟨baseEq,scope,_,_⟩,⟨rfl,rfl⟩,u,first,v,last,⟨a,b⟩,rfl⟩ := ok
  exact ⟨baseEq,scope,rfl,u,v,first,last,by simpa using a,by simpa using b⟩

theorem setup_uri {url key : String} (h : secret url = some key) :
    url.startsWith "otpauth://" = true ∧ printable url = true ∧ printable key = true := by
  simp [secret,guard,Option.bind_eq_some_iff] at h
  refine ⟨by simpa using h.1.1,h.1.2,?_⟩
  obtain ⟨_,rest⟩ := h
  split at rest <;> try contradiction
  simp [Option.bind_eq_some_iff] at rest
  obtain ⟨_,_,rest⟩ := rest
  split at rest <;> try contradiction
  simp [Option.bind_eq_some_iff] at rest
  obtain ⟨safe,rfl⟩ := rest
  exact safe

private theorem recovered {data : List Json} {values sensitive : List String}
    (ok : data.mapM (m := Option) (fun v => do
      let s ← v.string?
      guard (printable s && !sensitive.contains s)
      return s) = some values) :
    data = values.map Json.str ∧ ∀ s ∈ values, printable s = true ∧ s ∉ sensitive := by
  induction data generalizing values with
  | nil => simp at ok; simp [ok]
  | cons hd tail ih =>
    cases hd <;> simp [List.mapM_cons,Json.string?,guard,Option.bind_eq_some_iff] at ok
    simp [Json.string?,guard] at ih
    obtain ⟨v,⟨⟨valid,privateCode⟩,rfl⟩,vs,rest,rfl⟩ := ok
    obtain ⟨eq,all⟩ := ih rest
    simp [eq,valid,privateCode]
    exact all

theorem verified_codes {reply : Json} {values sensitive : List String}
    (ok : codes reply sensitive = some values) :
    reply.get "tfa" = .arr (values.map Json.str) ∧ values ≠ [] ∧
    (∀ s ∈ values, printable s = true ∧ s ∉ sensitive) := by
  unfold codes at ok
  split at ok <;> try contradiction
  rename_i data h
  cases data with
  | nil => contradiction
  | cons hd tail =>
    obtain ⟨eq,all⟩ := recovered (data := hd::tail) (sensitive := sensitive) ok
    exact ⟨h.trans (congrArg Json.arr eq),by rintro rfl; contradiction,all⟩

theorem final_body (code : String) :
    (finalize code).fields = [("tfa",.arr [.str code])] := rfl

theorem grants (p : String) :
    (exchange p).get "password" = .str p ∧ (exchange p).get "readonly" = .bool false ∧
    (exchange p).get "cidr_whitelist" = .arr [] := ⟨rfl,rfl,rfl⟩

variable {m : Type → Type} [Monad m]

theorem protected_mode (dry offline : Bool) (intent : Option Mode) (get : Unit → m Json)
    (step : Plan → m Unit) (h : dry || offline) :
    apply dry offline intent get step = pure () := by
  simp only [apply,h,ite_true]

theorem pending_first (mode : Mode) (password : String) (send : Json → Bool → m Json) :
    write mode true password send =
      (do discard (send (turnOff password) false); send (configure password mode) true) := by
  simp [write]

theorem normal [LawfulMonad m] (mode : Mode) (password : String) (send : Json → Bool → m Json) :
    write mode false password send = send (configure password mode) true := by
  simp [write]

end Vnpm.Registry.TwoFactor
