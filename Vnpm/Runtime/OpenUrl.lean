import Vnpm.CLI.ScriptLog
import Vnpm.Runtime.Progress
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

end Vnpm.Runtime
