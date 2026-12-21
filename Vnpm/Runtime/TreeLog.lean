import Vnpm.Arborist.Log
import Vnpm.Arborist.Timers
import Vnpm.Runtime.Transaction

namespace Vnpm.Runtime.TreeLog

open System Vnpm.Arborist

structure Listener where
  pid : UInt32
  opts : Options
  file : Option IO.FS.Handle := none

/-- Single-writer filesystem assumption as for the transaction runtime.
    Check every existing parent before creating a directory. Never follow
    logfile symlinks or append through a hard link. -/
def openLog (path : String) : IO IO.FS.Handle := do
  unless path.startsWith "/" && !path.contains '\x00' && path != "/" &&
      path == Config.Path.absolute "/" path do throw (IO.userError "Invalid logfile path")
  for parent in (Config.Path.ancestors path).tail.reverse do
    let dir := FilePath.mk parent
    match ← Transaction.kind dir with
    | some .dir => pure ()
    | none => IO.FS.createDir dir
    | _ => throw (IO.userError s!"Unsafe logfile directory: {parent}")
  let dest := FilePath.mk path
  match ← dest.symlinkMetadata.toBaseIO with
  | .ok stat =>
    unless stat.type == .file && stat.numLinks == 1 do
      throw (IO.userError s!"Unsafe logfile: {path}")
    IO.FS.Handle.mk dest .append
  | .error (.noFileOrDirectory ..) => IO.FS.Handle.mk dest .writeNew
  | .error err => throw err

def Listener.wants (l : Listener) (level : Log.Level) (force := false) :=
  l.file.isSome || Log.visible l.opts.loglevel level force

def Listener.emit (l : Listener) (level : Log.Level) (body : Bool → String)
    (force := false) : IO Unit := do
  if Log.visible l.opts.loglevel level force then
    IO.eprint (Log.format l.pid level l.opts.colors (body l.opts.colors))
  if let some h := l.file then
    h.putStr (Log.format l.pid level false (body false))
    h.flush

def Listener.message (l : Listener) (level : Log.Level) (s : String) : IO Unit :=
  l.emit level (fun _ => s)

def init (opts : Options) : IO Listener := do
  let l : Listener := {opts, pid := ← IO.Process.getPID}
  let some path := opts.logfile | return l
  l.message .silly ("logfile " ++ path)
  return {l with file := some (← openLog path)}

def Listener.timing (l : Listener) (name : String) (ns : Nat) : IO Unit := do
  if Package.Update.truthy l.opts.timing then
    l.emit .info (Log.timing name ns) (l.opts.timing == .str "always")

def Listener.timer (l : Listener) (name : String) (start : Nat) : IO Nat := do
  let ns := (← IO.monoNanosNow) - start
  l.timing name ns
  return ns

structure Monitor where
  listener : Listener
  active : IO.Ref Timers.Active
  invalid : IO.Ref (Option (Nat × String))

def monitor (listener : Listener) : IO Monitor := do
  return {listener, active := ← IO.mkRef [], invalid := ← IO.mkRef none}

def Monitor.start (m : Monitor) (name : String) : IO Unit := do
  match Timers.start (← m.active.get) name (← IO.monoNanosNow) with
  | .error msg => throw (IO.userError msg)
  | .ok active => m.active.set active

def Monitor.stop (m : Monitor) (name : String) : IO Unit := do
  match Timers.stop (← m.active.get) name (← IO.monoNanosNow) with
  | .error msg => throw (IO.userError msg)
  | .ok (elapsed, active) =>
    m.active.set active
    m.listener.timing name elapsed

def Monitor.observe (m : Monitor) : Resolver.Progress.Observer IO
  | .start span => m.start (Timers.label span)
  | .stop span => m.stop (Timers.label span)
  | .warning title text => m.listener.message .warn (title ++ " " ++ text)
  | .detail text => m.listener.message .silly text
  | .placed item => m.listener.emit .silly (fun _ => Log.placement item)
  | .malformed pos reason => m.invalid.set (some (pos,reason))

def Monitor.report (m : Monitor) : IO Unit := do
  for (name, _) in ← m.active.get do
    m.listener.emit .error (Log.dangling name)

def Listener.finish (l : Listener) (start : Nat) (s : String) : IO UInt32 := do
  l.message .info s
  let _ ← l.timer (l.opts.timer "init") start
  if l.opts.loglevel != "silent" then IO.println s
  return 0

def Listener.fail (l : Listener) (start : Nat) (err : Graph.Error) (pending := true)
    (extra : Log.Context := {}) : IO UInt32 := do
  let report := fun color => Log.failure (l.opts.arb.text "path") err color extra
  l.emit .error report
  let _ ← l.timer (l.opts.timer "init") start
  if l.opts.loglevel != "silent" then IO.eprintln (Log.failure (l.opts.arb.text "path") err false extra true)
  if pending then l.emit .error (Log.dangling (l.opts.timer "script"))
  return 1

end Vnpm.Runtime.TreeLog
