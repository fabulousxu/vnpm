namespace Vnpm.CLI

def npmVersion := "12.2.3"

structure Result where
  stdout : String := ""
  stderr : String := ""
  exitCode : UInt32 := 0
  /-- Internal error identity is preserved even when silent or localized. -/
  errorCode : String := ""
  /-- Retain command usage also for silent diagnostics, without capturing child streams. -/
  errorUsage : Option String := none
  /-- Typed diagnostic records for the debug log, without terminal color sequences. -/
  errorDetails : List (String × String) := []
  /-- Closed-domain config assignments reached before validation stopped. -/
  configEdits : List (String × String) := []
  /-- Number of initial stderr characters emitted by the command before
      its timer closes. Error and exit diagnostics follow the timer. -/
  beforeTiming : Nat := 0
  /-- An interactive child has released the display. -/
  resumeProgress : Bool := false
  deriving BEq, Repr

def Result.output (s : String) : Result := { stdout := s ++ "\n" }

def Result.failure (s : String) : Result := { stderr := s ++ "\n", exitCode := 1 }

def Result.configError (message : String) : Result :=
  .failure s!"Exit prior to config file resolving\ncause\n{message}"

def Result.emit (r : Result) : IO UInt32 := do
  if !r.stderr.isEmpty then (← IO.getStderr).putStr r.stderr
  if !r.stdout.isEmpty then (← IO.getStdout).putStr r.stdout
  return r.exitCode

end Vnpm.CLI
