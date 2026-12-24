namespace Vnpm.CLI.Spinner

/-- Milliseconds on the display's monotonic clock. Only the first
    timeout is delayed. Returning from a child starts a fresh interval. -/
def delay := 200

def period (unicode : Bool) := if unicode then 80 else 130

def frames (unicode : Bool) : List String :=
  if unicode then ["⠋","⠙","⠹","⠸","⠼","⠴","⠦","⠧","⠇","⠏"]
  else ["-","\\","|","/"]

def clear := "\x1b[1G\x1b[0K"

inductive State where
  | waiting (deadline : Nat)
  | active (index last deadline : Nat)
  | paused
  | closed
  deriving BEq, Repr

def start (enabled : Bool) (now : Nat) : State :=
  if enabled then .waiting (now + delay) else .closed

def State.next : State → Option Nat
  | .waiting t | .active _ _ t => some t
  | .paused | .closed => none

def State.erase : State → String
  | .active .. => clear
  | _ => ""

inductive Event where
  | tick | write | pause | resume | close
  deriving BEq, Repr

/-- Place a stream write between the two fragments. Timer and input
    events have no payload. Both fragments go to stderr. -/
structure Step where
  state : State
  before : String := ""
  after : String := ""
  deriving BEq, Repr

def draw (unicode : Bool) (now index last : Nat) (advance : Bool) (before : String) : Step :=
  let chars := frames unicode
  let n := (index + if advance then 1 else 0) % chars.length
  {state := .active n (if advance then now else last) (now + period unicode),
   before, after := chars[n]?.getD ""}

def first (unicode : Bool) (now : Nat) : Step := draw unicode now 0 0 true ""

/-- A timer fires at most once per callback, even if the process was
    descheduled. Writes refresh the deadline, but only advance the frame
    if a full period has elapsed since the last advance. -/
def step (unicode : Bool) (now : Nat) (s : State) (event : Event) : Step :=
  match event, s with
  | .close, _ => ⟨.closed,s.erase,""⟩
  | _, .closed => ⟨.closed,"",""⟩
  | .pause, _ => ⟨.paused,s.erase,""⟩
  | .resume, .paused => first unicode now
  | .tick, .waiting t => if t ≤ now then first unicode now else ⟨s,"",""⟩
  | .tick, .active n _ t =>
    if t ≤ now then draw unicode now n 0 true clear else ⟨s,"",""⟩
  | .write, .active n last _ => draw unicode now n last (last + period unicode ≤ now) clear
  | _, _ => ⟨s,"",""⟩

end Vnpm.CLI.Spinner
