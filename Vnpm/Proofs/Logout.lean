import Vnpm.Registry.Logout
import Vnpm.Commands.Logout
import Vnpm.Proofs.Edit

namespace Vnpm.Registry.Logout

open Config Http

/-- At fixed configuration and registry, changing the credential supplied
    to revocation cannot change a byte of the terminal description. -/
theorem description_independent (cfg : Layers) (base first second : String) :
    LogoutCommand.clearing cfg base (.revoke first) =
      LogoutCommand.clearing cfg base (.revoke second) := by rfl

theorem hidden_registry (cfg : Layers) (action : Action) {base : String}
    (hidden : safeUrl base = false ∨ base.contains '#' = true ∨ CLI.Trace.sensitive base = true) :
    LogoutCommand.clearing cfg base action = LogoutCommand.clearing cfg "" action := by
  have empty : safeUrl "" = false := by decide
  rcases hidden with h | h | h <;> simp [LogoutCommand.clearing,h,empty]

theorem description_visible {cfg : Layers} {base : String} {action : Action}
    (shown : LogoutCommand.clearing cfg base action ≠ "") :
    cfg.flag "dry-run" = false ∧ (CLI.displayLevel cfg = "verbose" ∨ CLI.displayLevel cfg = "silly") := by
  by_cases preview : cfg.flag "dry-run" = true
  · simp [LogoutCommand.clearing,preview] at shown
  refine ⟨by simpa using preview, ?_⟩
  by_cases loud : CLI.displayLevel cfg = "verbose" ∨ CLI.displayLevel cfg = "silly"
  · exact loud
  simp only [not_or] at loud
  simp [LogoutCommand.clearing,CLI.Trace.terminal,CLI.Trace.visible,CLI.Trace.event,loud] at shown

theorem removed (doc : Ini.Document) {field : String} {fields : List String} (h : field ∈ fields) :
    (clear doc fields).entries.lookup field = none := Edit.remove_absent h _

theorem survivors (doc : Ini.Document) (fields : List String) (k : String) (v : Json) :
    (k,v) ∈ (clear doc fields).entries ↔ (k,v) ∈ doc.entries ∧ k ∉ fields := by
  simp [clear,Edit.remove]

theorem erase_credentials (doc : Ini.Document) (key scope : String) (main : Bool) :
    let result := clear doc (keys key scope main)
    result.entries.lookup (key ++ ":_authToken") = none ∧
    result.entries.lookup (key ++ ":_password") = none ∧
    result.entries.lookup (key ++ ":username") = none ∧
    result.entries.lookup (key ++ ":_auth") = none := by
  dsimp
  refine ⟨removed _ ?_,removed _ ?_,removed _ ?_,removed _ ?_⟩ <;> simp [keys,String.append_assoc]

theorem source_matches {cfg : Layers} {k : String} {loc : Edit.Location} (h : origin cfg k = some loc) :
    ∃ v, cfg.find k = some (loc.source,v) := by
  unfold origin at h
  cases hf : cfg.find k with
  | none => simp [hf] at h
  | some pair =>
    rcases pair with ⟨src,v⟩
    simp [hf] at h
    have eq : loc.source = src := by simpa using List.find?_some h
    exact ⟨v,by rw [eq]⟩

theorem credential_scope {cfg : Layers} {base key token : String}
    (h : authorized cfg base key token = true) :
    ∃ root target, Address.parse base = some root ∧
      Address.parse (joinUrl base (path token)) = some target ∧ Oidc.secure root = true ∧
      Submit.under root target = true ∧
      Credentials.select cfg (Credentials.keys target) = some (key,"Bearer " ++ token) := by
  simp only [authorized,Bool.and_eq_true,Option.any_eq_true,beq_iff_eq] at h
  obtain ⟨_,root,hr,⟨⟨ok,_⟩,_⟩,target,ht,scope,auth⟩ := h
  exact ⟨root,target,hr,ht,ok,scope,auth⟩

theorem reject_dot (cfg : Layers) (base key : String) :
    authorized cfg base key "." = false ∧ authorized cfg base key ".." = false := by
  simp [authorized]

theorem preview {m : Type → Type} [Monad m] (a : Action) (revoke : String → m Unit) (save : Unit → m Unit) :
    perform true a revoke save = pure () := by rfl

theorem basic_local {m : Type → Type} [Monad m] (revoke : String → m Unit) (save : Unit → m Unit) :
    perform false .localOnly revoke save = save () := by rfl

theorem revocation_order {m : Type → Type} [Monad m] {ε : Type} (token : String)
    (revoke : String → ExceptT ε m Unit) (save : Unit → ExceptT ε m Unit) :
    (perform false (.revoke token) revoke save).run =
      (do match ← (revoke token).run with
          | .ok _ => (save ()).run
          | .error e => pure (.error e)) := by
  simp [perform,ExceptT.run_bind]
  congr 1
  funext result
  cases result <;> rfl

theorem failure {ε : Type} (error : ε) (token : String) (revoke : String → Except ε Unit)
    (save : Unit → Except ε Unit) (fail : revoke token = .error error) :
    perform false (.revoke token) revoke save = .error error := by
  simp [perform,fail]
  rfl

theorem success {ε : Type} (token : String) (revoke : String → Except ε Unit)
    (save : Unit → Except ε Unit) (ok : revoke token = .ok ()) :
    perform false (.revoke token) revoke save = save () := by
  simp [perform,ok]
  rfl

end Vnpm.Registry.Logout
