import Vnpm.Arborist.Printable
import Vnpm.Runtime.Config
import Vnpm.Runtime.Cache
import Vnpm.Runtime.TreeSave
import Vnpm.Runtime.TreeQuery
import Vnpm.Runtime.TreeAudit

namespace Vnpm.Runtime.TreeDoctor

open Vnpm.Arborist

def readTree (cmd : Command) (l : TreeLog.Listener) (ctx : Config.Context)
    (start script : Nat) : IO UInt32 := do
  let ctor ← IO.monoNanosNow
  let o := l.opts
  let lock ← match o.check with
    | .ok lock => pure lock
    | .error msg =>
      for name in [o.timer "init", o.timer "script", "arborist:ctor"] do
        l.emit .error (Log.dangling name)
      IO.eprintln msg
      return 1
  let opts := o.graph ctx.home
  let _ ← l.timer "arborist:ctor" ctor
  let mut pending := true
  try
    if cmd == .prune || cmd == .reify then return ← TreeReify.run l ctx cmd lock start script
    if cmd == .audit && !o.flag "fix" then return ← TreeAudit.run l ctx lock start script
    if cmd == .ideal then return ← TreeResolve.ideal l ctx lock start script
    if cmd == .license || cmd == .funding then
      return ← TreeQuery.run l cmd opts lock start script
    let snapshot ← match ← TreeSave.capture cmd o opts lock with
      | .error e => return ← l.fail start e
      | .ok snap => pure snap
    let result ← match cmd with
      | .actual => loadActual opts lock (o.flag "forceActual") (inventory := true)
      | .virtual => loadVirtual opts lock
      | _ => pure (.error ⟨"ENOTSUP", "Unsupported tree command " ++ o.name⟩)
    match result with
    | .error e => return ← l.fail start e
    | .ok tree =>
      let elapsed ← l.timer (o.timer "script") script
      pending := false
      if l.wants .info then
        match Printable.tree tree with
        | .error e => return ← l.fail start ⟨"EPRINT", e⟩ pending
        | .ok msg => l.message .info msg
      if cmd == .actual && opts.global && !(Save.plan o cmd false).isEmpty then
        return ← l.fail start ⟨"", "Global trees have no lock metadata to save"⟩ pending
      if let some snap := snapshot then TreeSave.save l ctx.cwd snap tree
      l.finish start (summary tree elapsed)
  catch e => l.fail start ⟨"", e.toString⟩ pending

def run (ctx : Config.Context) (o : Options) : IO UInt32 := do
  let l ← TreeLog.init o
  if o.name == "version" then IO.println version; return 0
  if o.name == "help" then IO.print (usage ""); return 0
  let some cmd := Command.ofName o.name |
    IO.eprint (usage s!"Error: command '{o.name}' does not exist.")
    return 1
  l.emit .info (Log.options o)
  let start ← IO.monoNanosNow
  let script ← IO.monoNanosNow
  readTree cmd l ctx start script

def main (args : List String) : IO UInt32 := do
  try
    let ctx ← context
    let cfg : Settings := {
      cwd := ctx.cwd, home := ctx.home, now := ← DiskCache.clock
      colors := (← (← IO.getStderr).isTty) && (ctx.env.lookup "NO_COLOR").isNone
      offset := Config.Before.offset (← Std.Time.Database.defaultGetLocalZoneRules) }
    match Options.parse cfg args with
    | .error msg => IO.eprintln msg; return 1
    | .ok o => run ctx o
  catch e => IO.eprintln e.toString; return 1

end Vnpm.Runtime.TreeDoctor
