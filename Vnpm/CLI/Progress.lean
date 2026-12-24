import Vnpm.CLI.Diagnostics
import Vnpm.CLI.Display

namespace Vnpm.CLI.Progress

open Config

/-- Input end resets the frame counter. The first immediate frame
    after resuming is cleared before a write or when display closes. -/
def repaint (unicode : Bool) : String :=
  (if unicode then "⠙" else "\\") ++ "\x1b[1G\x1b[0K"

def afterWrites (mark text : String) : String :=
  String.intercalate ("\n" ++ mark) (text.splitOn "\n")

/-- stdout writes also suspend and resume progress on stderr. The final
    log location follows the JSON error, so keep its own write boundary. -/
def render (unicode : Bool) (messages stdout footer : String) : String :=
  let mark := repaint unicode
  let json := if stdout.isEmpty then "" else mark
  let body := if messages.endsWith footer then (messages.dropEnd footer.length).toString else messages
  let last := if messages.endsWith footer then footer else ""
  mark ++ afterWrites mark body ++ json ++ afterWrites mark last

/-- Keep terminal control out of user text and out of log records. Only
    the two fixed frame choices can be introduced after formatting. -/
def finish (cfg : Layers) (result : Result) : Result :=
  let stdout := Display.format result.stdout
  let text := Display.format result.stderr
  let stderr := if result.resumeProgress && cfg.showProgress then
      render ((cfg.get "unicode").any Value.truthy) text stdout (Display.format (exitLog cfg))
    else text
  {result with stdout, stderr, resumeProgress := false}

end Vnpm.CLI.Progress
