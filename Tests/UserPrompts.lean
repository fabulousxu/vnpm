import Lean.Data.Json
import Vnpm.Runtime.UserInput
import Vnpm.Runtime.OpenUrl

namespace Tests.UserPrompts

open Vnpm CLI Config Runtime

private abbrev Events := Array Lean.Json

private def viewer (input : Json) : Lean.Json := Id.run do
  let browser := match input.get "browser" with
    | .str s => Value.text s
    | .bool b => .flag b
    | _ => .null
  let cfg := ({} : Layers).set .cli (Validation.commandLayer
    {bindings := [("json",.flag (input.get "json" == .bool true)),("browser",browser)]})
  let url := input.text "url"
  let title := input.text "title"
  let showText (text : String) : StateM Events Unit := do
    unless text.isEmpty do modify (·.push (Lean.toJson ["output",text]))
  let launch (c : Layers) (label program address : String) : StateM Events Result := do
    let opt := if program == "xdg-open" then Lean.Json.null else .str program
    modify (·.push (.arr #[.str "open",.str address,opt]))
    match input.get "failure" with
    | .str message => return commandError c "" message
    | _ => return viewerResult c label program address (if input.get "missing" == .bool true then 127 else 0)
  let run : StateM Events Result := do
    if input.text "kind" == "direct" then return ← routeURL cfg url title (launch cfg title)
    match URLPrompt.prepare cfg url title with
    | .error msg => return commandError cfg "" msg
    | .ok plan =>
      if let some text := plan.banner then showText (text ++ "\n")
      unless plan.pending.isEmpty do showText ((Json.obj plan.pending).render "  " ++ "\n")
      if !plan.enabled || input.get "tty" == .bool false then return {}
      modify (·.push (Lean.toJson ["question",input.text "prompt"]))
      let event := match input.text "event" with
        | "SIGINT" => Terminal.Answer.cancel
        | "abort" => .done
        | _ => .line ""
      URLPrompt.finish plan.viewer url event (launch plan.viewer URLPrompt.unavailable)
  let (out,events) := run.run #[]
  let (_,events) := (showText out.stdout).run events
  return .arr #[.arr events, Lean.toJson out.exitCode.toNat, .str out.stderr]

private structure Recording where
  remaining : List Json
  events : Events := #[]

private abbrev Input := ExceptT String (StateM Recording)

/-- The upstream retry test supplies its own validator. Exercise the actual
    validator separately with the same reader, including the length boundary. -/
private def email (input : Json) : Lean.Json := Id.run do
  let read (msg : Option String) (prior : String) : Input String := do
    let state ← get
    let some answer := state.remaining.head? | throw "No answer"
    set ({remaining := state.remaining.drop 1,
          events := state.events.push (.arr #[.str "read",Lean.toJson msg,.str prior])} : Recording)
    return answer.string?.getD ""
  let warn (msg : String) : Input Unit :=
    modify fun s => {s with events := s.events.push (Lean.toJson ["warn",msg])}
  let validate := if input.get "mock" == .bool true then
      fun (s : String) => if s.startsWith "invalid" then some "invalid email" else none
    else UserInput.validateEmail
  let run := match input.get? "prompt" with
    | none => UserInput.email read warn (input.text "initial") (validate := validate)
    | some msg => UserInput.email read warn (input.text "initial") msg.string? validate
  let (answer,state) := run.run.run {remaining := (input.get "answers").items}
  match answer with
  | .ok value => return .arr #[.arr state.events,.str value,.null]
  | .error msg => return .arr #[.arr state.events,.null,.str msg]

def probe (raw : String) : Lean.Json := Id.run do
  let .ok input := Json.parse raw | return .null
  return if input.text "kind" == "email" then email input else viewer input

end Tests.UserPrompts
