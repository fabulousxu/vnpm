namespace Vnpm.CLI

def npmVersion := "12.2.3"

structure Result where
  stdout : String := ""
  stderr : String := ""
  exitCode : UInt32 := 0
  /-- Internal error identity is preserved even when silent or localized. -/
  errorCode : String := ""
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
