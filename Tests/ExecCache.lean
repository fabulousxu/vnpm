import Vnpm.Proofs.ExecCache
import Vnpm.Runtime.Exec

namespace Tests.ExecCache

open Vnpm Exec Vnpm.Runtime

def locking : IO Unit := IO.FS.withTempDir fun tmp => do
  let lock := tmp / "concurrency.lock"
  let value ← CacheLock.withLock lock.toString do
    unless ← lock.isDir do throw (IO.userError "missing npx lock")
    return 5
  unless value == some 5 && !(← lock.pathExists) do throw (IO.userError "npx lock not released")
  let failed ← (CacheLock.withLock lock.toString (throw (IO.userError "test") : IO Unit)).toBaseIO
  let .error e := failed | throw (IO.userError "npx lock swallowed callback exception")
  unless e.toString == "test" && !(← lock.pathExists) do throw (IO.userError "failed npx lock not released")
  let stolen ← CacheLock.withLock lock.toString do
    IO.FS.rename lock (tmp / "old")
    IO.FS.createDir lock
    return 2
  unless stolen.isNone && (← lock.isDir) do throw (IO.userError "replaced npx lock was released")

def run : IO Unit := do
  let program := Json.obj [("name",.str "example"),("bin",.obj [("original",.str "x")])]
  let cached := Graph.Node.create "/root" "node_modules/example" program
  let .ok command := cacheArgs ["advertised","abc"] true (some cached) |
    throw (IO.userError "exec cache substitution")
  unless command == ["original","abc"] &&
      cacheKey ["q","a","b","a"] == "a\na\nb\nq" &&
      consent ["a"] (some false) true false == .cancel &&
      consent ["a"] none true false == .ask && consent ["a"] none false false == .warn &&
      consent ["a"] none true true == .warn && consent [] (some false) false false == .proceed &&
      accepts "Yes\n" && accepts "\r\n" && !accepts "no\n" && !accepts "" &&
      !CacheLock.stale 60000 1 && CacheLock.stale 60001 1 && !CacheLock.stale 60001 0 &&
      !CacheLock.owned 0 0 && !CacheLock.owned 10 11 && CacheLock.owned 10 10 do
    throw (IO.userError "exec cache entries, consent and expiry")
  let ranks : NameOrder.Table := Std.HashMap.ofList
    [("é",⟨0,0,0⟩),("é",⟨0,0,0⟩),("z",⟨0,0,1⟩)]
  unless rankedKey [] none == some "" &&
      rankedKey ["é"] none == some "é" &&
      rankedKey ["q","a","b","a"] none == some "a\na\nb\nq" &&
      rankedKey ["z","é"] none == none && rankedKey ["z","ä"] (some ranks) == none &&
      rankedKey ["z","é","é","é"] (some ranks) == some "é\né\né\nz" &&
      rankedKey ["é","z","é"] (some ranks) == some "é\né\nz" do
    throw (IO.userError "npx cache collation, duplicates, stable ties or incomplete ranks")
  locking
  IO.println "Exec cache command selection, consent, lock replacement and error cleanup passed."

end Tests.ExecCache
