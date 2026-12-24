import Vnpm.CLI.PeerReport
import Vnpm.Runtime.Trace

namespace Vnpm.Runtime.PeerFailure

open Config CLI System

def logId? (logfile : Option String) : Option String := do
  let name ← (FilePath.mk (← logfile)).fileName
  guard (CLI.Trace.logName name)
  return (name.take 24).toString

def target (dir : FilePath) (id : String) : FilePath :=
  dir / (id ++ "-eresolve-report.txt")

/-- A disabled debug log can still leave an existing report directory.
    Only create a new file in an existing real directory. Do not replace
    an earlier report or follow a link supplied as the report directory. -/
def publish (dir : FilePath) (id body : String) : IO CLI.PeerReport.Publication := do
  unless id.length == 24 && CLI.Trace.logName (id ++ "-debug-0.log") do
    return .failed "Invalid log identifier"
  let path := target dir id
  let failure := fun code message => CLI.PeerReport.Publication.failed
    s!"Error: {code}: {message}, open '{path}'"
  try
    let stat ← dir.symlinkMetadata
    if stat.type == .symlink || (← IO.FS.realPath dir) != dir then
      return failure "ELOOP" "refusing a linked report directory"
    if stat.type != .dir then return failure "ENOTDIR" "not a directory"
    let out ← IO.FS.Handle.mk path .writeNew
    out.putStr body
    out.flush
    return .saved path.toString
  catch err =>
    match err with
    | .noFileOrDirectory .. => return failure "ENOENT" "no such file or directory"
    | .alreadyExists .. => return failure "EEXIST" "file already exists"
    | .permissionDenied .. => return failure "EACCES" "permission denied"
    | _ => return .failed err.toString

def render (cfg : Layers) (summary : String) (strict : Bool)
    (evidence : Graph.PeerReport.Evidence) : IO Result := do
  let log := CLI.Trace.file? cfg.logTarget
  let id ← match cfg.traceId <|> logId? log with
    | some stamp => pure stamp
    | none => Trace.nextId
  let result ← publish (Trace.directory cfg) id (CLI.PeerReport.document evidence strict log)
  return CLI.PeerReport.failure cfg summary strict evidence.terminal result

end Vnpm.Runtime.PeerFailure
