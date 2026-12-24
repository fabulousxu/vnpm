import Vnpm.CLI.Trace
import Vnpm.Data.Inspect

namespace Vnpm.CLI.Trace

/-- Convert only host errors with a known counterpart. For other failures
    the original Lean diagnostic is retained. -/
structure FileIssue where
  code : String
  reason : String
  errno : Int
  deriving Repr, BEq

def fileIssue? : IO.Error → Option FileIssue
  | .alreadyExists _ n _ => some ⟨"EEXIST", "file already exists", -Int.ofNat n.toNat⟩
  | .noFileOrDirectory _ n _ => some ⟨"ENOENT", "no such file or directory", -Int.ofNat n.toNat⟩
  | .inappropriateType _ 20 _ => some ⟨"ENOTDIR", "not a directory", -20⟩
  | .permissionDenied _ 13 _ => some ⟨"EACCES", "permission denied", -13⟩
  | .permissionDenied _ 1 _ => some ⟨"EPERM", "operation not permitted", -1⟩
  | .otherError 30 _ => some ⟨"EROFS", "read-only file system", -30⟩
  | _ => none

def FileIssue.message (issue : FileIssue) (op path : String) : String :=
  s!"Error: {issue.code}: {issue.reason}, {op} '{path}'"

def fileMessage (err : IO.Error) (op path : String) : String :=
  match fileIssue? err with
  | some issue => issue.message op path
  | none => err.toString

inductive LogStep where
  | cache | directory | openFile
  deriving Repr, BEq

def LogStep.failure (step : LogStep) (path : String) (err : IO.Error) : Event :=
  match step with
  | .cache => event .verbose "cache" ("could not create cache: " ++ fileMessage err "mkdir" path)
  | .directory => event .verbose "logfile" ("could not create logs-dir: " ++ fileMessage err "mkdir" path)
  | .openFile => event .verbose "logfile" ("could not be created: " ++ fileMessage err "open" path)

def failureLog (step : LogStep) (path : String) (err : Option IO.Error) : List Event :=
  (err.map (step.failure path)).toList

/-- Describe the actual host error. Node's two JavaScript stack frames
    have no counterpart in a native readDir call. -/
def FileIssue.scandir (issue : FileIssue) (path : String) (color : Bool) : String :=
  let text := fun s => paint color "32" "39" (Inspect.quote s)
  let errno := paint color "33" "39" (toString issue.errno)
  String.intercalate "\n"
    ["error cleaning log files " ++ issue.message "scandir" path ++ " {",
     "  errno: " ++ errno ++ ",",
     "  code: " ++ text issue.code ++ ",",
     "  syscall: " ++ text "scandir" ++ ",",
     "  path: " ++ text path, "}"]

def cleanupFailure (enabled : Bool) (path : String) (err : IO.Error) : List Event :=
  if enabled then
    match fileIssue? err with
    | some issue =>
      [{event .verbose "logfile" (issue.scandir path false) with styled := some (issue.scandir path true)}]
    | none => [event .verbose "logfile" ("error cleaning log files " ++ err.toString)]
  else []

end Vnpm.CLI.Trace
