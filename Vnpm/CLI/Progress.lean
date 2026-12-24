import Vnpm.CLI.Diagnostics
import Vnpm.CLI.Display
import Vnpm.CLI.Spinner

namespace Vnpm.CLI.Progress

open Config

/-- Input end resets the frame counter. The first immediate frame
    after resuming is cleared before a write or when display closes. -/
def repaint (unicode : Bool) : String :=
  let r := Spinner.step unicode 0 .paused .resume
  r.after ++ (Spinner.step unicode 0 r.state .close).before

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

/-- Keep each terminating newline with its log record. A final empty
    part is the end of the previous record, not another stream write. -/
def records : List (List Char) → List String
  | [] | [[]] => []
  | [last] => [String.ofList last]
  | line :: next :: rest => String.ofList (line ++ ['\n']) :: records (next :: rest)

def messages (text : String) : List String := records (text.toList.splitOn '\n')

structure Writes where
  before : List String
  stdout : String
  after : List String
  code : UInt32

/-- A CLI result stores the diagnostic footer alongside the other errors,
    but npm flushes its buffered JSON before printing the log location. -/
def writes (cfg : Layers) (r : Result) : Writes :=
  let logs := messages r.stderr
  let footer := Display.format (exitLog cfg)
  let cut := if !footer.isEmpty && r.stderr.endsWith footer then
      logs.length - (messages footer).length
    else logs.length
  ⟨logs.take cut,r.stdout,logs.drop cut,r.exitCode⟩

def emit (cfg : Layers) (result : Result) : IO UInt32 := do
  let formatted := finish cfg result
  -- A resumed editor already carries its own control sequence boundaries.
  if result.resumeProgress || !cfg.showProgress then return ← formatted.emit
  let plan := writes cfg formatted
  let err ← IO.getStderr
  for line in plan.before do err.putStr line
  if !plan.stdout.isEmpty then (← IO.getStdout).putStr plan.stdout
  for line in plan.after do err.putStr line
  return plan.code

end Vnpm.CLI.Progress
