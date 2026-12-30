import Vnpm.Package.GitRemote
import Vnpm.Package.GitRetry

namespace Tests.GitRemote

open Vnpm.Package.GitRemote

open Vnpm.Package.GitRetry in
private def checkRetry : IO Unit := do
  -- @npmcli/git/lib/{make-error,errors,spawn}.js and @gar/promise-retry
  for s in ["remote error: Internal Server Error", "The remote end hung up unexpectedly",
      "Connection timed out", "Operation timed out", "Connection reset by peer",
      "SSL_ERROR_SYSCALL", "The requested URL returned error: 503",
      "Failed to connect to server: Timed out"] do
    unless connection ("fatal: " ++ s ++ "\n") do throw (IO.userError s)
  for s in ["connection timed out", "The requested URL returned error: 500",
      "The requested URL returned error: 404", " Timed out Failed to connect to server",
      "Failed to connect to a\n Timed out", "Failed to connect to a\r Timed out",
      "Failed to connect to a\u2028 Timed out", "Failed to connect to a\u2029 Timed out"] do
    if connection s then throw (IO.userError s)
  let cfg := Vnpm.Config.Layers.set {} .cli {bindings := [
    ("fetch-retries", .number 4), ("fetch-retry-factor", .number ⟨5, 1⟩),
    ("fetch-retry-mintimeout", .number 100), ("fetch-retry-maxtimeout", .number 200)]}
  unless schedule (read cfg) == some [13, 25] && schedule (read {}) == some [10000, 60000] &&
      schedule {retries := 0} == some [] && schedule {retries := ⟨-5, 1⟩} == some [] &&
      schedule {retries := ⟨5, 1⟩} == some [10000] &&
      schedule {retries := 1} == some [10000] &&
      schedule {retries := 3, factor := 0} == some [1, 1] &&
      schedule {retries := 3, factor := ⟨-5, 1⟩} == some [1, 2500] &&
      schedule {retries := 4, factor := ⟨-2, 0⟩} == some [1, 1] &&
      schedule {retries := 0, maximum := 2} == none do
    throw (IO.userError "Git timeout configuration")
  let transient : IO.Process.BinOutput := ⟨128, .empty, "Connection reset by peer".toUTF8⟩
  let ok := {transient with exitCode := 0}
  let permanent := {transient with stderr := "not found".toUTF8}
  unless retryable transient && !retryable ok && !retryable permanent &&
      !retryable {transient with exitCode := 124} &&
      !retryable {transient with stderr := transient.stderr.push 255} do
    throw (IO.userError "Git error classification")
  for (outs, status, trace) in [([transient, ok], 0, [0, 7, 0]),
      ([transient, permanent], 128, [0, 7, 0]), ([permanent], 128, [0]),
      ([transient, transient, ok], 0, [0, 7, 0, 15, 0])] do
    let events ← IO.mkRef ([] : List Nat)
    let pending ← IO.mkRef outs
    let once := do
      events.modify (· ++ [0])
      let x :: rest ← pending.get | throw (IO.userError "extra Git read")
      pending.set rest
      pure x
    let result ← Vnpm.Package.GitRetry.run once (fun ms => events.modify (· ++ [ms])) [7, 15]
    unless result.exitCode == status && (← events.get) == trace && (← pending.get).isEmpty do
      throw (IO.userError "Git retry event order")

def run : IO Unit := do
  checkRetry
  for proto in ["git", "http", "https"] do
    for host in ["a.example.test", "127.0.0.1:8080", "[::1]", "[2001:db8::1]:65535"] do
      let raw := proto ++ "://" ++ host ++ "/~user/name-1.0.git"
      let some u := parse raw | throw (IO.userError raw)
      let g := {save := raw, fetch := some raw, attrs := {} : Vnpm.Package.Spec.Git}
      unless u.url == raw && u.transport.name == proto && u.authority == host &&
          u.path == "~user/name-1.0.git" && ((route false g).toOption == some (.fetch u)) &&
          (route true g).toOption.isNone do
        throw (IO.userError ("unexpected transport: " ++ raw))
    for host in ["", "-port", "a:0", "a:65536", "a:80:8", "a:-80", "a:", "x@y", "token:x@host",
        "a%40b", "a\tb", "a..b", "[::1]x", "[bad]", "[::1]:", "a\\b"] do
      let raw := proto ++ "://" ++ host ++ "/repo"
      if (parse raw).isSome then throw (IO.userError ("unexpected host: " ++ raw))
    for path in ["", ".", "/path", "a/..", "../b", "a//b", "a?query", "a#b", "a%2Fb", "a%00",
        "a b", "a\nb", "a\\b", "a:b", "a@b", "a\x00b", "b\x7f"] do
      let raw := proto ++ "://host/" ++ path
      if (parse raw).isSome then throw (IO.userError ("unexpected path: " ++ raw))
  for proto in ["ssh", "rsync", "ext", "file", "ftp", "unknown", "git+https", "-git", ""] do
    if (parse (proto ++ "://host/repo")).isSome then throw (IO.userError ("unexpected scheme: " ++ proto))
  let some u := parse "https://host/a" | throw (IO.userError "Git cache fixture")
  let other := {u with path := "b"}
  let c := insert (insert [] u 1 "old") u 100 "new"
  unless lookup c u 99 == none && lookup c u 300099 == some "new" && lookup c u 300100 == none &&
      lookup c other 100 == none && c.length == 1 do throw (IO.userError "Git ref lifetime")
  let fill := (List.range 99).foldl (fun items i =>
    insert items {u with path := "f" ++ toString i} 110 (toString i)) c
  let (value, promoted) := access fill u 210
  let next := insert promoted other 220 "b"
  unless value == some "new" && next.length == 100 &&
      lookup next {u with path := "f0"} 220 == none && lookup next u 220 == some "new" &&
      lookup next u 300100 == none && (access next u 300100).2.length == 99 do
    throw (IO.userError "Git ref reuse, eviction and expiry")
  let a := String.ofList (List.replicate 40 'a')
  let b := String.ofList (List.replicate 40 'b')
  let some refs := references (a ++ "\trefs/tags/v1\n" ++ b ++ "\trefs/tags/v1^{}\n") |
    throw (IO.userError "Git refs")
  unless pin refs "v1" == b && pin refs "refs/tags/v1" == b && pin refs a == a &&
      pin refs "HEAD~1" == "HEAD~1" && (references "bad\tHEAD\n").isNone do
    throw (IO.userError "Git pinning")
  IO.println "Git endpoint, allowed protocols, credentials and offline checks passed."

end Tests.GitRemote
