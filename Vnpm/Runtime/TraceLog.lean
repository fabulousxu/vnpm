import Vnpm.CLI.TraceError
import Vnpm.CLI.TraceState
import Vnpm.CLI.Display
import Vnpm.Runtime.Stamp

namespace Vnpm.Runtime.Trace

open Config CLI CLI.Trace System

def nextId : IO String := do return ((← nowISO).replace ":" "_").replace "." "_"

/-- One writer per invocation. Keeping the open descriptor across batches
    also means that unlinking the active path cannot cause it to reappear. -/
structure LogStream where
  dir : FilePath
  output : Option IO.FS.Handle
  paths : Array String
  written : Nat := 0
  next : Option Nat := none
  issue : Option Event := none

structure Destination where
  id : String
  target : Option LogTarget := none
  handle : Option (IO.Ref LogStream) := none
  failure : Option (FilePath × IO.Error) := none
  policy : LogPolicy := {}

def Destination.files (dest : Destination) : IO (List String) := do
  let some writer := dest.handle | return []
  return (← writer.get).paths.toList

def Destination.issue (dest : Destination) : IO (Option Event) := do
  let some writer := dest.handle | return none
  return (← writer.get).issue

def Destination.off (dest : Destination) : IO Unit := do
  if let some writer := dest.handle then
    writer.modify fun stream => {stream with output := none}

/-- Never append to a pre-existing path. In particular a symlink or an
    invocation started in the same millisecond cannot take over this log. -/
def reserve (dir : FilePath) (id : String) (enabled : Bool) (policy : LogPolicy := {}) :
    IO Destination := do
  if !enabled then return {id, policy}
  let mut id := id
  for _ in [:128] do
    let path := dir / policy.filename id 0
    match ← (IO.FS.Handle.mk path .writeNew).toBaseIO with
    | .ok out =>
      let writer ← IO.mkRef ({dir, output := some out, paths := #[path.toString]} : LogStream)
      return {id, policy, target := some (.file path.toString), handle := some writer}
    | .error (.alreadyExists ..) =>
      -- The public identifier has only millisecond resolution. A tight loop
      -- retries the very same name and loses logs under simultaneous starts.
      IO.sleep 1
      id ← nextId
    | .error err => return {id, policy, target := some (.failed dir.toString), failure := some (path, err)}
  return {id, policy, target := some (.failed dir.toString)}

/-- Write through the boundary event, then eagerly reserve the next file.
    A later collision stops the writer without replacing any existing path.
    The global index advances only for events actually sent to the file. -/
def writeBatch {α : Type} (dest : Destination) (start : Nat) (rows : List α) (level : α → String)
    (render : Nat → α → String) (buffered : Nat := 0) : IO Bool := do
  let some writer := dest.handle | return true
  let mut stream ← writer.get
  let mut pending := buffered
  try
    for row in rows do
      let some out := stream.output | break
      let action := dest.policy.action (level row) stream.paths.size stream.written (pending > 0)
      pending := pending - 1
      if action == .ignore then continue
      let index := stream.next.getD start
      out.putStr (Display.format (render index row))
      stream := {stream with next := some (index + 1), written := stream.written + 1}
      if action == .write then continue
      out.flush
      stream := {stream with output := none}
      if action == .close then break
      let path := stream.dir / dest.policy.filename dest.id stream.paths.size
      match ← (IO.FS.Handle.mk path .writeNew).toBaseIO with
      | .ok next =>
        stream := {stream with output := some next, paths := stream.paths.push path.toString, written := 0}
      | .error err =>
        stream := {stream with issue := some (LogStep.openFile.failure path.toString err)}
        break
    if let some out := stream.output then out.flush
  catch err =>
    stream := {stream with output := none, issue := some (event .verbose "logfile"
      ("could not write log file: " ++ err.toString))}
  writer.set stream
  return stream.issue.isNone

def writeRecords (dest : Destination) (start : Nat) (events : List Event) (buffered : Nat := 0) :
    IO Bool :=
  writeBatch dest start events (·.level.name) record buffered

end Vnpm.Runtime.Trace
