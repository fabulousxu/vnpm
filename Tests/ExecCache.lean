import Vnpm.Proofs.ExecCache
import Vnpm.Proofs.ExecGit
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

/-- Repeat the source and installation phases of libnpmexec's cache
    lookup. A prior workspace's manifest must not add another grant. -/
def gitSelection : IO Unit := do
  let url := "git+https://example.invalid/pkg.git#"
  let sha := "1234567890123456789012345678901234567890"
  let source := url ++ "main::path:sub"
  let .ok spec := Package.Spec.parse ⟨"/base","/home"⟩ source | throw (IO.userError "Git command")
  let .git g := spec.source | throw (IO.userError "Git command source")
  let address := url ++ sha
  let some a := Exec.Git.inspected "/base" g address [] (some "/agent") [1,2] |
    throw (IO.userError "Git command inspection")
  let some pinned := Exec.Git.repo? "/base" (address ++ "::path:sub") |
    throw (IO.userError "Git command subdirectory")
  let some root := Exec.Git.repo? "/base" address | throw (IO.userError "Git command root")
  let pkg := Json.obj [("_from",.str source),("_resolved",.str address)]
  let need : Need := ⟨spec,pkg⟩
  let cache : Graph.Map Exec.Git.Manifest := ({} : Graph.Map _).insert source ⟨pkg,some a⟩
  let grants := Exec.Git.selected cache [need] [source]
  unless (Exec.Git.lookup grants g).isSome && (Exec.Git.lookup grants root).isNone &&
      (Exec.Git.lookup grants pinned).any (fun entry => entry.commit.text == sha &&
        entry.agent.isNone && entry.delays == [1,2]) &&
      (Exec.Git.selected cache [] [source]).isEmpty &&
      (Exec.Git.selected cache [need] [address]).isEmpty &&
      (Exec.Git.selected {} [need] [source]).isEmpty &&
      (Exec.Git.inspected "/base" g (address ++ "::path:other") [] none []).isNone &&
      (Exec.Git.inspected "/base" root (url ++ "0000000000000000000000000000000000000000")
        [] none []).isNone do
    throw (IO.userError "Git command source changed after selection")

def run : IO Unit := do
  gitSelection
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
