import Vnpm.Runtime.UserInput
import Vnpm.Proofs.PackageUrl

namespace Vnpm.Runtime.URLPrompt

open Config CLI

variable (cfg : Layers) (url title : String)

theorem prepare_iff :
    (∃ plan, prepare cfg url title = .ok plan) ↔
      ∃ parsed, Config.url? url = some parsed ∧
        (parsed.startsWith "http://" = true ∨ parsed.startsWith "https://" = true) := by
  suffices (∃ plan, prepare cfg url title = .ok plan) ↔
      (Config.url? url).any (fun u => u.startsWith "http://" || u.startsWith "https://") = true by
    rw [this]
    cases Config.url? url <;> simp
  unfold prepare
  split <;> simp_all

theorem prepared_viewer {plan : Plan} (ok : prepare cfg url title = .ok plan) :
    plan.viewer = cfg.set .project {} ∧
    (plan.enabled = true ↔ cfg.get "browser" ≠ some (.flag false) ∧
      plan.viewer.get "browser" ≠ some (.flag false)) := by
  unfold prepare at ok
  split at ok <;> simp at ok
  subst plan
  simp

theorem prepared_output {plan : Plan} (ok : prepare cfg url title = .ok plan) :
    (cfg.flag "json" = true ∧ plan.banner = none ∧
      plan.pending = [("title",.str title),("url",.str url)]) ∨
    (cfg.flag "json" = false ∧ plan.banner = some (title ++ ":\n" ++ url) ∧ plan.pending = []) := by
  unfold prepare at ok
  split at ok <;> simp at ok
  subst plan
  cases cfg.flag "json" <;> simp

theorem buffered_json {text : String} {fields : Json.Fields} (json : cfg.flag "json" = true)
    (obj : Json.parse text = .ok (.obj fields)) :
    delivery cfg text = ("",fields) := by
  simp [delivery,json,obj]

variable {m : Type → Type} [Monad m] (launch : String → String → m Result)

theorem interrupted :
    finish cfg url .cancel launch = pure {commandError cfg "" "canceled" with errorCode := "ECANCELED"} ∧
    finish cfg url .done launch = pure {} ∧
    finish cfg url .eof launch = pure {exitCode := 1} := by
  exact ⟨rfl,rfl,rfl⟩

theorem submitted (line : String) {program parsed : String}
    (enabled : browserProgram cfg = some program)
    (valid : Config.url? (encodeURL url) = some parsed)
    (protocol : parsed.startsWith "http://" = true ∨ parsed.startsWith "https://" = true) :
    finish cfg url (.line line) launch = launch program (encodeURL url) := by
  exact browser_argument cfg url unavailable launch enabled valid protocol

end Vnpm.Runtime.URLPrompt

namespace Vnpm.Runtime.UserInput

variable (validate : String → Option String) (prior answer : String)

theorem accept_iff (value : String) :
    decideAnswer validate prior answer = .accept value ↔
      let chosen := if answer.isEmpty then prior else answer
      chosen.isEmpty = false ∧ validate chosen = none ∧ JS.trim chosen = value := by
  unfold decideAnswer
  generalize (if answer.isEmpty then prior else answer) = chosen
  cases e : chosen.isEmpty <;> cases v : validate chosen <;> simp [e,v]

theorem warn_iff (next msg : String) :
    decideAnswer validate prior answer = .retry next (some msg) ↔
      let chosen := if answer.isEmpty then prior else answer
      chosen.isEmpty = false ∧ chosen = next ∧ validate chosen = some msg := by
  unfold decideAnswer
  generalize (if answer.isEmpty then prior else answer) = chosen
  cases e : chosen.isEmpty <;> cases v : validate chosen <;> simp [e,v]

theorem email_length {value : String} (accepted : validateEmail value = none) :
    Utf16.length value ≤ 254 := by
  by_cases h : Utf16.length value > 254
  · simp [validateEmail,h] at accepted
  · exact Nat.le_of_not_gt h

theorem email_accepted {prior answer value : String}
    (ok : decideAnswer validateEmail prior answer = .accept value) :
    let chosen := if answer.isEmpty then prior else answer
    chosen.isEmpty = false ∧ Utf16.length chosen ≤ 254 ∧ JS.trim chosen = value := by
  obtain ⟨nonempty,valid,trim⟩ := (accept_iff validateEmail prior answer value).mp ok
  exact ⟨nonempty,email_length valid,trim⟩

end Vnpm.Runtime.UserInput
