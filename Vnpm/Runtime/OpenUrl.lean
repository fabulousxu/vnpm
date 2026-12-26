import Vnpm.CLI.ScriptLog
import Vnpm.Runtime.Progress
import Vnpm.Runtime.Terminal
import Vnpm.Lifecycle.Shell
import Vnpm.Data.Uri

namespace Vnpm.Runtime

open Config CLI

def encodeURL (text : String) := Uri.escape text "\"%<>[\\]^`{|}"

def showURL (cfg : Layers) (url title : String) : Result :=
  if cfg.flag "json" then .output <| (Json.obj [("title", .str title), ("url", .str url)]).render "  "
  else .output (title ++ ":\n" ++ url)

/-- Nonzero process diagnostics retain npm's shell-command representation. -/
def viewerResult (cfg : Layers) (title program url : String) (code : UInt32) : Result := Id.run do
  if code == 0 then return {}
  if code == 127 then return showURL cfg url title
  let detail := "sh -c " ++ program ++ " " ++ Lifecycle.quoteArg url
  let text := "command failed"
  let body := Json.obj [("error", .obj [("code", .num code.toNat), ("summary", .str text),
    ("detail", .str detail)])]
  return { exitCode := code, stdout := if cfg.flag "json" then body.render "  " ++ "\n" else ""
           stderr := ScriptLog.line cfg "error" "code" (toString code) true ++
             ScriptLog.line cfg "error" "" text ++ ScriptLog.line cfg "error" "command" detail ++ exitLog cfg }

/-- The selected viewer receives one argument. No shell evaluation. -/
def launchURL (cfg : Layers) (title program url : String) : IO Result := do
  match ← (IO.Process.output {cmd := program, args := #[url]}).toBaseIO with
  | .ok child => return viewerResult cfg title program url child.exitCode
  | .error (.noFileOrDirectory ..) => return showURL cfg url title
  | .error e => return commandError cfg "" e.toString

def browserProgram (cfg : Layers) : Option String := do
  guard (cfg.get "browser" != some (.flag false))
  if let some (.project,.text _) := cfg.find "browser" then none else pure ()
  let browser := cfg.string "browser" "xdg-open"
  return if browser.isEmpty then "xdg-open" else browser

/-- A project cannot select a viewer executable. The optional viewer sees
    exactly the same encoded URL that would be shown with --no-browser. -/
def routeURL {m : Type → Type} [Monad m] (cfg : Layers) (raw title : String)
    (launch : String → String → m Result) : m Result := do
  let url := encodeURL raw
  let some program := browserProgram cfg | return showURL cfg url title
  if !(Config.url? url).any (fun u => u.startsWith "http://" || u.startsWith "https://") then
    return commandError cfg "" ("Invalid URL: " ++ url)
  launch program url

def openURL (cfg : Layers) (raw title : String) (terminal : Progress.Input := {}) : IO Result :=
  routeURL cfg raw title fun program url => terminal.during (launchURL cfg title program url)

namespace URLPrompt

structure Plan where
  viewer : Layers
  enabled : Bool
  banner : Option String
  pending : Json.Fields

/-- Unlike a direct open, a prompt must validate the original URL before
    producing output, even if no terminal or browser is available. Project
    settings cannot choose a program or override a user's opt-out. -/
def prepare (cfg : Layers) (url title : String) : Except String Plan :=
  if !(Config.url? url).any (fun u => u.startsWith "http://" || u.startsWith "https://") then
    .error ("Invalid URL: " ++ url)
  else
    let viewer := cfg.set .project {}
    let json := cfg.flag "json"
    .ok {
      viewer
      enabled := cfg.get "browser" != some (.flag false) && viewer.get "browser" != some (.flag false)
      banner := if json then none else some (title ++ ":\n" ++ url)
      pending := if json then [("title",.str title),("url",.str url)] else []
    }

def unavailable := "Browser unavailable. Please open the URL manually"

def cancelled (cfg : Layers) : Result :=
  {commandError cfg "" "canceled" with errorCode := "ECANCELED"}

/-- A completed background operation and a user interrupt are distinct
    from a submitted line. Only a submission may invoke the viewer. -/
def finish {m : Type → Type} [Monad m] (cfg : Layers) (raw : String) (action : Terminal.Answer)
    (launch : String → String → m Result) : m Result :=
  match action with
  | .line _ => routeURL cfg raw unavailable launch
  | .cancel => pure (cancelled cfg)
  | .done => pure {}
  | .eof => pure {exitCode := 1}

/-- After input, a successful fallback is written immediately in text
    mode. JSON output.buffer fields wait for the final command result. -/
def delivery (cfg : Layers) (text : String) : String × Json.Fields :=
  if cfg.flag "json" then
    match Json.parse text with
    | .ok (.obj fields) => ("", fields)
    | _ => (text, [])
  else (text, [])

end URLPrompt

end Vnpm.Runtime
