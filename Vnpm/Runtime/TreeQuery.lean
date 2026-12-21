import Vnpm.Arborist.Query
import Vnpm.Runtime.TreeLog
import Vnpm.Runtime.Actual

namespace Vnpm.Runtime.TreeQuery

open Vnpm.Arborist

def source (l : TreeLog.Listener) (cmd : Command) (opts : Graph.Options) (lock : Lockfile.Options) :
    IO (Except Graph.Error Graph.Tree) := do
  let virtualTree ← match ← loadLock opts.root opts.home lock with
    | .error e => pure (.error e)
    | .ok state => do
      let result ← virtualFrom opts state
      pure (result.map fun t => (t, Query.modern state))
  match virtualTree with
  | .ok (tree, true) =>
    if cmd == .funding then l.message .error "meta ok, return virtual tree"
    return .ok tree
  | .ok (_, false) =>
    l.message .error (if cmd == .license then "loading actual tree load actual"
                      else "old metadata, load actual")
  | .error e =>
    if cmd == .license then
      l.emit .error fun color => "loading actual tree " ++ Log.failure opts.root e color
  loadActual opts lock (l.opts.flag "forceActual") (inventory := true)

def licenses (l : TreeLog.Listener) (tree : Graph.Tree) (q : Option Json) : IO String := do
  match q with
  | some query =>
    let messages := (Query.queryLicense tree.all query).map Query.describe
    for msg in messages do l.message .info msg
    return String.intercalate "\n" messages
  | none =>
    let rows := Query.counts tree.all
    for row in rows do l.emit .info (Query.countLine row)
    return Query.listing rows

def run (l : TreeLog.Listener) (cmd : Command) (opts : Graph.Options) (lock : Lockfile.Options)
    (start script : Nat) : IO UInt32 := do
  match ← source l cmd opts lock with
  | .error e => l.fail start e
  | .ok tree =>
    let elapsed ← l.timer (l.opts.timer "script") script
    let q := Query.operand l.opts
    if cmd == .license then return ← l.finish start (← licenses l tree q)
    for n in Query.queryFunding tree.all q do
      l.emit .info (Query.funding n)
    l.finish start (summary tree elapsed)

end Vnpm.Runtime.TreeQuery
