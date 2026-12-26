import Vnpm.CLI.Trace
import Vnpm.CLI.UpdateNotifier

namespace Vnpm.CLI.ExitHandler

open Config

/-- The notification is read exactly once, before the first output operation. -/
abbrev Pending := Task (Except IO.Error (Option String))

def start (lookup : IO (Option String)) : IO Pending :=
  IO.asTask lookup (prio := .dedicated)

def snapshot (job : Pending) : IO (Option String) := do
  unless (← IO.getTaskState job) matches .finished do return none
  return job.get.toOption.join.filter (!·.isEmpty)

/-- The embedding application owns both streams and the cache. No recording
    operation or background lookup is installed in a normal CLI invocation. -/
structure Sink where
  resume : IO Unit
  notice : String → IO Unit
  flushError : IO Unit
  flushOutput : IO Unit
  record : String → IO Unit
  verbose : String → String → IO Unit

def consume (message : Option String) (written drained : Bool) : Bool :=
  message.isSome && written && drained

/-- A handled command error can supply its own code. Otherwise preserve the
    process code (including zero), then use one iff there was an error. -/
def outcome (error : Option (Option UInt32)) (inherited : Option UInt32) : UInt32 :=
  (error.join <|> inherited).getD (if error.isSome then 1 else 0)

def finish (cfg : Layers) (job : Pending) (sink : Sink)
    (error : Option (Option UInt32)) (inherited : Option UInt32) : IO UInt32 := do
  let frozen ← snapshot job
  let written ← match frozen with
    | none => pure true
    | some text => do
      sink.resume
      if displayLevel cfg == "silent" then pure true
      else pure (← (sink.notice text).toBaseIO).isOk
  let drained ← sink.flushError.toBaseIO
  sink.flushOutput
  if consume frozen written drained.isOk then
    if let .error _ ← (sink.record (UpdateNotifier.marker cfg)).toBaseIO then
      sink.verbose "update-notifier" "could not record notification timestamp"
  return outcome error inherited

/-- Default code for an ordinary Error without an explicit code, as in
    lib/utils/error-message.js. The match is anchored and ASCII-only. -/
def inferred (message : String) : Option String := do
  let rest := message.dropPrefix "Error: "
  guard (rest.startsWith "E")
  let suffix := (rest.drop 1).takeWhile fun c => 'A' ≤ c && c ≤ 'Z'
  guard (!suffix.isEmpty)
  return "E" ++ suffix.toString

def field (error : Json) (key : String) : Json :=
  let value := error.get key
  if key == "code" && value == .null then
    ((inferred (error.text "message")).map Json.str).getD .null
  else value

def numeric : Json → Option Int
  | .num n => (toString n).toInt?
  | _ => none

def status (error : Json) : Int :=
  let code := (numeric (error.get "errno") <|> numeric (error.get "code")).getD 1
  if code == 0 then 1 else code

def value : Json → Option String
  | .str s => if s.isEmpty then none else some (redact s)
  | .num n => if n.mantissa == 0 then none else some (toString n)
  | _ => none

def entries (error : Json) (level : Trace.Level) (keys : List String) : List Trace.Event :=
  keys.filterMap fun key => do
    let arg := field error key
    return Trace.event level key (← value arg) (numeric arg).isSome

def logs (error : Json) : List Trace.Event :=
  entries error .verbose ["type","stack","statusCode","pkgid"] ++
  entries error .error ["code","syscall","file","path","dest","errno"] ++
  [Trace.event .error "" (redact (error.text "message"))]

def jsonFailure (error : Json) : Json :=
  let code := match field error "code" with
    | .str s => [("code", Json.str (redact s))]
    | .num n => [("code", Json.num n)]
    | _ => []
  .obj (code ++ [("summary",.str (redact (error.text "message")).trimAscii.toString),
    ("detail",.str "")])

/-- Flush buffered plain lines or object fields before an ordinary,
    unclassified command failure. A structured error replaces an older one. -/
def output (json : Bool) (buffer : List Json) (error : Json) : String :=
  if json then
    let data := Json.object (buffer.flatMap Json.fields)
    (data.set "error" (jsonFailure error)).render "  " ++ "\n"
  else String.join (buffer.map fun item => (item.string?.getD item.render) ++ "\n")

def failure (cfg : Layers) (buffer : List Json) (error : Json) : Result :=
  { stdout := output (cfg.flag "json") buffer error
    stderr := String.join ((logs error).map (Trace.terminal cfg)) ++ exitLog cfg
    exitCode := UInt32.ofInt (status error)
    errorCode := (value (field error "code")).getD "" }

end Vnpm.CLI.ExitHandler
