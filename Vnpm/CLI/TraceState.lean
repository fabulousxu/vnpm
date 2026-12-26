import Vnpm.CLI.Trace
import Vnpm.Data.Inspect

namespace Vnpm.CLI.Trace

/-- File rotation is separate from logs-max, which controls retention
    across invocations. Counts refer to events, not rendered lines. -/
structure LogPolicy where
  perFile : Nat := 50000
  maxFiles : Nat := 5
  timing : Bool := false
  deriving Repr, BEq

namespace LogPolicy

inductive Action where
  | ignore | write | rotate | close
  deriving Repr, BEq

/-- Loading a stream flushes buffered items into the first file without
    rotating it. The next live event can immediately fill the file. -/
def action (policy : LogPolicy) (level : String) (files written : Nat) (buffered : Bool) : Action :=
  if level == "pause" || level == "resume" || (level == "timing" && !policy.timing) then .ignore
  else if buffered || written + 1 < policy.perFile then .write
  else if files < policy.maxFiles then .rotate
  else .close

def filename (policy : LogPolicy) (id : String) (file : Nat) : String :=
  let digits := toString file
  let pad := String.ofList (List.replicate ((toString policy.maxFiles).length - digits.length) '0')
  id ++ "-debug-" ++ pad ++ digits ++ ".log"

end LogPolicy

/-- Native equivalents of the separate arguments to a log event. Stack
    frames come from the caller, while an absent stack has a short form. -/
inductive LogArgument where
  | value (v : Json)
  | error (message : String) (frames : Option (List String))

def LogArgument.text : LogArgument → String
  | .value (.str s) => s
  | .value v => Inspect.value (some v) false 2
  | .error msg none => "[Error: " ++ msg ++ "]"
  | .error msg (some frames) => String.intercalate "\n" (("Error: " ++ msg) :: frames)

def logEvent (level : Level) (key : String) (args : List LogArgument) : Event :=
  event level key (Config.redact (String.intercalate " " (args.map LogArgument.text)))

/-- Running process timers keyed in insertion order. As in proc-log,
    a second start for a live key replaces its start time in place. -/
structure Clock where
  origin : Nat
  running : List (String × Nat) := []
  listening : Bool := true
  deriving Repr, BEq

namespace Clock

def start (s : Clock) (key : String) (now : Nat) : Clock :=
  if !s.listening then s
  else if (s.running.lookup key).isSome then
    {s with running := s.running.map fun p => if p.1 == key then (key, now) else p}
  else {s with running := s.running ++ [(key, now)]}

def init (origin : Nat) : Clock := start {origin} "npm" origin

def off (s : Clock) : Clock := {s with listening := false}

def stop (s : Clock) (key : String) (now : Nat) : Clock × Option Event :=
  if !s.listening then (s, none)
  else match s.running.lookup key with
    | none => (s, some (event .silly "timing" ("Tried to end timer that doesn't exist: " ++ key)))
    | some opened =>
      ({s with running := s.running.filter (·.1 != key)}, some (timed key opened now))

/-- The upstream second coordinate is the completed npm duration minus
    the original epoch, not the wall-clock end minus the start. Keep the
    signed subtraction, even when this yields a negative coordinate. -/
def pending (s : Clock) (duration : Nat) : Json.Fields :=
  s.running.map fun (key, time) =>
    (key, .arr [.num (Int.ofNat time - Int.ofNat s.origin), .num (Int.ofNat duration - Int.ofNat s.origin)])

def unfinished (s : Clock) : List Event :=
  s.running.map fun (key, time) =>
    logEvent .silly "unfinished npm timer" [.value (.str key), .value (.num time)]

end Clock

end Vnpm.CLI.Trace
