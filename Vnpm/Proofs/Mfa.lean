import Vnpm.Runtime.Mfa

namespace Vnpm.Registry.Mfa

open Config Http

theorem valid_code {raw code : String} (ok : clean raw = some code) :
    (code ≠ "" ∧ code.toList.all Char.isDigit = true ∧ code = raw.replace " " "") ∨
    (code.length = 64 ∧ code.toList.all Uuid.hex = true ∧ code = raw) := by
  unfold clean at ok
  dsimp only at ok
  split at ok
  · rename_i numeric
    cases ok
    simp at numeric
    exact .inl ⟨numeric.1,by simpa using numeric.2,rfl⟩
  · split at ok
    · rename_i backup
      cases ok
      simp at backup
      exact .inr ⟨backup.1,by simpa using backup.2,rfl⟩
    · contradiction

theorem ephemeral (cfg : Layers) (code : String) :
    (grant cfg code).string "otp" = code ∧
    ∀ src, src ≠ .cli → (grant cfg code).atSource src = cfg.atSource src := by
  refine ⟨?_,?_⟩
  · simp [grant,Layers.string,Layers.get,Layers.find,priority,Layers.selectFrom,Layers.read,Layers.set]
  · intro src hs
    simp [grant,Layers.set,hs]

theorem other_keys (cfg : Layers) (code key : String) (other : key ≠ "otp") :
    ∀ src, (grant cfg code).read src key = cfg.read src key := by
  intro src
  by_cases h : src = .cli
  · subst src
    simp [grant,Layers.set,Layers.read,List.lookup_cons,beq_eq_false_iff_ne.mpr other]
  · simp [Layers.read,(ephemeral cfg code).2 src h]

theorem unauthorized {r : Response} (asked : challenge r = true) : r.status = 401 := by
  by_cases h : r.status = 401
  · exact h
  simp [challenge,h] at asked

theorem trusted_origin {cfg : Layers} {target : Address.URL} (h : trusted cfg target = true) :
    ∃ src ∈ priority, src ≠ .project ∧
      ∃ kv ∈ (cfg.atSource src).bindings, ∃ base, Address.parse kv.2.render = some base ∧
        Address.sameOrigin base target = true ∧ Submit.under base target = true := by
  obtain ⟨base,member,under⟩ := List.any_eq_true.mp h
  simp [roots,List.mem_filterMap,guard,Option.bind_eq_some_iff] at member
  obtain ⟨src,mem,k,v,hkv,ns,_,_,parsed⟩ := member
  exact ⟨src,mem,by intro h; subst src; contradiction,(k,v),hkv,base,parsed,(Bool.and_eq_true_iff.mp under).1,under⟩

theorem bound {cfg : Layers} {tty : Bool} {req : Request} {r : Response}
    (ok : eligible cfg tty req r = true) :
    tty = true ∧ cfg.flag "offline" = false ∧ cfg.flag "dry-run" = false ∧
    r.status = 401 ∧ r.url = req.url ∧ ∃ u, Address.parse req.url = some u ∧
      Oidc.secure u = true ∧ trusted cfg u = true := by
  simp only [eligible,Bool.and_eq_true,Bool.not_eq_true',beq_iff_eq,Option.any_eq_true] at ok
  obtain ⟨⟨⟨⟨⟨t,online⟩,live⟩,auth⟩,url⟩,u,parsed,safe⟩ := ok
  exact ⟨t,online,live,unauthorized auth,url,u,parsed,safe⟩

/-- A transport failure supplies no challenge. The same failure object
    propagates even in an interactive terminal, without either callback. -/
theorem failure_unchanged {m : Type → Type} [Monad m] (cfg : Layers) (tty : Bool)
    (req : Request) (failure : Failure) (ask : Response → m (Option String)) (send : Layers → m Outcome) :
    let out : Outcome := .error failure
    retry cfg tty req out out.toOption ask send = pure (.error failure) := by
  rfl

theorem no_retry {m : Type → Type} [Monad m] {α : Type} (cfg : Layers) (tty : Bool)
    (req : Request) (first : α) (r : Response) (ask : Response → m (Option String)) (send : Layers → m α)
    (h : tty = false ∨ cfg.flag "offline" = true ∨ cfg.flag "dry-run" = true ∨
      r.status ≠ 401 ∨ r.url ≠ req.url) :
    retry cfg tty req first (some r) ask send = pure first := by
  have denied : eligible cfg tty req r = false := by
    cases e : eligible cfg tty req r with
    | false => rfl
    | true =>
      obtain ⟨t,online,live,status,url,_⟩ := bound e
      simp [t,online,live,status,url] at h
  simp [retry,denied]

theorem once {m : Type → Type} [Monad m] [LawfulMonad m] {α : Type} (cfg : Layers) (tty : Bool)
    (req : Request) (first : α) (r : Response) (code : String) (send : Layers → m α)
    (allowed : eligible cfg tty req r = true) (safe : Oidc.usable code = true) :
    retry cfg tty req first (some r) (fun _ => pure (some code)) send = send (grant cfg code) := by
  simp [retry,allowed,safe]

theorem unsafe_code {m : Type → Type} [Monad m] [LawfulMonad m] {α : Type} (cfg : Layers) (tty : Bool)
    (req : Request) (first : α) (r : Response) (code : String) (send : Layers → m α)
    (bad : Oidc.usable code = false) :
    retry cfg tty req first (some r) (fun _ => pure (some code)) send = pure first := by
  cases h : eligible cfg tty req r <;> simp [retry,h,bad]

end Vnpm.Registry.Mfa

namespace Vnpm.Runtime.Terminal

theorem secret_echo (input : ByteArray) : (echo true input).size = 0 := rfl

end Vnpm.Runtime.Terminal

namespace Vnpm.Runtime.Terminal

theorem unknown_status (n : UInt32) (large : n.toNat ≥ 258) : event n = .failure := by
  simp only [event, Bool.or_eq_true, beq_iff_eq]
  split
  · omega
  split
  · omega
  rw [ite_eq_left (by omega)]

theorem appended_byte (n : UInt32) (b : UInt8) :
    event n = .append b ↔ 32 ≤ n.toNat ∧ n.toNat < 256 ∧ n.toNat ≠ 127 ∧ b.toNat = n.toNat := by
  simp only [event, Bool.or_eq_true, beq_iff_eq]
  repeat' split
  all_goals simp_all <;> try omega
  rw [← UInt8.toNat_inj, UInt32.toNat_toUInt8, Nat.mod_eq_of_lt (by omega)]
  omega

end Vnpm.Runtime.Terminal
