import Vnpm.CLI.ScriptLog
import Vnpm.Lifecycle.Shell
import Vnpm.Data.Uri

namespace Vnpm.Runtime

open Config CLI

def encodeURL (text : String) := Uri.escape text "\"%<>[\\]^`{|}"

def showURL (cfg : Layers) (url title : String) : Result :=
  if cfg.flag "json" then .output <| (Json.obj [("title", .str title), ("url", .str url)]).render "  "
  else .output (title ++ ":\n" ++ url)

/-- Browser programs receive one argument, with no evaluation of a shell command.
    Nonzero process diagnostics retain npm's shell-command representation. -/
def launchURL (cfg : Layers) (title program url : String) : IO Result := do
  let child ← match ← (IO.Process.output {cmd := program, args := #[url]}).toBaseIO with
    | .ok out => pure out
    | .error (.noFileOrDirectory ..) => return showURL cfg url title
    | .error e => return commandError cfg "" e.toString
  if child.exitCode == 0 then return {}
  if child.exitCode == 127 then return showURL cfg url title
  let detail := "sh -c " ++ program ++ " " ++ Lifecycle.quoteArg url
  let text := "command failed"
  let code := child.exitCode
  let body := Json.obj [("error", .obj [("code", .num code.toNat), ("summary", .str text),
    ("detail", .str detail)])]
  return { exitCode := code, stdout := if cfg.flag "json" then body.render "  " ++ "\n" else ""
           stderr := ScriptLog.line cfg "error" "code" (toString code) true ++
             ScriptLog.line cfg "error" "" text ++ ScriptLog.line cfg "error" "command" detail ++ exitLog cfg }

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

def openURL (cfg : Layers) (raw title : String) : IO Result :=
  routeURL cfg raw title (launchURL cfg title)

end Vnpm.Runtime
