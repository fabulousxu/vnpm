import Vnpm.Commands.Install
import Vnpm.CLI.TraceError

namespace Vnpm.PatchCommand

open CLI Config Vnpm.Runtime

/-- Keep the original rejection out of diagnostic text. Silent mode and
    failure to roll back the installation must not suppress patch recovery. -/
structure Reification where
  result : Result
  rollbackCause : Option Result := none

def Reification.refused (r : Reification) (policy : Lifecycle.Implicit.Snapshot) : Bool :=
  policy.reject r.result ||
    (r.result.errorCode == "EREIFYROLLBACK" && r.rollbackCause.any policy.reject)

def rollbackFailure (cfg : Layers) (cause : Result) (report : String) : Reification :=
  let error := commandError cfg "EREIFYROLLBACK" report
  ⟨{error with errorDetails := [("cause", cause.errorCode)]}, some cause⟩

def observeReify (cfg : Layers)
    (run : (Result → String → BaseIO Unit) → IO Result) : IO Reification := do
  let failure ← IO.mkRef none
  let result ← run (fun cause report => failure.set (some (cause, report)))
  match ← failure.get with
  | none => return {result}
  | some (cause, report) => return rollbackFailure cfg cause report

def fileCode (error : IO.Error) : String :=
  ((Trace.fileIssue? error).map (·.code)).getD "EPATCHUNSAFE"

def fileReason : IO.Error → String
  | .permissionDenied _ _ reason => reason
  | error => error.toString

def inspectPatch (cfg : Layers) (read : IO (Option String)) : IO (Except Result (Option String)) := do
  return (← read.toBaseIO).mapError fun error => commandError cfg (fileCode error) (fileReason error)

structure RestoreFailure where
  path : String
  cause : IO.Error

def restoreResult (cfg : Layers) (original : Result) (failures : List RestoreFailure) : Result :=
  if failures.isEmpty then original else
    let lines := failures.map fun f => "  Unable to restore " ++ f.path ++ ": " ++ fileReason f.cause
    let message := String.intercalate "\n" (["Failed to roll back patch changes:"] ++ lines ++
      ["Restore these files manually, for example from version control."])
    let details := failures.map fun f => ("restore " ++ f.path, fileCode f.cause)
    {commandError cfg "EPATCHROLLBACK" message with errorDetails := ("cause", original.errorCode) :: details}

/-- Each file uses the same guarded inverse and transaction as an ordinary
    restoration. Collect all failures so a failed patch removal does not
    prevent restoring the manifest or hide another error. -/
def recoverChange (cfg : Layers) (root : System.FilePath) (policy : Lifecycle.Implicit.Snapshot)
    (writes : List Transaction.Write) (out : Reification)
    (restore : Transaction.Write → IO Unit) : IO Result := do
  unless out.refused policy do return out.result
  let mut failures := #[]
  for write in writes do
    if let .error err ← (restore write).toBaseIO then
      failures := failures.push (RestoreFailure.mk (root / write.rel).toString err)
  return restoreResult cfg out.result failures.toList

end Vnpm.PatchCommand
